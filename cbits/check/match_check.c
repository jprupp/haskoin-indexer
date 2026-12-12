/*
 * A check of the match kernel, for run.sh, which compiles it with the
 * address and undefined-behaviour sanitizers. It builds tables as
 * Haskoin.Indexer.Wallet.KeyTable places them, and blocks of random
 * records, some of whose keys and outpoints the tables hold, and compares
 * each answer with a search of every key of every table. It checks that a
 * record with no key, and a key that only shares its filter bits with a
 * key of a table, are no match; that a key of a table is found as an
 * output, a spent output and an outpoint, for tables of 0 to 50,000 keys,
 * also behind a key of the same second word and past the last slot; that
 * a table that is not well formed and an outpoint past the end of the
 * block give UNSURE; and that a filter of no word is not written. Each
 * array lies at the very end of its own allocation, so that a read or a
 * write past its end is caught.
 *
 * Prints what failed, then the count of failures, and exits with 1 when
 * there is one.
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "haskoin_indexer_match.h"

__extension__ typedef unsigned __int128 u128;

#define KEY HASKOIN_INDEXER_MATCH_KEY
#define OUTPUT HASKOIN_INDEXER_MATCH_OUTPUT
#define INPUT HASKOIN_INDEXER_MATCH_INPUT
#define KEY_AT HASKOIN_INDEXER_MATCH_KEY_AT
#define KIND_AT HASKOIN_INDEXER_MATCH_KIND_AT
#define OUTPOINT_AT HASKOIN_INDEXER_MATCH_OUTPOINT_AT
#define NONE HASKOIN_INDEXER_MATCH_NONE
#define FOUND HASKOIN_INDEXER_MATCH_FOUND
#define UNSURE HASKOIN_INDEXER_MATCH_UNSURE

static int failures = 0;

static void fail(const char *what, size_t a, size_t b)
{
    if (failures++ < 20)
        printf("FAIL %s: %zu %zu\n", what, a, b);
}

/* splitmix64: a fixed sequence of numbers that look random */
static uint64_t seed = 0x243f6a8885a308d3u;

static uint64_t next_random(void)
{
    uint64_t z = (seed += 0x9e3779b97f4a7c15u);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
    return z ^ (z >> 31);
}

/* "size" bytes at the end of an allocation of exactly that many, or of 16
 * for no byte. */
static void *at_end(size_t size, void **allocation)
{
    /* No bytes: the end of an allocation of 16, aligned for any word */
    uint8_t *memory = malloc(size > 0 ? size : 16);
    if (!memory) {
        printf("no memory\n");
        exit(2);
    }
    *allocation = memory;
    return memory + (size > 0 ? 0 : 16);
}

static uint32_t word_at(const uint8_t *bytes)
{
    return (uint32_t)bytes[0] | (uint32_t)bytes[1] << 8 |
           (uint32_t)bytes[2] << 16 | (uint32_t)bytes[3] << 24;
}

static uint64_t reduced(uint64_t hash, uint64_t count)
{
    return (uint64_t)(((u128)hash * count) >> 64);
}

/* A table of keys, its arrays each at the end of an allocation. */
struct built {
    struct haskoin_indexer_match_table table;
    uint8_t *bytes; /* the keys, 12 bytes each, for the search */
    size_t count;
    void *allocations[4];
};

/* A table of the keys at "bytes", placed as KeyTable places them: twice
 * as many slots as keys and at least 8, each rank in the first empty slot
 * of its path; and its filter of one word for each 4 keys, at least one. */
static struct built build(const uint8_t *bytes, size_t count)
{
    struct built b;
    size_t slots = count < 4 ? 8 : 2 * count;
    size_t words = count < 4 ? 1 : (count + 3) / 4;
    uint32_t *keys = at_end(3 * count * sizeof *keys, &b.allocations[0]);
    uint64_t *slot = at_end(slots * sizeof *slot, &b.allocations[1]);
    uint64_t *filter = at_end(words * sizeof *filter, &b.allocations[2]);
    b.bytes = at_end(count * KEY, &b.allocations[3]);
    if (count > 0)
        memcpy(b.bytes, bytes, count * KEY);
    b.count = count;
    memset(slot, 0, slots * sizeof *slot);
    for (size_t rank = 0; rank < count; rank++) {
        const uint8_t *key = bytes + rank * KEY;
        uint32_t w0 = word_at(key), w1 = word_at(key + 4), w2 = word_at(key + 8);
        keys[3 * rank] = w0;
        keys[3 * rank + 1] = w1;
        keys[3 * rank + 2] = w2;
        uint64_t at = reduced((uint64_t)w2 << 32 | w0, slots);
        while (slot[at] != 0)
            at = at + 1 == slots ? 0 : at + 1;
        slot[at] = (uint64_t)w1 << 32 | (rank + 1);
    }
    haskoin_indexer_match_filter(keys, count, filter, words);
    b.table = (struct haskoin_indexer_match_table){
        .slots = slot,
        .keys = keys,
        .filter = filter,
        .slot_count = slots,
        .key_count = count,
        .filter_words = words,
    };
    return b;
}

static void release(struct built *b)
{
    for (int i = 0; i < 4; i++)
        free(b->allocations[i]);
}

static int held_by(const struct built *b, const uint8_t *key)
{
    for (size_t i = 0; i < b->count; i++)
        if (memcmp(b->bytes + i * KEY, key, KEY) == 0)
            return 1;
    return 0;
}

static void random_bytes(uint8_t *bytes, size_t count)
{
    for (size_t i = 0; i < count; i++)
        bytes[i] = (uint8_t)next_random();
}

/* The place of the outpoint of an input, in the byte order of the
 * processor, as the Storable instance of a record writes it. */
static void set_place(uint8_t *input, uint32_t place)
{
    memcpy(input + OUTPOINT_AT, &place, sizeof place);
}

static uint32_t place_of(const uint8_t *input)
{
    uint32_t place;
    memcpy(&place, input + OUTPOINT_AT, sizeof place);
    return place;
}

/* A kind byte: 0 (no key) for one record in 8, else 1 (an address) or 2
 * (an address after a token prefix of Bitcoin Cash), as the walk of a
 * block writes them. */
static uint8_t random_kind(void)
{
    return next_random() % 8 == 0 ? 0 : (uint8_t)(1 + next_random() % 2);
}

/* A block of random records: outputs and inputs with random keys and
 * kinds, and outpoints at random places of the block. */
struct block {
    uint8_t *outputs, *inputs, *bytes;
    size_t output_count, input_count, size;
    void *allocations[3];
};

static struct block random_block(size_t outputs, size_t inputs, size_t size)
{
    struct block k;
    k.outputs = at_end(outputs * OUTPUT, &k.allocations[0]);
    k.inputs = at_end(inputs * INPUT, &k.allocations[1]);
    k.bytes = at_end(size, &k.allocations[2]);
    k.output_count = outputs;
    k.input_count = inputs;
    k.size = size;
    random_bytes(k.outputs, outputs * OUTPUT);
    random_bytes(k.inputs, inputs * INPUT);
    random_bytes(k.bytes, size);
    for (size_t o = 0; o < outputs; o++)
        k.outputs[o * OUTPUT + KIND_AT] = random_kind();
    for (size_t p = 0; p < inputs; p++) {
        uint8_t *input = k.inputs + p * INPUT;
        input[KIND_AT] = random_kind();
        set_place(input, (uint32_t)(next_random() % (size - KEY + 1)));
    }
    return k;
}

static void free_block(struct block *k)
{
    for (int i = 0; i < 3; i++)
        free(k->allocations[i]);
}

static const uint8_t *outpoint_of(const struct block *k, size_t p)
{
    return k->bytes + place_of(k->inputs + p * INPUT);
}

static int ask(const struct built *window, const struct haskoin_indexer_match_table *ids,
               size_t id_count, const struct block *k)
{
    return haskoin_indexer_match_block(&window->table, ids, id_count, k->outputs,
                                       k->output_count, k->inputs, k->input_count,
                                       k->bytes, k->size);
}

/* What the kernel must answer, by a search of every key. */
static int searched(const struct built *window, const struct built *ids,
                    size_t id_count, const struct block *k)
{
    for (size_t o = 0; o < k->output_count; o++) {
        const uint8_t *output = k->outputs + o * OUTPUT;
        if (output[KIND_AT] != 0 && held_by(window, output + KEY_AT))
            return FOUND;
    }
    for (size_t p = 0; p < k->input_count; p++) {
        const uint8_t *input = k->inputs + p * INPUT;
        if (input[KIND_AT] != 0 && held_by(window, input + KEY_AT))
            return FOUND;
    }
    for (size_t t = 0; t < id_count; t++)
        for (size_t p = 0; p < k->input_count; p++)
            if (held_by(&ids[t], outpoint_of(k, p)))
                return FOUND;
    return NONE;
}

/* Blocks against tables that hold some of their keys, each answer against
 * the search. */
static void check_against_search(void)
{
    size_t answers[2] = {0, 0};
    for (int round = 0; round < 400; round++) {
        size_t outputs = next_random() % 200, inputs = next_random() % 200;
        struct block k = random_block(outputs, inputs, 2000 + next_random() % 3000);
        /* Tables of random keys, and of keys of the block now and then */
        size_t counts[3] = {next_random() % 300, next_random() % 20, next_random() % 5};
        uint8_t *keys[3];
        struct built tables[3];
        for (int t = 0; t < 3; t++) {
            keys[t] = malloc(counts[t] * KEY + 1);
            random_bytes(keys[t], counts[t] * KEY);
            for (size_t i = 0; i < counts[t]; i++) {
                if (next_random() % (t == 0 ? 200 : 16) != 0)
                    continue;
                const uint8_t *from;
                if (t == 0 && outputs > 0 && next_random() % 2 == 0)
                    from = k.outputs + (next_random() % outputs) * OUTPUT + KEY_AT;
                else if (t == 0 && inputs > 0)
                    from = k.inputs + (next_random() % inputs) * INPUT + KEY_AT;
                else if (inputs > 0)
                    from = outpoint_of(&k, next_random() % inputs);
                else
                    continue;
                memcpy(keys[t] + i * KEY, from, KEY);
            }
            tables[t] = build(keys[t], counts[t]);
        }
        struct haskoin_indexer_match_table ids[2] = {tables[1].table, tables[2].table};
        int expected = searched(&tables[0], tables + 1, 2, &k);
        int got = ask(&tables[0], ids, 2, &k);
        if (got != expected)
            fail("an answer against the search (round, answer)", (size_t)round, (size_t)got);
        answers[expected]++;
        for (int t = 0; t < 3; t++) {
            release(&tables[t]);
            free(keys[t]);
        }
        free_block(&k);
    }
    /* Both answers, often enough to mean something */
    if (answers[NONE] < 50 || answers[FOUND] < 50)
        fail("rounds of each answer (none, found)", answers[NONE], answers[FOUND]);
}

/* Every key of tables of many sizes, as an output, a spent output and an
 * outpoint, is found; as a record of an address, then of an address with
 * tokens, in turn. */
static void check_every_key_found(void)
{
    size_t sizes[] = {1, 3, 4, 8, 1000, 50000};
    for (size_t s = 0; s < sizeof sizes / sizeof *sizes; s++) {
        size_t count = sizes[s];
        uint8_t *keys = malloc(count * KEY);
        random_bytes(keys, count * KEY);
        struct built table = build(keys, count);
        struct built empty = build(NULL, 0);
        struct block k = random_block(1, 1, 64);
        for (size_t i = 0; i < count; i++) {
            const uint8_t *key = keys + i * KEY;
            uint8_t kind = (uint8_t)(1 + i % 2);
            memcpy(k.outputs + KEY_AT, key, KEY);
            k.outputs[KIND_AT] = kind;
            k.inputs[KIND_AT] = 0;
            if (ask(&table, NULL, 0, &k) != FOUND)
                fail("a key of the table as an output (keys, rank)", count, i);
            k.outputs[KIND_AT] = 0;
            memcpy(k.inputs + KEY_AT, key, KEY);
            k.inputs[KIND_AT] = kind;
            if (ask(&table, NULL, 0, &k) != FOUND)
                fail("a key of the table as a spent output (keys, rank)", count, i);
            k.inputs[KIND_AT] = 0;
            memcpy(k.bytes + 10, key, KEY);
            set_place(k.inputs, 10);
            if (ask(&empty, &table.table, 1, &k) != FOUND)
                fail("a key of the table as an outpoint (keys, rank)", count, i);
            if (ask(&empty, NULL, 0, &k) != NONE)
                fail("no key without a table (keys, rank)", count, i);
        }
        free_block(&k);
        release(&empty);
        release(&table);
        free(keys);
    }
}

/* A record with no key is not asked; a key that differs from a key of the
 * table in its byte 3 alone has the same word and bits of filter, and is
 * no match. */
static void check_no_match(void)
{
    uint8_t keys[100 * KEY];
    random_bytes(keys, sizeof keys);
    struct built table = build(keys, 100);
    struct block k = random_block(1, 1, 64);
    memcpy(k.outputs + KEY_AT, keys, KEY);
    k.outputs[KIND_AT] = 0;
    memcpy(k.inputs + KEY_AT, keys + KEY, KEY);
    k.inputs[KIND_AT] = 0;
    if (ask(&table, NULL, 0, &k) != NONE)
        fail("records of a watched key with no kind (outputs, inputs)", 1, 1);
    k.inputs[KIND_AT] = 1;
    random_bytes(k.inputs + KEY_AT, KEY);
    for (size_t i = 0; i < 100; i++) {
        uint8_t near[KEY];
        memcpy(near, keys + i * KEY, KEY);
        near[3] ^= 0x80;
        if (held_by(&table, near))
            continue;
        /* the word of the filter and the 3 bits, as the header gives them */
        uint32_t w0 = word_at(near);
        uint64_t bits = (uint64_t)1 << (w0 & 63) | (uint64_t)1 << (w0 >> 6 & 63) |
                        (uint64_t)1 << (w0 >> 12 & 63);
        uint64_t word = table.table.filter[reduced(
            (uint64_t)word_at(near + 4) << 32 | word_at(near + 8), table.table.filter_words)];
        if ((word & bits) != bits)
            fail("a key that differs in byte 3 passes the filter (rank)", i, 0);
        memcpy(k.outputs + KEY_AT, near, KEY);
        k.outputs[KIND_AT] = 1;
        if (ask(&table, NULL, 0, &k) != NONE)
            fail("a key that only shares the filter is no match (rank)", i, 0);
    }
    free_block(&k);
    release(&table);
}

/* A key behind a slot that holds its second word but another key is
 * found: tables whose keys come in pairs that differ in byte 3 alone, so
 * that both keys of a pair have the same second word and start their path
 * at the same slot, and the second lies behind the first. */
static void check_shared_second_word(void)
{
    size_t counts[] = {2, 1000};
    for (size_t c = 0; c < sizeof counts / sizeof *counts; c++) {
        size_t count = counts[c];
        uint8_t *keys = malloc(count * KEY);
        for (size_t i = 0; i < count; i += 2) {
            random_bytes(keys + i * KEY, KEY);
            memcpy(keys + (i + 1) * KEY, keys + i * KEY, KEY);
            keys[(i + 1) * KEY + 3] ^= 0x80;
        }
        struct built table = build(keys, count);
        struct built empty = build(NULL, 0);
        struct block k = random_block(1, 1, 64);
        for (size_t i = 1; i < count; i += 2) {
            const uint8_t *key = keys + i * KEY;
            memcpy(k.outputs + KEY_AT, key, KEY);
            k.outputs[KIND_AT] = 1;
            k.inputs[KIND_AT] = 0;
            if (ask(&table, NULL, 0, &k) != FOUND)
                fail("the second key of a pair as an output (keys, rank)", count, i);
            k.outputs[KIND_AT] = 0;
            memcpy(k.inputs + KEY_AT, key, KEY);
            k.inputs[KIND_AT] = 1;
            if (ask(&table, NULL, 0, &k) != FOUND)
                fail("the second key of a pair as a spent output (keys, rank)", count, i);
            k.inputs[KIND_AT] = 0;
            memcpy(k.bytes + 10, key, KEY);
            set_place(k.inputs, 10);
            if (ask(&empty, &table.table, 1, &k) != FOUND)
                fail("the second key of a pair as an outpoint (keys, rank)", count, i);
        }
        free_block(&k);
        release(&empty);
        release(&table);
        free(keys);
    }
}

/* The keys of KeyTableSpec whose path passes the last slot: 4 keys take 8
 * slots, and a third word whose high byte is 0xff starts each path at
 * slot 7, so the keys take slots 7, 0, 1 and 2. Each is found as an
 * output; a fifth key, not in the table, ends at the empty slot 3. */
static void check_last_slot(void)
{
    uint8_t keys[5 * KEY];
    memset(keys, 0, sizeof keys);
    for (int n = 1; n <= 5; n++) {
        keys[(n - 1) * KEY] = (uint8_t)n;
        keys[(n - 1) * KEY + 4] = (uint8_t)n;
        keys[(n - 1) * KEY + 11] = 0xff;
    }
    struct built table = build(keys, 4);
    /* The premise: ranks 0 to 3, plus one, in slots 7, 0, 1 and 2 */
    const uint64_t *slot = table.table.slots;
    if (table.table.slot_count != 8 || (slot[7] & 0xffffffffu) != 1 ||
        (slot[0] & 0xffffffffu) != 2 || (slot[1] & 0xffffffffu) != 3 ||
        (slot[2] & 0xffffffffu) != 4)
        fail("the keys take slots 7, 0, 1 and 2 (slots, rank in slot 0)",
             (size_t)table.table.slot_count, (size_t)(slot[0] & 0xffffffffu));
    struct block k = random_block(1, 0, 16);
    k.outputs[KIND_AT] = 1;
    for (int n = 1; n <= 5; n++) {
        memcpy(k.outputs + KEY_AT, keys + (n - 1) * KEY, KEY);
        if (ask(&table, NULL, 0, &k) != (n <= 4 ? FOUND : NONE))
            fail("a key whose path passes the last slot (n, expected)", (size_t)n, n <= 4 ? FOUND : NONE);
    }
    free_block(&k);
    release(&table);
}

/* A filter of no word: nothing is written, not even a first word. */
static void check_no_word(void)
{
    uint32_t keys[3 * 3] = {1, 2, 3, 4, 5, 6, 7, 8, 9};
    void *allocation;
    uint64_t *filter = at_end(0, &allocation);
    haskoin_indexer_match_filter(keys, 3, filter, 0);
    free(allocation);
}

/* What the kernel cannot tell. */
static void check_unsure(void)
{
    uint8_t keys[10 * KEY];
    random_bytes(keys, sizeof keys);
    struct built table = build(keys, 10);
    struct built empty = build(NULL, 0);
    /* An outpoint whose 12 bytes pass the end of the block, then end at it */
    struct block k = random_block(0, 1, 64);
    set_place(k.inputs, 64 - KEY + 1);
    if (ask(&empty, &table.table, 1, &k) != UNSURE)
        fail("an outpoint past the end", 64 - KEY + 1, 0);
    if (ask(&empty, NULL, 0, &k) != NONE)
        fail("an outpoint past the end with no table of ids", 64 - KEY + 1, 0);
    set_place(k.inputs, 64 - KEY);
    memcpy(k.bytes + 64 - KEY, keys + 3 * KEY, KEY);
    if (ask(&empty, &table.table, 1, &k) != FOUND)
        fail("an outpoint at the end of the block", 64 - KEY, 0);
    free_block(&k);
    /* A block shorter than a key */
    k = random_block(0, 1, 12);
    k.size = 11;
    set_place(k.inputs, 0);
    if (ask(&empty, &table.table, 1, &k) != UNSURE)
        fail("a block shorter than a key", 11, 0);
    free_block(&k);
    /* No slot, or no word of filter */
    k = random_block(1, 0, 16);
    struct haskoin_indexer_match_table broken = table.table;
    broken.slot_count = 0;
    struct built window = build(NULL, 0);
    if (haskoin_indexer_match_block(&broken, NULL, 0, k.outputs, 1, NULL, 0, NULL, 0) != UNSURE)
        fail("a window with no slot", 0, 0);
    broken = table.table;
    broken.filter_words = 0;
    if (haskoin_indexer_match_block(&window.table, &broken, 1, k.outputs, 1, NULL, 0, NULL, 0) != UNSURE)
        fail("a table of ids with no word of filter", 0, 0);
    /* Every key passes a filter of all ones; then a rank past the keys,
     * and a path with no empty slot */
    uint64_t ones = ~(uint64_t)0;
    uint64_t full[8];
    for (int i = 0; i < 8; i++)
        full[i] = (uint64_t)word_at(k.outputs + KEY_AT + 4) << 32 | 1;
    struct haskoin_indexer_match_table wide = {
        .slots = full, .keys = table.table.keys, .filter = &ones,
        .slot_count = 8, .key_count = 0, .filter_words = 1};
    k.outputs[KIND_AT] = 1;
    if (haskoin_indexer_match_block(&wide, NULL, 0, k.outputs, 1, NULL, 0, NULL, 0) != UNSURE)
        fail("a slot whose rank is past the keys", 0, 0);
    for (int i = 0; i < 8; i++)
        full[i] = (uint64_t)(word_at(k.outputs + KEY_AT + 4) + 1) << 32 | 1;
    wide.key_count = 1;
    if (haskoin_indexer_match_block(&wide, NULL, 0, k.outputs, 1, NULL, 0, NULL, 0) != UNSURE)
        fail("a path with no empty slot", 0, 0);
    /* Arrays of no element may be NULL */
    if (haskoin_indexer_match_block(&table.table, NULL, 0, NULL, 0, NULL, 0, NULL, 0) != NONE)
        fail("a block of no record", 0, 0);
    free_block(&k);
    release(&window);
    release(&empty);
    release(&table);
}

int main(void)
{
    check_every_key_found();
    check_against_search();
    check_no_match();
    check_shared_second_word();
    check_last_slot();
    check_no_word();
    check_unsure();
    printf("match: %d failures\n", failures);
    return failures > 0;
}
