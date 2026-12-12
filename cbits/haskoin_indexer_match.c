/*
 * The match of a block against the tables of the keys of wallet mode.
 * haskoin_indexer_match.h says why and how to use it.
 */

#include <string.h>

#include "haskoin_indexer_match.h"
#include "haskoin_indexer_walk.h"

#ifndef __SIZEOF_INT128__
#error "the match kernel needs unsigned __int128 (GCC or Clang on a 64-bit processor)"
#endif

__extension__ typedef unsigned __int128 u128;

_Static_assert(sizeof(struct haskoin_indexer_match_table) == 48 &&
                   offsetof(struct haskoin_indexer_match_table, slots) == 0 &&
                   offsetof(struct haskoin_indexer_match_table, keys) == 8 &&
                   offsetof(struct haskoin_indexer_match_table, filter) == 16 &&
                   offsetof(struct haskoin_indexer_match_table, slot_count) == 24 &&
                   offsetof(struct haskoin_indexer_match_table, key_count) == 32 &&
                   offsetof(struct haskoin_indexer_match_table, filter_words) == 40,
               "a table is six words of 64 bits, at the places where "
               "Haskoin.Indexer.Wallet.Tip.Match writes them");

/* The records are those that the walk of a block writes
 * (haskoin_indexer_walk.h), which the Storable instances of
 * Haskoin.Indexer.Wallet.Rest.Block read: the places that this kernel
 * reads must be the places of their fields. */
_Static_assert(HASKOIN_INDEXER_MATCH_KEY == HASKOIN_INDEXER_SCAN_ADDRESS_KEY &&
                   HASKOIN_INDEXER_MATCH_OUTPUT == sizeof(struct haskoin_indexer_walk_output) &&
                   HASKOIN_INDEXER_MATCH_KEY_AT == offsetof(struct haskoin_indexer_walk_output, key) &&
                   HASKOIN_INDEXER_MATCH_KIND_AT == offsetof(struct haskoin_indexer_walk_output, found) &&
                   HASKOIN_INDEXER_MATCH_INPUT == sizeof(struct haskoin_indexer_walk_input) &&
                   offsetof(struct haskoin_indexer_walk_input, spent) == 0 &&
                   HASKOIN_INDEXER_MATCH_OUTPOINT_AT == offsetof(struct haskoin_indexer_walk_input, outpoint_at),
               "the records of the walk of a block");
_Static_assert(HASKOIN_INDEXER_SCAN_NO_ADDRESS == 0,
               "a record with no key has the kind byte 0, and every other "
               "kind (an address, an address after a token prefix) has a key");

#define KEY HASKOIN_INDEXER_MATCH_KEY
#define NONE HASKOIN_INDEXER_MATCH_NONE
#define FOUND HASKOIN_INDEXER_MATCH_FOUND
#define UNSURE HASKOIN_INDEXER_MATCH_UNSURE

/* The keys whose filter is read before any slot of them. */
#define GROUP 32

/* A word of a key: four bytes, the least significant first. */
static inline uint32_t word_at(const uint8_t *bytes)
{
    return (uint32_t)bytes[0] | (uint32_t)bytes[1] << 8 |
           (uint32_t)bytes[2] << 16 | (uint32_t)bytes[3] << 24;
}

/* A number below "count": the high 64 bits of its product with a hash. */
static inline uint64_t reduced(uint64_t hash, uint64_t count)
{
    return (uint64_t)(((u128)hash * count) >> 64);
}

/* The word of the filter of a key, of its second and third words. */
static inline uint64_t filter_word(uint64_t words, uint32_t w1, uint32_t w2)
{
    return reduced((uint64_t)w1 << 32 | w2, words);
}

/* The 3 bits of a key in its word, of its first word. */
static inline uint64_t filter_bits(uint32_t w0)
{
    return (uint64_t)1 << (w0 & 63) | (uint64_t)1 << (w0 >> 6 & 63) |
           (uint64_t)1 << (w0 >> 12 & 63);
}

/* 1 when the filter of a table has the 3 bits of the key at "key" set. */
static inline uint64_t passes(const struct haskoin_indexer_match_table *t,
                              const uint8_t *key)
{
    uint64_t bits = filter_bits(word_at(key));
    uint64_t word =
        t->filter[filter_word(t->filter_words, word_at(key + 4), word_at(key + 8))];
    return (word & bits) == bits;
}

void haskoin_indexer_match_filter(const uint32_t *keys, size_t count,
                                  uint64_t *filter, size_t words)
{
    /* A filter of no word has no place for a key, and the reader answers
     * UNSURE for such a table */
    if (words == 0)
        return;
    memset(filter, 0, words * sizeof *filter);
    for (size_t rank = 0; rank < count; rank++) {
        const uint32_t *key = keys + 3 * rank;
        filter[filter_word(words, key[1], key[2])] |= filter_bits(key[0]);
    }
}

/* Whether a table holds the key at "key": the path of the slots of
 * Haskoin.Indexer.Wallet.KeyTable.firstRank. A path with no empty slot,
 * or a rank that is not below the count of the keys, is UNSURE. */
static int holds(const struct haskoin_indexer_match_table *t,
                 const uint8_t *key)
{
    uint32_t w0 = word_at(key), w1 = word_at(key + 4), w2 = word_at(key + 8);
    uint64_t at = reduced((uint64_t)w2 << 32 | w0, t->slot_count);
    for (uint64_t step = 0; step < t->slot_count; step++) {
        uint64_t slot = t->slots[at];
        if (slot == 0)
            return NONE;
        if ((uint32_t)(slot >> 32) == w1) {
            /* A low half of 0 makes the largest number: no rank */
            uint64_t rank = (slot & 0xffffffffu) - 1;
            if (rank >= t->key_count)
                return UNSURE;
            if (t->keys[3 * rank] == w0 && t->keys[3 * rank + 2] == w2)
                return FOUND;
        }
        at = at + 1 == t->slot_count ? 0 : at + 1;
    }
    return UNSURE;
}

/* The keys of a group against a table: "has" says which of them to ask
 * (a record with no key has none). The filter of each first, with no
 * branch; then the slots of those that pass. */
static int match_group(const struct haskoin_indexer_match_table *t,
                       const uint8_t *const *keys, const uint64_t *has,
                       size_t count)
{
    uint64_t any = 0;
    for (size_t i = 0; i < count; i++)
        any |= has[i] & passes(t, keys[i]);
    if (!any)
        return NONE;
    for (size_t i = 0; i < count; i++)
        if (has[i] && passes(t, keys[i])) {
            int held = holds(t, keys[i]);
            if (held != NONE)
                return held;
        }
    return NONE;
}

/* The keys of records of "size" bytes, outputs or inputs, against a
 * table: those whose kind byte is not 0. */
static int match_records(const struct haskoin_indexer_match_table *t,
                         const uint8_t *records, size_t count, size_t size)
{
    const uint8_t *keys[GROUP];
    uint64_t has[GROUP];
    for (size_t from = 0; from < count; from += GROUP) {
        size_t n = count - from < GROUP ? count - from : GROUP;
        for (size_t i = 0; i < n; i++) {
            const uint8_t *record = records + size * (from + i);
            keys[i] = record + HASKOIN_INDEXER_MATCH_KEY_AT;
            has[i] = record[HASKOIN_INDEXER_MATCH_KIND_AT] != 0;
        }
        int status = match_group(t, keys, has, n);
        if (status != NONE)
            return status;
    }
    return NONE;
}

/* The first 12 bytes of the outpoint of each input, in the bytes of the
 * block, against a table. */
static int match_outpoints(const struct haskoin_indexer_match_table *t,
                           const uint8_t *inputs, size_t count,
                           const uint8_t *block, size_t block_size)
{
    const uint8_t *keys[GROUP];
    uint64_t has[GROUP];
    for (size_t from = 0; from < count; from += GROUP) {
        size_t n = count - from < GROUP ? count - from : GROUP;
        for (size_t i = 0; i < n; i++) {
            const uint8_t *input = inputs + HASKOIN_INDEXER_MATCH_INPUT * (from + i);
            uint32_t place;
            memcpy(&place, input + HASKOIN_INDEXER_MATCH_OUTPOINT_AT, sizeof place);
            if (block_size < KEY || place > block_size - KEY)
                return UNSURE;
            keys[i] = block + place;
            has[i] = 1;
        }
        int status = match_group(t, keys, has, n);
        if (status != NONE)
            return status;
    }
    return NONE;
}

/* Whether a table can be read: a slot and a word of filter at least. */
static int readable(const struct haskoin_indexer_match_table *t)
{
    return t->slot_count > 0 && t->filter_words > 0;
}

int haskoin_indexer_match_block(
    const struct haskoin_indexer_match_table *window,
    const struct haskoin_indexer_match_table *ids, size_t id_count,
    const uint8_t *outputs, size_t output_count, const uint8_t *inputs,
    size_t input_count, const uint8_t *block, size_t block_size)
{
    if (!readable(window))
        return UNSURE;
    for (size_t t = 0; t < id_count; t++)
        if (!readable(ids + t))
            return UNSURE;
    int status = match_records(window, outputs, output_count,
                               HASKOIN_INDEXER_MATCH_OUTPUT);
    if (status == NONE)
        status = match_records(window, inputs, input_count,
                               HASKOIN_INDEXER_MATCH_INPUT);
    for (size_t t = 0; t < id_count && status == NONE; t++)
        status = match_outpoints(ids + t, inputs, input_count, block,
                                 block_size);
    return status;
}
