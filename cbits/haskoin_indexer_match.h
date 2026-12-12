/*
 * The match kernel of haskoin-indexer: whether a block of wallet mode
 * may concern the wallet, asked of the tables of its keys at once.
 *
 * Why: wallet mode reads every block of the chain, and asks of each
 * output, and of each output that an input spends, whether the window
 * of the wallet watches its address key; and of each input whether it
 * spends an output of a wallet transaction, by the first 12 bytes of the
 * id. About 30,000 questions for a late block of Bitcoin, nearly every
 * answer no. One by one in Haskell they took 1.65 ms a block in the one
 * thread that applies the blocks, the limit of a first sync. This kernel
 * asks them all in one call, and the exact pass of
 * Haskoin.Indexer.Wallet.Tip runs only when one answer is yes.
 *
 * The tables. A table is a set of keys of 12 bytes of
 * Haskoin.Indexer.Wallet.KeyTable, as its arrays are in memory: the
 * three words of each key by rank ("keys"), the slots, and the filter.
 * A word is four bytes of a key, the least significant first. A slot is
 * 0 when empty, or the second word of a key in its high 32 bits and its
 * rank plus one in its low 32 bits. The path of a key starts at the high
 * 64 bits of the product of its third and first words, as one number of
 * 64 bits (the third the high half), and the count of the slots, and
 * goes to the next slot, past the last to the first, until an empty one.
 * The module of the Haskell table says why.
 *
 * The filter. One word of 64 bits for each 4 keys of a table, built by
 * haskoin_indexer_match_filter: a key sets 3 bits of one word. Its word
 * is the high 64 bits of the product of its second and third words, as
 * one number (the second the high half), and the count of the words; its
 * bits are bits 0-5, 6-11 and 12-17 of its first word, each a bit number.
 * A key that the table holds has its 3 bits set, so a key with one of
 * them clear is not in the table: that answer reads one word, in an
 * array of 2 bytes a key that stays in the cache of the processor, where
 * the slots of a window of 600,000 keys take 9.6 MB. About 1 key in 110
 * that the table does not hold has its 3 bits set (0.9 % on 16 blocks of
 * mainnet); it is then looked up in the slots, so the answer stays exact.
 *
 * The order of the work. The keys go by groups of 32: first the filter
 * of each, with no branch, so that the processor reads the 32 words at
 * once; then, only in a group where one passed, the slots of those that
 * passed. A lookup in the slots ends at an empty slot after a count of
 * slots that no processor can guess; the branches that it takes, for
 * each key, cost more than the reads.
 *
 * The block. Its records are those of Haskoin.Indexer.Wallet.Rest.Block:
 * an output is HASKOIN_INDEXER_MATCH_OUTPUT bytes, with its key at
 * HASKOIN_INDEXER_MATCH_KEY_AT and a kind byte at
 * HASKOIN_INDEXER_MATCH_KIND_AT that is 0 when it has no key; an input
 * is HASKOIN_INDEXER_MATCH_INPUT bytes, the output that it spends first,
 * as an output is, then at HASKOIN_INDEXER_MATCH_OUTPOINT_AT the place
 * of its outpoint in the bytes of the block, a uint32_t in the byte order
 * of the processor, as the Storable instance of the record writes it.
 * The first 12 bytes of the outpoint are those of the id of the
 * transaction that it spends from.
 *
 * The answer is exact, as the questions of the pass ask them: an output
 * or a spent output whose kind byte is not 0 and whose key is in the
 * window, or an input whose first 12 bytes of outpoint are in a table of
 * ids. A table that is not well formed, or an outpoint past the end of
 * the block, gives HASKOIN_INDEXER_MATCH_UNSURE: the caller then runs the
 * exact pass, as for a key found, and the kernel never reads outside the
 * memory that it is given.
 *
 * The code is C11 with unsigned __int128 of GCC and Clang for the
 * products, as the table in Haskell takes them; the words of a key are
 * read byte by byte, the least significant first, as the table in Haskell
 * reads them, so the alignment of the records does not matter. The
 * functions allocate no memory, keep no state and do no input or output.
 *
 * Haskoin.Indexer.Wallet.Tip.Match is the Haskell binding of
 * haskoin_indexer_match_block, and Haskoin.Indexer.Wallet.KeyTable that
 * of haskoin_indexer_match_filter.
 */

#ifndef HASKOIN_INDEXER_MATCH_H
#define HASKOIN_INDEXER_MATCH_H

#include <stddef.h>
#include <stdint.h>

/* Bytes of a key. */
#define HASKOIN_INDEXER_MATCH_KEY 12

/* Bytes of an output and of an input of a block. */
#define HASKOIN_INDEXER_MATCH_OUTPUT 32
#define HASKOIN_INDEXER_MATCH_INPUT 40

/* Where the key, the kind byte and the place of the outpoint are. */
#define HASKOIN_INDEXER_MATCH_KEY_AT 16
#define HASKOIN_INDEXER_MATCH_KIND_AT 28
#define HASKOIN_INDEXER_MATCH_OUTPOINT_AT 32

/* What haskoin_indexer_match_block answers. */
enum haskoin_indexer_match_status {
    /* No key of the block is in a table. */
    HASKOIN_INDEXER_MATCH_NONE = 0,
    /* A key of the block is in a table. */
    HASKOIN_INDEXER_MATCH_FOUND = 1,
    /* The call cannot tell: a table is not well formed (no slot or no
     * word of filter, a rank of a slot that is not below the count of the
     * keys, or no empty slot on the path of a key), or an outpoint passes
     * the end of the block. */
    HASKOIN_INDEXER_MATCH_UNSURE = 2,
};

/* A table, as the arrays of Haskoin.Indexer.Wallet.KeyTable are. Six
 * words of 64 bits, which the binding writes in this order. */
struct haskoin_indexer_match_table {
    const uint64_t *slots;
    const uint32_t *keys;
    const uint64_t *filter;
    uint64_t slot_count;
    /* the count of the keys: "keys" holds three times as many words */
    uint64_t key_count;
    uint64_t filter_words;
};

/*
 * Writes into "filter", of "words" words, the filter of the "count" keys
 * at "keys", three words each (see the head of the file). Writes nothing
 * when "words" is 0.
 */
void haskoin_indexer_match_filter(const uint32_t *keys, size_t count,
                                  uint64_t *filter, size_t words);

/*
 * Whether a block has a key in the tables: its "output_count" outputs at
 * "outputs" and the outputs that its "input_count" inputs at "inputs"
 * spend, against "window"; then the first 12 bytes of the outpoint of
 * each input, in the "block_size" bytes at "block", against each of the
 * "id_count" tables at "ids". Answers a status of the enum.
 *
 * A pointer of an array of no element may be NULL, as may "ids" and
 * "block" when "id_count" is 0.
 */
int haskoin_indexer_match_block(
    const struct haskoin_indexer_match_table *window,
    const struct haskoin_indexer_match_table *ids, size_t id_count,
    const uint8_t *outputs, size_t output_count, const uint8_t *inputs,
    size_t input_count, const uint8_t *block, size_t block_size);

#endif
