# The export of a wallet of hw

`hw-export.jsonl` is the file that `hw exportwallet` wrote for a throwaway
wallet, made for these tests from a random seed that was never written
down: no coin can ever be spent from it. The wallet has two portfolios,
each with its accounts on every network of `hw`, and a few labels of
addresses on regtest. Its master key has the fingerprint `0d434833`.

The file is BIP 329 in JSON lines, with the field `network` that `hw`
adds. The tests of wallet mode read its `xpub` records
(`test/Haskoin/Indexer/Wallet/ExportSpec.hs`), and its keys are the keys
of `test/Haskoin/Indexer/Wallet/TestKeys.hs`, whose addresses Bitcoin
Core and Bitcoin Cash Node derived
(`test/Haskoin/Indexer/Wallet/DeriveSpec.hs`).

# The descriptors that hw writes

`hw-descriptors.txt` holds, one a line, descriptors copied from the test
data of haskoin-wallet, `test/data/descriptors/` at commit
`89db82f099bf77d2607ae545f8c77fd22f611fbf`, for the specs of
`Haskoin.Indexer.Embedded` (`test/Haskoin/Indexer/EmbeddedSpec.hs`):

- lines 1 to 3: the fields `desc` of the sections `bip44`, `bip49` and
  `bip84` of `coldcard-export.json`, the accounts of the test wallet of hw
  (fingerprint `bc560f95`) on Bitcoin, in the form that `hw portfolios
  -v` shows: a key origin, the path `<0;1>/*` of BIP 389 and a checksum.
  The same file names the first receiving address of each account: `1KEn7jEXa7KCLeZy59dka5qRJBLnPMmrLj`,
  `3F2meb7rc8H1iij4Z4h7ZW4skSxFvyX6Ks` and
  `bc1qynnywxcvs9dwuqk8h53xzn9kpeyprgqeacxwtc`.
- lines 4 and 5: the fields `desc` of `core-watch-only.json`, which
  Bitcoin Core 32.1 wrote for the account `m/44'/1'/0'` of the same wallet
  on the test networks: one descriptor for each chain.

The `README.md` of that folder says how hw's maintainers checked the
checksums and the addresses, apart from hw: with the code of BIP 380, and
with Bitcoin Core 32.1.
