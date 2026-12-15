# Wallet mode

Wallet mode is the second mode of the indexer, for a user who wants the
answers for the accounts of a wallet, and not the room of the whole
index. It follows only those accounts, keeps the whole history of each,
and lets its node delete each block once it has read it. The whole index
stays the mode of a start that asks for nothing, as before.

The two modes never share a folder. A wallet index has no manifest, and
a start that took its folder for an empty one would build a whole index
in it. So a folder of wallet mode holds a mode file, `wallet`, and a
start reads it right after it has locked the folder, before it chooses a
node: the node of the whole index keeps every block, and a node of
wallet mode deletes them (`Haskoin.Indexer.Wallet.Mode.Start`). The
first build looks for the file too, before it reads or writes anything,
for the callers other than the program. The program asks for wallet
mode with `--wallet` at the first start of an index ("The program in
wallet mode").

The first start of wallet mode asks before its first sync, as the first
start of the node of the indexer asks before it runs one: it lists the
accounts, by their type and their origin, says that an account with
transactions added later costs a new read of the whole chain, and, on a
node of the user's with `prune=1`, that the indexer deletes the blocks
that the node keeps (`Haskoin.Indexer.Wallet.Mode.Question`). A new
first sync links the seen set of the index into its new folder, rather
than copy it, so the first start also tests that the filesystem of the folder
makes hard links, and is refused when it does not.

The design of wallet mode is in these files:

- [node.md](node.md): driving the node, its prunes and its network;
- [rest.md](rest.md): reading the blocks through REST;
- [seen-set.md](seen-set.md): the seen set of output keys;
- [wallet-index.md](wallet-index.md): the watched window, the tip layer,
  the wallet store, the fold and the journal;
- [answers.md](answers.md): the answers of wallet mode;
- [follower.md](follower.md): the follower of wallet mode;
- [program.md](program.md): the program in wallet mode;
- [new-first-sync.md](new-first-sync.md): a new first sync, and adding
  an account.

## Descriptors

The code is in `Haskoin.Indexer.Wallet`, and it is pure apart from the
reading of the input (`readSource` of `Wallet.Input`).

**What the user gives.** The accounts are output descriptors of BIP 380
and BIP 389, one a line: `pkh(KEY)`, `wpkh(KEY)` and `sh(wpkh(KEY))`,
where KEY is an extended public key with an optional origin
`[fingerprint/path]`, then `/<0;1>/*`, or two lines with `/0/*` and `/1/*`.
A checksum after `#` is checked when it is there. A key of SLIP-132 may
stand alone, because its version bytes say the type: `zpub` and `vpub`
mean `wpkh`, `ypub` and `upub` mean `sh(wpkh)`. The file of
`hw exportwallet` (BIP 329 in JSON lines) gives the same descriptors.
Only its `xpub` records of the network of the index are taken, and each
becomes a descriptor from its fields `origin` and `ref`. The input is a
file that only its owner can read or change, or standard input, never
the command line: the keys give every address of the wallet, and a
command line is shown to every user of the machine.

**What it refuses.** A wrong descriptor must give a refusal, never wrong
answers, so the reader takes only the forms above, and refuses each
other form with its own message:

- an `xpub` or a `tpub` alone, which says no type of address: the message
  shows the three descriptors to write;
- `tr`, multisig and every other script, which this version does not
  follow, and segwit on Bitcoin Cash;
- a hardened step after the key, which needs a private key, and every
  private key;
- a key of mainnet on a test network, or the reverse;
- an account of which the input gives one chain only. A wallet uses both
  chains, and a chain added later, once its past is in blocks that the
  index has read, would cost a new first sync.

No message names a key or an address: a message names the type, the
origin, a network or a line.

**The same account in another form.** Two descriptors are the same
account when they have the same type, and their keys have the same
public key and chain code. Those are exactly what derives the addresses,
so two descriptors with the same identity watch the same addresses. The
rest of the text of a key changes no address: its version bytes, its
depth, its parent and its index. The origin is a note that nothing
checks. So a `zpub` and the `wpkh(xpub...)` of its key are one account,
and so is the same key under another origin. The same key with another
type pays other scripts: `pkh` and `wpkh` of one key share no address,
and are two accounts.

**Derivation.** The script of index `i` of a chain is that of the
address that haskoin-core gives the key `i` of the chain
(`tryDerivePubPath`, then `xPubAddr`, `xPubWitnessAddr` or
`xPubCompatWitnessAddr`). Its address key is `addressKey` of the whole
index: one function names an address everywhere. The key of each chain
is derived once, when the descriptor is read.

Measured on 2026-12-07 with the release build, on 24 cores with both
mainnet nodes running (load 1.2 to 2.0), with a time slice of 1 ms:

| What | Wall time | Per address |
|---|---|---|
| 100,001 address keys of one chain, 1 core | 2.04 s | 20.3 µs |
| The child keys alone, 1 core | 1.90 s | 18.9 µs |
| The scripts, without their address keys, 1 core | 1.98 s | 19.8 µs |
| 4 chains of 100,001, one after the other, 1 core | 8.14 s | 20.3 µs |
| 4 chains of 100,001, one thread each, 4 cores | 2.7 s | 6.7 µs |

The derivation of the elliptic curve point is 93% of the cost: the
address and its key add 1.4 µs. Each address allocates 63 KB that
lives a moment (34 KB of them in the derivation of the child key), so the
collector takes 1.3% of the time and the largest heap stays below 1 MB.
The functions are pure, so the chains of a wallet, or parts of one
chain, derive on several cores with the same code: 4 chains take 2.7 s
on 4 cores instead of 8.1 s on one. A cheaper derivation would need a
second one beside haskoin-core's, which could differ from it.

## The mode file

The file `wallet` of the folder of a wallet index says that the folder
is one, and holds every state of the index that a start must know: its
network, the width of its fingerprints, the generation that answers,
whether the node that the indexer runs still needs `-reindex` for a new
first sync, whether the indexer turned the node's network off, and the
last request of a new first sync that the index took. A start reads them
in one place, before it starts a node. The code is
`Haskoin.Indexer.Wallet.Mode.File`, whose header lists each field, its
values and what its absence means. An example, during a new first sync
on the node that the indexer runs, whose network the indexer turned off,
which a request of a program that embeds the indexer began:

```
haskoin-indexer-wallet 1
network btc
width 64
live wallet-8
reindex started
offline first
request 5f0c2e9a41d3b8c76e1f0a9d2b4c6e83
end
```

- **Text, as the manifest.** A first line with the name of the format and
  its version, one field on each line, a name and a value with one space
  between them, and a last line `end`. Without the last line, a file cut
  at the end of a line would read as a file with fewer fields, which may
  drop the `-reindex` of a sync or a network that the indexer turned off.
- **Refused, never taken for no file.** A file that this version cannot
  read whole is refused, with its reason: a field that it does not know,
  a value outside the set of its field, a field twice, a line of another
  form, a missing field that is required. Taken for no file, it would let
  a start build a whole index in the folder, or a new wallet index over
  the old one. A version that adds a field gives its absence the meaning
  of the state before it: a newer program reads an older file as it is.
- **Each field is acted on.** A start acts on every field that it reads:
  `offline` by the calls of "Driving the node", `reindex` and `request`
  by "A new first sync". The value of `offline` is `first`, the node of
  the index: the indexer runs no other node.
- **One write at a time.** The start and the follower change the file,
  each its own fields. Each change
  takes the fields as the last change left them, under a lock in memory,
  runs again the check that it depends on, changes its own fields, and
  writes the whole file under another name, synced, then renamed
  (`Haskoin.Indexer.Wallet.Mode.Folder`).
- **Not the frame of a marker.** A marker of the first build is binary
  after its first line, and a marker that does not decode counts as no
  marker, which is right for a step that can run again, and wrong here.
