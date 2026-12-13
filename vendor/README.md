# Packages in this folder

Each folder here is a package that the build of `stack.yaml` links in
place of its release, because the release has a defect that matters to
the indexer and no release has its fix yet. A folder holds the source of
the package, unchanged, plus the fix and nothing else, with the license
of the package. When a release has the fix, the folder goes.

A build without the `stack.yaml` of this repository, such as one of the
package from Hackage with Cabal, links the releases instead. Where a
defect can harm such a build, the code of the indexer keeps its own
guard against it, and the guard goes with the folder; the section of
each package says whether it has one.

Leave the code of a folder as its authors wrote it, so that its diff
against the release stays the fix alone: a formatter run over the
repository must skip this folder.

## recv-0.1.2

recv is the package that Warp reads each connection with. Its source is
in `recv/` of <https://github.com/yesodweb/wai>, under the BSD 3-clause
license (`recv-0.1.2/LICENSE`). 0.1.2 is the version of the snapshot of
`stack.yaml`. The change was first made on 0.1.3, the version of the
earlier snapshot, and made again on 0.1.2 on 2026-12-13, when the
resolver moved to the one of haskoin-core: 0.1.3 needs network 3.2.10 or
later, and that snapshot has 3.2.9.0. 0.1.3 adds `receiveWith` only,
which neither Warp 3.4.17 nor the indexer calls.

**What differs.** One function, `mallocBS` of
`Network/Socket/BufferPool/Buffer.hs`, which takes the blocks of 16 KiB
that Warp receives the requests in. recv takes each block with `malloc`,
and a finalizer frees it once the garbage collector finds it dead. Here
it takes the block with `mallocPlainForeignPtrBytes`, pinned in GHC's
heap, with no finalizer. To see the difference:

```console
$ stack unpack recv-0.1.2 --to /tmp/pristine
$ diff -ru /tmp/pristine/recv-0.1.2 vendor/recv-0.1.2
```

**Why.** The collector does not count the bytes of a block from `malloc`.
A connection fills a block with about 200 small requests, in some 13 ms,
and minor collections come every millisecond: the block reaches the old
generation, and only a major collection frees it. A major collection
comes when the old generation has doubled, and each small request adds
about 2 bytes to it. On testnet4, inside 4 cores and 8 GiB, 16 clients
that asked `/health` without a pause for 5 minutes took the indexer from
150 to 2,899 MiB, and its answers a second fell to 223,000 in some 30 s,
from 287,000. In GHC's heap, the 16 KiB of each block count, the major
collections come as often as they should, and the same load left the
indexer at the memory of an idle one, 158 MiB, with 310,000 answers a
second (`architecture.md`, "The receive buffers in GHC's heap").

**Until then.** `freeReceiveBuffers` in `app/Main.hs` makes a major
collection every 10 seconds while the server runs. It bounds the blocks
of the recv of Hackage to those of 10 seconds, and has nothing to do with
this copy.

**When to delete it.** When a release of recv has the fix:

1. delete `vendor/recv-0.1.2` and its line in `extra-deps` of
   `stack.yaml`;
2. require that release in `package.yaml`, as `recv >= VERSION`, so that
   a build from Hackage gets it too;
3. remove `freeReceiveBuffers` from `app/Main.hs`, and say so in
   `architecture.md`.

If the snapshot moves to another version of recv before that, make the
change again on the source of that version, and check its diff as above.

## warpy-server-0.1.0

warpy-server is the server of the JSON APIs of Haskoin Store 3. The
indexer uses one module of it, `Warpy.Compression`, the middleware that
compresses the answers with zstd or gzip by the rules of the store
(`Haskoin.Indexer.Web.Compress`). Its source is
<https://github.com/jprupp/warpy-server>, under the MIT license
(`warpy-server-0.1.0/LICENSE`). It is not on Hackage yet: the folder
holds commit `b8ecab1ccf80ff9f6f09134130bd103f9ac6928a`, the one that
haskoin-store pins, as `stack sdist` would pack it. The files of the
repository that are not of the package are left out (its CI, its Nix
flake, its `stack.yaml` and `package.yaml`), and so are the three
certificates of `test/data`, one of which is a private key:
`scripts/make-test-certificates.sh` makes them again for the tests of
TLS. `warpy-server.cabal` does not list the three certificates any more,
so that the build gives no warning about them; nothing else of it
differs.

**What differs.** `src/Warpy/Compression.hs`, in five steps, and the
specs of these steps in `test/CompressionSpec.hs`. No step changes a
rule of the middleware (which answers it compresses, with which coding,
which headers), nor a byte of an answer, compressed or not.

1. The room for the output of zstd has the size that the body can
   compress to, when its length is known, in place of the 132 kB that
   zstd asks for a stream of any length.
2. One compressor of zstd is kept for each capability of the runtime and
   started again for the next answer, in place of one made and freed for
   each answer.
3. The compressor of gzip is called through the low level of
   streaming-commons, with a room for its output sized as in step 1, in
   place of `initDeflate`, which takes 32 kB of pinned memory for each
   answer and leaves the 270 kB of zlib to a finalizer.
4. The buffers that a built body is run into grow from 860 bytes by
   doubling, in place of a second buffer of 32 kB at once.
5. One compressor of gzip is kept for each capability, as in step 2,
   started again with `deflateReset`.

To see the difference:

```console
$ git clone https://github.com/jprupp/warpy-server /tmp/pristine
$ git -C /tmp/pristine checkout b8ecab1ccf80ff9f6f09134130bd103f9ac6928a
$ diff -ru /tmp/pristine/src vendor/warpy-server-0.1.0/src
$ diff -ru /tmp/pristine/test vendor/warpy-server-0.1.0/test
```

**Why.** The middleware took large pinned buffers in GHC's heap for each
compressed answer, however short: 132 kB for zstd, 32 kB for gzip, and
32 kB for the end of the body. The small objects that survive between
two of them keep the freed blocks from joining, and the heap holds
memory that it cannot use until the next major collection. On testnet4,
inside 4 cores, 4 clients of another machine that asked `/health` with a
coding took the indexer from 118 MB to 176 MB with gzip and 210 MB with
zstd, where the indexer before the middleware stayed at 119 MB. The
compressors themselves cost time: zstd makes 1.4 MB of tables for each
answer, and the 270 kB of a compressor of zlib, once freed, go back to
the system and are faulted in again for the next answer (6 page faults
and 12 µs of system time an answer of 1 kB). With the five steps the
same load leaves the indexer at 118 MB with both codings, and it gives
139,000 answers of `/health` a second with gzip in place of 92,000, and
153,000 with zstd in place of 77,000 (`architecture.md`, "The buffers
and the compressors of the middleware").

**No guard in the indexer.** With the released warpy-server the answers
are the same; a build from Hackage only pays the memory and the time
above under a load that asks for a coding.

**What it costs.** The kept compressors hold 1.4 MB (zstd) and 270 kB
(gzip) for each capability that has compressed an answer, as long as
the program runs. The places of the compressors are of the whole
program (`idleStreams`, `idleDeflates`), since `compressing` is pure and
has nowhere to make them.

**When to delete it.** When warpy-server has the five steps, or others
that give the same measures:

1. delete `vendor/warpy-server-0.1.0`, and put the commit of
   warpy-server that has them (then its release on Hackage) in its place
   in `extra-deps` of `stack.yaml`;
2. run the load from another address with gzip and with zstd again
   (`claude-notes/web.md`), and compare the memory with the numbers
   above;
3. say so in `architecture.md`.

The patches wait as one file for each step, for the maintainers of
warpy-server; a step that they take in another form replaces the one
here.
