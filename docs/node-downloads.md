# The nodes that the indexer downloads

## The Bitcoin Core that the indexer downloads

The indexer downloads Bitcoin Core in one case only: it runs its own node
on a network of Bitcoin, `--bitcoind` names no program, neither the
`PATH` nor the folder of the indexer has a `bitcoind` of Bitcoin Core,
and you say yes. It then downloads the archive of Bitcoin Core 32.1 for
the machine from `bitcoincore.org`, 94 MB, at its first start. The
repository of the indexer holds no part of Bitcoin Core.

It asks first, and the Enter key alone is a yes:

```console
The machine has no bitcoind of Bitcoin Core. The indexer can download Bitcoin Core 32.1 for its node: 94 MB, from https://bitcoincore.org/bin/bitcoin-core-32.1/bitcoin-32.1-x86_64-linux-gnu.tar.gz.
It keeps bitcoind in /home/u/.haskoin-indexer/bitcoin-core-32.1/bitcoind, and only when the archive has the SHA-256 61545c17c3120fb7412f896d248b11993af04ec8817aad3649c55b2afb044963.
Download it? [Y/n]
```

`n`, `no`, and any answer that is not `y` or `yes`, download nothing: the
program ends with `Nothing was downloaded. Install Bitcoin Core 32.1
yourself, and give its program with --bitcoind PATH.` A program with no
terminal, such as a service, cannot ask, and downloads nothing either:
start the indexer once in a terminal, or install Bitcoin Core yourself.
No option answers the question in advance.

The indexer holds the SHA-256 of each archive in its code
(`src/Haskoin/Indexer/Managed/Release.hs`). It keeps `bitcoind` out of an
archive only when the archive has that SHA-256, and deletes the rest. It
does not check signatures. So the download is as good as these three
hashes, and you can check them against the signatures of the builders of
Bitcoin Core, once, before the first start:

| Machine | Archive | SHA-256 that the indexer holds |
|---|---|---|
| x86-64 | `bitcoin-32.1-x86_64-linux-gnu.tar.gz` | `61545c17c3120fb7412f896d248b11993af04ec8817aad3649c55b2afb044963` |
| 64-bit ARM | `bitcoin-32.1-aarch64-linux-gnu.tar.gz` | `7ed37c7373eb6aa3e3f72842596a1afeba1b223717033cade9842b25773e1922` |
| 64-bit RISC-V | `bitcoin-32.1-riscv64-linux-gnu.tar.gz` | `bb2baffb815972e4ec8f188fa32bd76aec19a3b2c798c1f4093ad619de2d1388` |

1. Download the list of the hashes of the release, and its signatures:

   ```console
   $ curl -O https://bitcoincore.org/bin/bitcoin-core-32.1/SHA256SUMS
   $ curl -O https://bitcoincore.org/bin/bitcoin-core-32.1/SHA256SUMS.asc
   ```

2. Get the keys of the builders, which Bitcoin Core keeps in its
   repository `guix.sigs`, and import them:

   ```console
   $ git clone https://github.com/bitcoin-core/guix.sigs
   $ gpg --import guix.sigs/builder-keys/*
   ```

3. Check the signatures of the list:

   ```console
   $ gpg --verify SHA256SUMS.asc SHA256SUMS
   gpg: Signature made Tue 27 Oct 2026 02:09:47 PM CET
   gpg:                using RSA key 152812300785C96444D3334D17565732E08E5E41
   gpg:                issuer "me@achow101.com"
   gpg: Good signature from "Ava Chow <me@achow101.com>" [unknown]
   gpg:                 aka "Ava Chow <github@achow101.com>" [unknown]
   gpg:                 aka "Ava Chow <achow101@pm.me>" [unknown]
   gpg: WARNING: The key's User ID is not certified with a trusted signature!
   gpg:          There is no indication that the signature belongs to the owner.
   Primary key fingerprint: 1528 1230 0785 C964 44D3  334D 1756 5732 E08E 5E41
   …
   ```

   The same lines follow for each builder who signed: 8 for this release.
   Each must say `Good signature`, and none `BAD signature`. The warning
   says that gpg cannot tell whose key this is: that part is yours. Bitcoin
   Core explains how to choose the keys that you trust in "Verify your
   download" of <https://bitcoincore.org/en/download/>.

4. Compare the hashes of the signed list with the table above, and with
   the file `src/Haskoin/Indexer/Managed/Release.hs` of the source that
   you build:

   ```console
   $ grep -E '(x86_64|aarch64|riscv64)-linux-gnu.tar.gz' SHA256SUMS
   7ed37c7373eb6aa3e3f72842596a1afeba1b223717033cade9842b25773e1922  bitcoin-32.1-aarch64-linux-gnu.tar.gz
   bb2baffb815972e4ec8f188fa32bd76aec19a3b2c798c1f4093ad619de2d1388  bitcoin-32.1-riscv64-linux-gnu.tar.gz
   61545c17c3120fb7412f896d248b11993af04ec8817aad3649c55b2afb044963  bitcoin-32.1-x86_64-linux-gnu.tar.gz
   $ grep -c -E '61545c17c3120fb7412f896d248b11993af04ec8817aad3649c55b2afb044963|7ed37c7373eb6aa3e3f72842596a1afeba1b223717033cade9842b25773e1922|bb2baffb815972e4ec8f188fa32bd76aec19a3b2c798c1f4093ad619de2d1388' src/Haskoin/Indexer/Managed/Release.hs
   3
   ```

After a yes, the indexer prints the hash that it checked:

```console
Download it? [Y/n]
Downloading Bitcoin Core 32.1.
Downloaded 94 MB.
Its SHA-256 is the one that the indexer holds for this archive: 61545c17c3120fb7412f896d248b11993af04ec8817aad3649c55b2afb044963.
The node of the indexer is Bitcoin Core 32.1.0, the bitcoind that the indexer downloaded: /home/u/.haskoin-indexer/bitcoin-core-32.1/bitcoind.
```

It keeps the program at that path, for every network of Bitcoin, and
downloads nothing at the next start. The signed list has the hashes of
the archives, not of the files inside them. To check the program that
the indexer kept, compare it with the one of an archive that you
downloaded and checked yourself:

```console
$ tar -xzOf bitcoin-32.1-x86_64-linux-gnu.tar.gz bitcoin-32.1/bin/bitcoind | sha256sum
580ac61190154da31aac3f82d13c4254ef453d70e1bf2c39d338dac5129c92ac  -
$ sha256sum ~/.haskoin-indexer/bitcoin-core-32.1/bitcoind
580ac61190154da31aac3f82d13c4254ef453d70e1bf2c39d338dac5129c92ac  /home/u/.haskoin-indexer/bitcoin-core-32.1/bitcoind
```

The program of the archive for 64-bit ARM has the SHA-256
`b128ee1d90f4517433d094925ac6a2e7f57b0cb354e9dc1c2c44cf0aa09716bd`, and
the one for 64-bit RISC-V
`4db1c53bddf16280d8fdff74cbe19cfbe1aecea8df952cead8c2b7bab1b1f563`.

To have no download at all, install Bitcoin Core 32.1 yourself: the
indexer takes the `bitcoind` of the `PATH`, or the one of `--bitcoind
PATH`. With a `bitcoind` on the `PATH`, the indexer asks once whether to
run a node of its own ([What a start does](managed-node.md#what-a-start-does)); `--bitcoind PATH` is an
answer. With `--node DIR` it runs no node, and downloads nothing.

## The Bitcoin Cash Node that the indexer downloads

On a network of Bitcoin Cash, the node of the indexer runs Bitcoin Cash
Node, and the indexer downloads it as it downloads Bitcoin Core on
Bitcoin: when `--bitcoind` names no program, neither the `PATH` nor the
folder of the indexer has a `bitcoind` of Bitcoin Cash Node, and you say
yes. A `bitcoind` of Bitcoin Core on the `PATH` does not count: the
indexer never runs the program of the other chain ([What a start does](managed-node.md#what-a-start-does)).
It downloads the archive of Bitcoin Cash Node 29.2.0 for the machine, 33
MB, from the release of the project on GitHub, where the download page
of <https://bitcoincashnode.org> sends you. The repository of the
indexer holds no part of Bitcoin Cash Node.

It asks first, and the Enter key alone is a yes:

```console
The machine has no bitcoind of Bitcoin Cash Node. The indexer can download Bitcoin Cash Node 29.2.0 for its node: 33 MB, from https://github.com/bitcoin-cash-node/bitcoin-cash-node/releases/download/v29.2.0/bitcoin-cash-node-29.2.0-x86_64-linux-gnu.tar.gz.
It keeps bitcoind in /home/u/.haskoin-indexer/bitcoin-cash-node-29.2.0/bitcoind, and only when the archive has the SHA-256 23bbe9ff749136a9b832a2a59023ce76a5391322c1ea2f4f24b5b91f035081bc.
Download it? [Y/n]
```

As for Bitcoin Core, any answer that is not `y` or `yes` downloads
nothing: `Nothing was downloaded. Install Bitcoin Cash Node 29.2.0
yourself, and give its program with --bitcoind PATH.` A program with no
terminal downloads nothing either. The project publishes no archive for
64-bit RISC-V: on such a machine, install Bitcoin Cash Node yourself.

The indexer holds the SHA-256 of each archive in its code
(`src/Haskoin/Indexer/Managed/Release.hs`), keeps `bitcoind` out of an
archive only when the archive has that SHA-256, and checks no signature:

| Machine | Archive | SHA-256 that the indexer holds |
|---|---|---|
| x86-64 | `bitcoin-cash-node-29.2.0-x86_64-linux-gnu.tar.gz` | `23bbe9ff749136a9b832a2a59023ce76a5391322c1ea2f4f24b5b91f035081bc` |
| 64-bit ARM | `bitcoin-cash-node-29.2.0-aarch64-linux-gnu.tar.gz` | `27e177e5a07dc78c2c0d18798ea2e3925111955509ecdc476e828e7ce8f46383` |

Bitcoin Cash Node signs its releases in another way than Bitcoin Core.
It signs no archive, and has no one list with the signatures of several
builders. Instead, some of its maintainers each publish a list of the
SHA-256 of the files of the release, signed with their own key, in the
repository `announcements` of the project on GitLab. For 29.2.0 there
are two such lists, by Calin Culianu and by im_uname, and both hold the
hashes of the table. The download page links a third one, of
freetrader, whose link answers 404. A good signature proves that the
holder of that key signed these hashes. It does not prove, as the
signatures of the builders of Bitcoin Core do, that several people
built the same files from the source. The project keeps the keys of its
maintainers in its source, in `contrib/gitian-signing/pubkeys.txt`, with
their fingerprints in `keys.txt` beside it.

1. Download the two signed lists, and the keys:

   ```console
   $ curl -O https://gitlab.com/bitcoin-cash-node/announcements/-/raw/master/release-sigs/29.2.0/SHA256SUMS.29.2.0.asc.Calin_Culianu
   $ curl -O https://gitlab.com/bitcoin-cash-node/announcements/-/raw/master/release-sigs/29.2.0/SHA256SUMS.29.2.0.asc.imaginary_username
   $ curl -O https://gitlab.com/bitcoin-cash-node/bitcoin-cash-node/-/raw/master/contrib/gitian-signing/pubkeys.txt
   $ gpg --import pubkeys.txt
   gpg: key C07A7C345E86B06C: public key "freetrader <freetrader@tuta.io>" imported
   gpg: key A9CA1D0EE3789741: public key "Andrea Suisani (sickpig) <sickpig@gmail.com>" imported
   gpg: key 21810A542031C02C: public key "Calin Culianu (NilacTheGrim) <calin.culianu@gmail.com>" imported
   gpg: key 33D777A4C467A4D1: public key "Jt Freeman <blockparty-sh@yandex.com>" imported
   gpg: key A93E50646A20ED95: public key "im_uname (2025) <im_uname@bitcoincashnode.org>" imported
   gpg: key C18C2DBD82B0202B: public key "freetrader-launchpad-signing (freetrader's launchpad signing key) <freetrader@tuta.io>" imported
   gpg: key 78642A8D1B590A7A: public key "BigBlockIfTrue (Gitian signing key for Bitcoin Cash Node) <info@bitcoinlogo.eu>" imported
   gpg: Total number processed: 7
   gpg:               imported: 7
   ```

2. Check the signature of each list:

   ```console
   $ gpg --verify SHA256SUMS.29.2.0.asc.Calin_Culianu
   gpg: Signature made Fri 02 Oct 2026 02:34:03 AM CEST
   gpg:                using DSA key D465135F97D0047E18E99DC321810A542031C02C
   gpg: Good signature from "Calin Culianu (NilacTheGrim) <calin.culianu@gmail.com>" [unknown]
   gpg: Signature notation: manu=2,2.5+1.12,0,3
   gpg: WARNING: This key is not certified with a trusted signature!
   gpg:          There is no indication that the signature belongs to the owner.
   Primary key fingerprint: D465 135F 97D0 047E 18E9  9DC3 2181 0A54 2031 C02C
   $ gpg --verify SHA256SUMS.29.2.0.asc.imaginary_username
   gpg: Signature made Fri 02 Oct 2026 02:32:04 AM CEST
   gpg:                using EDDSA key BA578BC691D53253036D02C8A93E50646A20ED95
   gpg:                issuer "im_uname@bitcoincashnode.org"
   gpg: Good signature from "im_uname (2025) <im_uname@bitcoincashnode.org>" [unknown]
   gpg: WARNING: The key's User ID is not certified with a trusted signature!
   gpg:          There is no indication that the signature belongs to the owner.
   Primary key fingerprint: BA57 8BC6 91D5 3253 036D  02C8 A93E 5064 6A20 ED95
   ```

   Each must say `Good signature`, and none `BAD signature`. The warning
   says that gpg cannot tell whose key this is: it imported the keys from
   the same project as the lists, and nobody that you trust has certified
   them. That part is yours. Compare the two fingerprints with a copy of
   the list of fingerprints that comes from another place than the keys,
   such as the mirror of the source of Bitcoin Cash Node on GitHub, or a
   copy of that source that you have:

   ```console
   $ curl -O https://raw.githubusercontent.com/bitcoin-cash-node/bitcoin-cash-node/master/contrib/gitian-signing/keys.txt
   $ grep -E 'D465135F97D0047E18E99DC321810A542031C02C|BA578BC691D53253036D02C8A93E50646A20ED95' keys.txt
   D465135F97D0047E18E99DC321810A542031C02C calin.culianu@gmail.com
   BA578BC691D53253036D02C8A93E50646A20ED95 im_uname@bitcoincashnode.org
   ```

   Both copies come from the project itself: they guard against a change
   of one of its places, not against the project. A key that someone you
   trust has certified, or a fingerprint that a maintainer gave you
   another way, proves more.

3. Compare the hashes of the signed lists with the table above, and with
   the file `src/Haskoin/Indexer/Managed/Release.hs` of the source that
   you build:

   ```console
   $ grep -h -E '(x86_64|aarch64)-linux-gnu.tar.gz' SHA256SUMS.29.2.0.asc.*
   27e177e5a07dc78c2c0d18798ea2e3925111955509ecdc476e828e7ce8f46383  bitcoin-cash-node-29.2.0-aarch64-linux-gnu.tar.gz
   23bbe9ff749136a9b832a2a59023ce76a5391322c1ea2f4f24b5b91f035081bc  bitcoin-cash-node-29.2.0-x86_64-linux-gnu.tar.gz
   27e177e5a07dc78c2c0d18798ea2e3925111955509ecdc476e828e7ce8f46383  bitcoin-cash-node-29.2.0-aarch64-linux-gnu.tar.gz
   23bbe9ff749136a9b832a2a59023ce76a5391322c1ea2f4f24b5b91f035081bc  bitcoin-cash-node-29.2.0-x86_64-linux-gnu.tar.gz
   $ grep -c -E '23bbe9ff749136a9b832a2a59023ce76a5391322c1ea2f4f24b5b91f035081bc|27e177e5a07dc78c2c0d18798ea2e3925111955509ecdc476e828e7ce8f46383' src/Haskoin/Indexer/Managed/Release.hs
   2
   ```

After a yes, the indexer prints the hash that it checked:

```console
Download it? [Y/n]
Downloading Bitcoin Cash Node 29.2.0.
Downloaded 33 MB.
Its SHA-256 is the one that the indexer holds for this archive: 23bbe9ff749136a9b832a2a59023ce76a5391322c1ea2f4f24b5b91f035081bc.
The node of the indexer is Bitcoin Cash Node 29.2.0, the bitcoind that the indexer downloaded: /home/u/.haskoin-indexer/bitcoin-cash-node-29.2.0/bitcoind.
```

It keeps the program at that path, for every network of Bitcoin Cash,
in a folder of its own beside the one of Bitcoin Core. As for Bitcoin
Core, the signed lists have the hashes of the archives, not of the files
inside them. To check the program that the indexer kept, compare it
with the one of an archive that you downloaded and checked yourself:

```console
$ tar -xzOf bitcoin-cash-node-29.2.0-x86_64-linux-gnu.tar.gz bitcoin-cash-node-29.2.0/bin/bitcoind | sha256sum
e883a170968fda3e05e6b9eedd5cf3216f2b392b2eb7c8517b345c341927f905  -
$ sha256sum ~/.haskoin-indexer/bitcoin-cash-node-29.2.0/bitcoind
e883a170968fda3e05e6b9eedd5cf3216f2b392b2eb7c8517b345c341927f905  /home/u/.haskoin-indexer/bitcoin-cash-node-29.2.0/bitcoind
```

The program of the archive for 64-bit ARM has the SHA-256
`2b3b5ff7fe46b57ff8ab3c6519e1625cb91fa081fb6ee00ff353e9ea8721f27c`.

To have no download at all, install Bitcoin Cash Node 29.2.0 yourself,
and give its `bitcoind` with `--bitcoind PATH`, or put it on the `PATH`
in the place of the one of Bitcoin Core.
