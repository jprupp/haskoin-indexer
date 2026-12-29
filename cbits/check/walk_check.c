/*
 * A check of the walk of a block read through REST, for run.sh, which
 * compiles it with the address and undefined-behaviour sanitizers. It
 * makes blocks at random with the records of their transactions, as the
 * scanner gives them, and the spent outputs that a node would give for
 * them: transactions with and without a witness, counts and sizes of 1, 3
 * and 5 bytes, scripts of several kinds that have an address, with a
 * token prefix or not, and random bytes. The builder writes down where it
 * puts each output and each outpoint, apart from the walk.
 *
 * A whole block must be walked, with the places, the amounts and the keys
 * of the builder. Its spent outputs must be refused when they are cut at
 * any byte, or when a byte follows them, and their records must pass
 * exactly when the room holds them all. Then the block and its spent
 * outputs are damaged: cut at a byte, a byte changed, a byte put in. The
 * walk of a damaged block keeps the records of the whole block, so their
 * ends pass the bytes that are left. Last, the block is walked with scan
 * records that do not belong to its bytes: places, sizes and counts drawn
 * at random, with arrays below, equal to and above the sums of the counts.
 * What such a walk gives is the matter of the Haskell tests, which
 * compare it with the walk in Haskell; here a walk must read and write
 * nothing outside its buffers, and every record of a walk that passes
 * must lie inside the bytes. So every buffer and every array is an
 * allocation of its exact size, and an empty one is NULL, which the
 * address sanitizer guards. The refusals that no block read with its scan
 * reaches are checked too: arrays with too little room, more transactions
 * than bytes, records closer than the size of an output, and bytes of 4
 * GiB or more.
 *
 * Prints what failed, then the count of failures and of the walks of
 * damaged bytes and of drawn records that ended with each refusal, to
 * show what the cases reach; exits with 1 when there is a failure.
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "haskoin_indexer_walk.h"

#define KEY HASKOIN_INDEXER_SCAN_ADDRESS_KEY
/* The kinds of a network with every kind of address. */
#define ALL_KINDS                                                                \
    (HASKOIN_INDEXER_SCAN_WITNESS | HASKOIN_INDEXER_SCAN_SCRIPT32 |              \
     HASKOIN_INDEXER_SCAN_TOKENS)
/* Bytes of the largest block that the check makes: 16 transactions of
 * 260 inputs of 305 bytes and 260 outputs of 311, and a field of 64 kB. */
#define MOST_BYTES (1 << 23)
/* The most outputs, and the most inputs, of a block that the check
 * makes: 16 transactions of 260. */
#define MOST_RECORDS 4160
/* Bytes up to this size are damaged at every byte, more at as many bytes
 * spread over them: the time is in proportion to the square of the
 * size. */
#define SMALL 2000

typedef struct haskoin_indexer_scan_tx tx_t;
typedef struct haskoin_indexer_walk_output output_t;
typedef struct haskoin_indexer_walk_input input_t;

static int failures = 0;

/* The walks of damaged bytes, and of records drawn at random, that ended
 * with each refusal, to show what the cases cover. */
static size_t ended[HASKOIN_INDEXER_WALK_STRIDE + 1];
static size_t foreign[HASKOIN_INDEXER_WALK_STRIDE + 1];

static void fail(const char *what, int block, size_t at)
{
    if (failures++ < 20)
        printf("FAIL %s: block %d, byte %zu\n", what, block, at);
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

static size_t below(size_t limit)
{
    return (size_t)(next_random() % limit);
}

/* An allocation of exactly "size" bytes, to be freed with free(): NULL
 * for none, which the walk takes with a size or a room of 0, so that a
 * read of an empty buffer faults. */
static void *exact(size_t size)
{
    if (size == 0)
        return NULL;
    void *memory = malloc(size);
    if (memory == NULL) {
        printf("no memory\n");
        exit(1);
    }
    return memory;
}

/* A copy of bytes in an allocation of their exact size. */
static uint8_t *copy_of(const uint8_t *bytes, size_t size)
{
    uint8_t *copy = exact(size);
    if (size > 0)
        memcpy(copy, bytes, size);
    return copy;
}

/* ---- The builder ---- */

/* Bytes that grow, with no bound check: MOST_BYTES is far above what a
 * block of the check takes. */
struct bytes {
    uint8_t *data;
    size_t size;
};

static void put(struct bytes *b, const uint8_t *data, size_t size)
{
    if (b->size + size > MOST_BYTES) {
        printf("a block too large for the check\n");
        exit(1);
    }
    memcpy(b->data + b->size, data, size);
    b->size += size;
}

static void put_number(struct bytes *b, uint64_t number, unsigned width)
{
    uint8_t bytes[8];
    for (unsigned i = 0; i < width; i++)
        bytes[i] = (uint8_t)(number >> (8 * i));
    put(b, bytes, width);
}

static void put_random(struct bytes *b, size_t size)
{
    for (size_t i = 0; i < size; i++)
        put_number(b, next_random(), 1);
}

/* A compact size in its shortest form. */
static void put_compact(struct bytes *b, uint64_t number)
{
    if (number < 0xfd) {
        put_number(b, number, 1);
    } else if (number <= 0xffff) {
        put_number(b, 0xfd, 1);
        put_number(b, number, 2);
    } else {
        put_number(b, 0xfe, 1);
        put_number(b, number, 4);
    }
}

/* A count of inputs or outputs: mostly 1 to 5, now and then one whose
 * compact size takes 3 bytes. */
static size_t record_count(void)
{
    return below(100) == 0 ? 253 + below(8) : 1 + below(5);
}

/* A script field of any kind: with an address, with a token prefix
 * before it, long, or random. */
static void put_field(struct bytes *b)
{
    uint8_t field[300];
    size_t size;
    switch (below(10)) {
    case 0: /* a key hash */
    case 1:
        memcpy(field, "\x76\xa9\x14", 3);
        for (int i = 0; i < 20; i++)
            field[3 + i] = (uint8_t)next_random();
        memcpy(field + 23, "\x88\xac", 2);
        size = 25;
        break;
    case 2: /* a witness program of version 0 or 1 */
        field[0] = below(2) ? 0x00 : 0x51;
        field[1] = below(2) ? 20 : 32;
        for (int i = 0; i < field[1]; i++)
            field[2 + i] = (uint8_t)next_random();
        size = 2 + field[1];
        break;
    case 3: /* a script hash of 256 bits */
        memcpy(field, "\xaa\x20", 2);
        for (int i = 0; i < 32; i++)
            field[2 + i] = (uint8_t)next_random();
        field[34] = 0x87;
        size = 35;
        break;
    case 4: /* a fungible token, then a key hash */
        field[0] = 0xef;
        for (int i = 0; i < 32; i++)
            field[1 + i] = (uint8_t)next_random();
        field[33] = 0x10;
        field[34] = 1 + (uint8_t)below(252);
        memcpy(field + 35, "\x76\xa9\x14", 3);
        for (int i = 0; i < 20; i++)
            field[38 + i] = (uint8_t)next_random();
        memcpy(field + 58, "\x88\xac", 2);
        size = 60;
        break;
    case 5: /* a field whose size takes 3 bytes */
        size = 253 + below(47);
        for (size_t i = 0; i < size; i++)
            field[i] = (uint8_t)next_random();
        break;
    case 6: /* now and then, one whose size takes 5 bytes */
        if (below(30) == 0) {
            size_t large = 65536 + below(100);
            put_compact(b, large);
            put_random(b, large);
            return;
        }
        size = 0;
        break;
    default: /* random bytes */
        size = below(45);
        for (size_t i = 0; i < size; i++)
            field[i] = (uint8_t)next_random();
    }
    put_compact(b, size);
    put(b, field, size);
}

/* A block made at random, its records, and where the builder put each
 * output and each outpoint. */
struct made {
    struct bytes block;
    struct bytes spent;
    tx_t txs[16];
    size_t tx_count;
    /* the place of each output and its script, in the order of the
     * block, then of each spent output */
    size_t output_at[MOST_RECORDS], script_at[MOST_RECORDS], output_count;
    size_t spent_at[MOST_RECORDS], spent_script_at[MOST_RECORDS], spent_count;
    /* the place of the outpoint of each input after the coinbase */
    size_t outpoint_at[MOST_RECORDS];
};

/* The output at a place of the builder: its amount, then a field. */
static void put_output(struct bytes *b, size_t *output_at, size_t *script_at)
{
    *output_at = b->size;
    put_number(b, next_random(), 8);
    size_t before = b->size;
    put_field(b);
    /* the field starts after its compact size */
    uint8_t first = b->data[before];
    *script_at = before + (first == 0xfd ? 3 : first == 0xfe ? 5 : 1);
}

static void make_tx(struct made *m, size_t at)
{
    struct bytes *b = &m->block;
    tx_t *tx = &m->txs[at];
    memset(tx, 0, sizeof *tx);
    int witness = below(3) == 0;
    size_t start = b->size;
    put_number(b, 2, 4);
    if (witness)
        put(b, (const uint8_t *)"\x00\x01", 2);
    tx->input_count = (uint32_t)record_count();
    put_compact(b, tx->input_count);
    for (size_t i = 0; i < tx->input_count; i++) {
        if (at > 0)
            m->outpoint_at[m->spent_count + i] = b->size;
        put_random(b, 36);
        size_t size = below(4) == 0 ? 253 + below(10) : below(110);
        put_compact(b, size);
        put_random(b, size + 4);
    }
    tx->output_count = (uint32_t)record_count();
    put_compact(b, tx->output_count);
    for (size_t i = 0; i < tx->output_count; i++) {
        put_output(b, &m->output_at[m->output_count], &m->script_at[m->output_count]);
        m->output_count++;
    }
    size_t witness_size = 0;
    if (witness) {
        size_t before = b->size;
        for (size_t i = 0; i < tx->input_count; i++) {
            size_t items = below(3);
            put_compact(b, items);
            for (size_t k = 0; k < items; k++) {
                size_t size = below(80);
                put_compact(b, size);
                put_random(b, size);
            }
        }
        witness_size = b->size - before + 2;
    }
    put_number(b, 0, 4);
    tx->offset = (uint32_t)start;
    tx->size = (uint32_t)(b->size - start);
    tx->base_size = (uint32_t)(tx->size - witness_size);
    /* The outputs that it spends */
    struct bytes *s = &m->spent;
    size_t spends = at > 0 ? tx->input_count : 0;
    put_compact(s, spends);
    for (size_t i = 0; i < spends; i++) {
        put_output(s, &m->spent_at[m->spent_count], &m->spent_script_at[m->spent_count]);
        m->spent_count++;
    }
}

static void make_block(struct made *m)
{
    m->tx_count = 1 + below(below(10) == 0 ? 16 : 4);
    m->block.size = 0;
    m->spent.size = 0;
    m->output_count = m->spent_count = 0;
    put_random(&m->block, 80);
    put_compact(&m->block, m->tx_count);
    put_compact(&m->spent, m->tx_count);
    for (size_t at = 0; at < m->tx_count; at++)
        make_tx(m, at);
}

/* ---- The checks ---- */

/* The record that the walk must write for the output of the builder at
 * a place, whose field starts at another. */
static output_t expected_output(const uint8_t *bytes, size_t output_at, size_t script_at)
{
    output_t output;
    memset(&output, 0, sizeof output);
    for (unsigned i = 0; i < 8; i++)
        output.value |= (uint64_t)bytes[output_at + i] << (8 * i);
    size_t size = 0;
    uint8_t first = bytes[output_at + 8];
    if (first < 0xfd)
        size = first;
    else
        for (unsigned i = 0; i < (first == 0xfd ? 2u : 4u); i++)
            size |= (size_t)bytes[output_at + 9 + i] << (8 * i);
    output.script_at = (uint32_t)script_at;
    output.script_size = (uint32_t)size;
    output.found = (uint8_t)haskoin_indexer_scan_address_key(NULL, bytes + script_at, size,
                                                             ALL_KINDS, output.key);
    return output;
}

/* The walk of a whole block, against the places of the builder. */
static void check_whole(const struct made *m, int block)
{
    uint8_t *bytes = copy_of(m->block.data, m->block.size);
    uint8_t *spent = copy_of(m->spent.data, m->spent.size);
    tx_t *txs = exact(sizeof *txs * m->tx_count);
    memcpy(txs, m->txs, sizeof *txs * m->tx_count);
    uint32_t *counts = exact(4 * m->tx_count);
    size_t tx_count, output_count, refused;
    if (haskoin_indexer_walk_spent_form(spent, m->spent.size, counts, m->tx_count, &tx_count,
                                        &output_count) != HASKOIN_INDEXER_WALK_OK ||
        tx_count != m->tx_count || output_count != m->spent_count)
        fail("the form of whole spent outputs", block, 0);
    for (size_t at = 0; at < m->tx_count; at++)
        if (counts[at] != (at == 0 ? 0 : m->txs[at].input_count))
            fail("the count of spent outputs of a transaction", block, at);
    output_t *outputs = exact(sizeof *outputs * m->output_count);
    input_t *inputs = exact(sizeof *inputs * m->spent_count);
    if (haskoin_indexer_walk_block(bytes, m->block.size, txs, m->tx_count, ALL_KINDS, outputs,
                                   m->output_count, inputs, m->spent_count,
                                   &refused) != HASKOIN_INDEXER_WALK_OK ||
        haskoin_indexer_walk_spent_outputs(spent, m->spent.size, ALL_KINDS, (uint8_t *)inputs,
                                           sizeof *inputs,
                                           m->spent_count) != HASKOIN_INDEXER_WALK_OK)
        fail("the walk of a whole block", block, refused);
    for (size_t i = 0; i < m->output_count; i++) {
        output_t want = expected_output(bytes, m->output_at[i], m->script_at[i]);
        if (memcmp(&want, &outputs[i], sizeof want) != 0)
            fail("the record of an output", block, m->output_at[i]);
    }
    for (size_t i = 0; i < m->spent_count; i++) {
        output_t want = expected_output(spent, m->spent_at[i], m->spent_script_at[i]);
        if (memcmp(&want, &inputs[i].spent, sizeof want) != 0 ||
            inputs[i].outpoint_at != m->outpoint_at[i] || inputs[i].zero != 0)
            fail("the record of an input", block, m->outpoint_at[i]);
    }
    /* With arrays of one record too few: refused, and nothing written
     * past them */
    output_t *fewer_outputs = exact(sizeof *outputs * (m->output_count - 1));
    if (haskoin_indexer_walk_block(bytes, m->block.size, txs, m->tx_count, ALL_KINDS,
                                   fewer_outputs, m->output_count - 1, inputs, m->spent_count,
                                   &refused) != HASKOIN_INDEXER_WALK_NO_ROOM)
        fail("an array of outputs too small", block, 0);
    free(fewer_outputs);
    if (m->spent_count > 0) {
        input_t *fewer_inputs = exact(sizeof *inputs * (m->spent_count - 1));
        if (haskoin_indexer_walk_block(bytes, m->block.size, txs, m->tx_count, ALL_KINDS,
                                       outputs, m->output_count, fewer_inputs,
                                       m->spent_count - 1,
                                       &refused) != HASKOIN_INDEXER_WALK_INPUT_ROOM)
            fail("an array of inputs too small", block, 0);
        if (haskoin_indexer_walk_spent_outputs(spent, m->spent.size, ALL_KINDS,
                                               (uint8_t *)fewer_inputs, sizeof *inputs,
                                               m->spent_count - 1) != HASKOIN_INDEXER_WALK_NO_ROOM)
            fail("an array of spent outputs too small", block, 0);
        free(fewer_inputs);
    }
    free(bytes);
    free(spent);
    free(txs);
    free(counts);
    free(outputs);
    free(inputs);
}

/* Spent outputs that lack a byte miss a part of a count or of an output,
 * and a byte after them is one too many: both are refused. */
static void check_spent_ends(const struct made *m, int block)
{
    size_t tx_count, output_count;
    uint32_t *counts = exact(4 * m->tx_count);
    size_t step = m->spent.size <= SMALL ? 1 : m->spent.size / SMALL;
    for (size_t cut = 0; cut < m->spent.size; cut += step) {
        uint8_t *spent = copy_of(m->spent.data, cut);
        if (haskoin_indexer_walk_spent_form(spent, cut, counts, m->tx_count, &tx_count,
                                            &output_count) == HASKOIN_INDEXER_WALK_OK)
            fail("spent outputs cut short", block, cut);
        free(spent);
    }
    uint8_t *longer = exact(m->spent.size + 1);
    memcpy(longer, m->spent.data, m->spent.size);
    longer[m->spent.size] = 0;
    if (haskoin_indexer_walk_spent_form(longer, m->spent.size + 1, counts, m->tx_count,
                                        &tx_count,
                                        &output_count) != HASKOIN_INDEXER_WALK_SPENT_AFTER)
        fail("spent outputs with a byte after them", block, m->spent.size);
    free(longer);
    free(counts);
}

/* Whether the records of a walk that passed lie inside the bytes. */
static int inside(const output_t *output, size_t size)
{
    return output->script_at <= size && output->script_size <= size - output->script_at &&
           output->zero[0] == 0 && output->zero[1] == 0 && output->zero[2] == 0;
}

/* The walk of damaged bytes of a block, with the records of the whole
 * block. */
static void walk_damaged_block(const struct made *m, const uint8_t *damaged, size_t size,
                               int block, size_t at)
{
    uint8_t *bytes = copy_of(damaged, size);
    tx_t *txs = exact(sizeof *txs * m->tx_count);
    memcpy(txs, m->txs, sizeof *txs * m->tx_count);
    output_t *outputs = exact(sizeof *outputs * m->output_count);
    input_t *inputs = exact(sizeof *inputs * m->spent_count);
    size_t refused;
    uint32_t status = haskoin_indexer_walk_block(bytes, size, txs, m->tx_count, ALL_KINDS,
                                                 outputs, m->output_count, inputs,
                                                 m->spent_count, &refused);
    ended[status]++;
    if (status == HASKOIN_INDEXER_WALK_OK) {
        for (size_t i = 0; i < m->output_count; i++)
            if (!inside(&outputs[i], size))
                fail("an output of a damaged block outside it", block, at);
        for (size_t i = 0; i < m->spent_count; i++)
            if (inputs[i].outpoint_at > size || size - inputs[i].outpoint_at < 36)
                fail("an outpoint of a damaged block outside it", block, at);
    } else if (refused >= m->tx_count) {
        fail("a refused transaction that the block does not have", block, at);
    }
    free(bytes);
    free(txs);
    free(outputs);
    free(inputs);
}

/* The walks of damaged spent outputs: the form, then the records with the
 * room that the form gave. */
static void walk_damaged_spent(const struct made *m, const uint8_t *damaged, size_t size,
                               int block, size_t at)
{
    uint8_t *spent = copy_of(damaged, size);
    uint32_t *counts = exact(4 * m->tx_count);
    size_t tx_count, output_count;
    uint32_t status = haskoin_indexer_walk_spent_form(spent, size, counts, m->tx_count,
                                                      &tx_count, &output_count);
    ended[status]++;
    if (status == HASKOIN_INDEXER_WALK_OK) {
        output_t *outputs = exact(sizeof *outputs * output_count);
        if (haskoin_indexer_walk_spent_outputs(spent, size, ALL_KINDS, (uint8_t *)outputs,
                                               sizeof *outputs,
                                               output_count) != HASKOIN_INDEXER_WALK_OK)
            fail("spent outputs whose form passed", block, at);
        for (size_t i = 0; i < output_count; i++)
            if (!inside(&outputs[i], size))
                fail("a damaged spent output outside the bytes", block, at);
        free(outputs);
    } else if (tx_count != 0 || output_count != 0) {
        fail("counts given with a refusal", block, at);
    }
    free(spent);
    free(counts);
}

/* A room drawn below, equal to or above a count, and kept small enough to
 * allocate: a room drawn above that is drawn again below it. */
static size_t room_for(uint64_t count)
{
    uint64_t room;
    switch (below(3)) {
    case 0:
        room = count > 0 ? next_random() % count : 0;
        break;
    case 1:
        room = count;
        break;
    default:
        room = count + below(4);
    }
    return room <= 2 * MOST_RECORDS ? (size_t)room : below(MOST_RECORDS);
}

/* A field of a scan record: mostly the true one, else one off, below a
 * scale, near the largest, or anything. */
static uint32_t drawn(uint32_t true_value, uint32_t scale)
{
    switch (below(10)) {
    case 0:
        return (uint32_t)next_random();
    case 1:
        return UINT32_MAX - (uint32_t)below(4);
    case 2:
        return (uint32_t)below((size_t)scale + 1);
    case 3:
        return true_value + 1;
    case 4:
        return true_value - 1;
    default:
        return true_value;
    }
}

/* The walk of the bytes of a block, whole, cut or with a byte changed,
 * with records of its scan drawn at random: places anywhere, also inside
 * another transaction or past the end, a size without witness that the
 * bytes do not match, any counts; and arrays with rooms below, equal to
 * and above the sums of the counts, each of its exact size. It must stay
 * inside its buffers, and the records of a walk that passed must lie
 * inside the bytes. */
static void check_foreign_records(const struct made *m, int block)
{
    tx_t txs[20];
    /* A third of the draws keep the records of the block, all but one
     * field at most, so that some walks pass and reach the rooms; the
     * others draw each record from one of the block's */
    int kept = below(3) == 0;
    size_t tx_count = kept ? m->tx_count : 1 + below(sizeof txs / sizeof txs[0]);
    size_t changed = kept ? below(2 * tx_count) : tx_count;
    uint64_t outputs_sum = 0, inputs_sum = 0;
    uint32_t scale = (uint32_t)m->block.size + 100;
    for (size_t at = 0; at < tx_count; at++) {
        const tx_t *model = &m->txs[kept ? at : below(m->tx_count)];
        tx_t *tx = &txs[at];
        *tx = *model;
        if (!kept || at == changed) {
            tx->offset = drawn(model->offset, scale);
            tx->size = drawn(model->size, scale);
            tx->base_size = below(4) == 0 ? tx->size : drawn(model->base_size, scale);
            tx->input_count = drawn(model->input_count, 300);
            tx->output_count = drawn(model->output_count, 300);
        }
        outputs_sum += tx->output_count;
        if (at > 0)
            inputs_sum += tx->input_count;
    }
    size_t size = below(3) == 0 ? below(m->block.size + 1) : m->block.size;
    uint8_t *bytes = copy_of(m->block.data, size);
    if (size > 0 && below(3) == 0)
        bytes[below(size)] ^= (uint8_t)(1 + below(255));
    tx_t *records = exact(sizeof *records * tx_count);
    memcpy(records, txs, sizeof *records * tx_count);
    size_t output_room = room_for(outputs_sum), input_room = room_for(inputs_sum), refused;
    output_t *outputs = exact(sizeof *outputs * output_room);
    input_t *inputs = exact(sizeof *inputs * input_room);
    uint32_t status = haskoin_indexer_walk_block(bytes, size, records, tx_count, ALL_KINDS,
                                                 outputs, output_room, inputs, input_room,
                                                 &refused);
    if (status > HASKOIN_INDEXER_WALK_NO_ROOM) {
        fail("a status that the bytes of a block cannot have", block, status);
    } else if (status == HASKOIN_INDEXER_WALK_OK) {
        foreign[status]++;
        if (outputs_sum > output_room || inputs_sum > input_room)
            fail("a walk that passed with more records than room", block, 0);
        for (size_t i = 0; i < outputs_sum && i < output_room; i++)
            if (!inside(&outputs[i], size))
                fail("an output of drawn records outside the bytes", block, i);
        for (size_t i = 0; i < inputs_sum && i < input_room; i++)
            if (inputs[i].outpoint_at > size || size - inputs[i].outpoint_at < 36)
                fail("an outpoint of drawn records outside the bytes", block, i);
    } else {
        foreign[status]++;
        if (refused >= tx_count)
            fail("a refused transaction that the records do not have", block, refused);
    }
    free(bytes);
    free(records);
    free(outputs);
    free(inputs);
}

/* The walks of whole spent outputs with rooms below, equal to and above
 * their counts, each array of its exact size: the form passes whatever
 * its room, and gives the counts that fit; the records pass when they
 * all fit, and are refused when they do not. */
static void check_spent_rooms(const struct made *m, int block)
{
    uint8_t *spent = copy_of(m->spent.data, m->spent.size);
    size_t count_room = room_for(m->tx_count), record_room = room_for(m->spent_count);
    uint32_t *counts = exact(4 * count_room);
    output_t *outputs = exact(sizeof *outputs * record_room);
    size_t tx_count, output_count;
    if (haskoin_indexer_walk_spent_form(spent, m->spent.size, counts, count_room, &tx_count,
                                        &output_count) != HASKOIN_INDEXER_WALK_OK ||
        tx_count != m->tx_count || output_count != m->spent_count)
        fail("the form of spent outputs with a room of counts", block, count_room);
    for (size_t at = 0; at < count_room && at < m->tx_count; at++)
        if (counts[at] != (at == 0 ? 0 : m->txs[at].input_count))
            fail("a count of spent outputs with a room of counts", block, at);
    uint32_t status = haskoin_indexer_walk_spent_outputs(spent, m->spent.size, ALL_KINDS,
                                                         (uint8_t *)outputs, sizeof *outputs,
                                                         record_room);
    if (status != (record_room >= m->spent_count ? HASKOIN_INDEXER_WALK_OK
                                                 : HASKOIN_INDEXER_WALK_NO_ROOM))
        fail("spent outputs with a room of records", block, record_room);
    free(spent);
    free(counts);
    free(outputs);
}

/* Damages "bytes" at "at" in each way, and walks each damaged copy. */
static void damage_at(const struct made *m, const uint8_t *bytes, size_t size, size_t at,
                      int is_block, int block)
{
    static uint8_t damaged[MOST_BYTES + 8];
    static const uint8_t changes[] = {0x01, 0x80};
    static const uint8_t values[] = {0x00, 0xfc, 0xfd, 0xfe, 0xff};
    void (*walk)(const struct made *, const uint8_t *, size_t, int, size_t) =
        is_block ? walk_damaged_block : walk_damaged_spent;
    /* cut at the byte */
    walk(m, bytes, at, block, at);
    memcpy(damaged, bytes, size);
    for (size_t i = 0; i < sizeof changes; i++) {
        damaged[at] = bytes[at] ^ changes[i];
        walk(m, damaged, size, block, at);
    }
    for (size_t i = 0; i < sizeof values; i++) {
        damaged[at] = values[i];
        walk(m, damaged, size, block, at);
    }
    /* a byte of 0 put before it, which also lengthens a compact size */
    memcpy(damaged, bytes, at);
    damaged[at] = 0;
    memcpy(damaged + at + 1, bytes + at, size - at);
    walk(m, damaged, size + 1, block, at);
}

static void check_damaged(const struct made *m, int block)
{
    const struct bytes *parts[] = {&m->block, &m->spent};
    for (int part = 0; part < 2; part++) {
        size_t size = parts[part]->size;
        size_t step = size <= SMALL ? 1 : size / SMALL;
        for (size_t at = 0; at < size; at += step)
            damage_at(m, parts[part]->data, size, at, part == 0, block);
    }
}

/* The refusals that no block read with its scan reaches, and the bytes of
 * no buffer. */
static void check_edges(const struct made *m)
{
    size_t tx_count, output_count, refused;
    output_t output;
    input_t input;
    /* 4 GiB or more: refused before a read, so a small buffer serves */
    size_t too_large = (size_t)UINT32_MAX + 1;
    if (haskoin_indexer_walk_spent_form(m->spent.data, too_large, NULL, 0, &tx_count,
                                        &output_count) != HASKOIN_INDEXER_WALK_TOO_LARGE ||
        haskoin_indexer_walk_spent_outputs(m->spent.data, too_large, ALL_KINDS,
                                           (uint8_t *)&output, sizeof output,
                                           1) != HASKOIN_INDEXER_WALK_TOO_LARGE ||
        haskoin_indexer_walk_block(m->block.data, too_large, m->txs, m->tx_count, ALL_KINDS,
                                   &output, 1, &input, 1,
                                   &refused) != HASKOIN_INDEXER_WALK_TOO_LARGE)
        fail("bytes of 4 GiB", 0, 0);
    /* Records closer than the size of an output: refused before a write.
     * Two transactions, the coinbase with no spent output and one with 2
     * outputs of an amount of 0 and an empty script, 9 bytes each */
    static const uint8_t two[21] = {2, 0, 2};
    uint8_t *two_spent = copy_of(two, sizeof two);
    for (size_t stride = 0; stride < sizeof output; stride += 31) {
        uint8_t *records = exact(2 * stride);
        if (records != NULL)
            memset(records, 0xaa, 2 * stride);
        if (haskoin_indexer_walk_spent_outputs(two_spent, sizeof two, ALL_KINDS,
                                               records != NULL ? records : (uint8_t *)&output,
                                               stride, 2) != HASKOIN_INDEXER_WALK_STRIDE)
            fail("records closer than an output", 0, stride);
        for (size_t i = 0; i < 2 * stride; i++)
            if (records[i] != 0xaa)
                fail("a write into records closer than an output", 0, stride);
        free(records);
    }
    /* No room, and no array: refused, as any room too small */
    if (haskoin_indexer_walk_spent_outputs(two_spent, sizeof two, ALL_KINDS, NULL,
                                           sizeof output, 0) != HASKOIN_INDEXER_WALK_NO_ROOM)
        fail("spent outputs with no room and no array", 0, 0);
    free(two_spent);
    /* 256 transactions in 3 bytes */
    uint8_t *many = copy_of((const uint8_t *)"\xfd\x00\x01", 3);
    if (haskoin_indexer_walk_spent_form(many, 3, NULL, 0, &tx_count, &output_count) !=
        HASKOIN_INDEXER_WALK_TX_COUNT_TOO_LARGE)
        fail("more transactions than bytes", 0, 0);
    free(many);
    /* No bytes at all */
    if (haskoin_indexer_walk_spent_form(NULL, 0, NULL, 0, &tx_count, &output_count) !=
            HASKOIN_INDEXER_WALK_TX_COUNT_CUT ||
        haskoin_indexer_walk_block(NULL, 0, m->txs, m->tx_count, ALL_KINDS, &output, 1, &input,
                                   1, &refused) != HASKOIN_INDEXER_WALK_INPUT_COUNT_CUT)
        fail("no bytes", 0, 0);
    /* A record of a transaction past the bytes, and one whose end passes
     * the largest place */
    tx_t far = m->txs[0];
    far.offset = UINT32_MAX - 2;
    far.size = UINT32_MAX;
    if (haskoin_indexer_walk_block(m->block.data, m->block.size, &far, 1, ALL_KINDS, &output, 1,
                                   &input, 1,
                                   &refused) != HASKOIN_INDEXER_WALK_INPUT_COUNT_CUT)
        fail("a transaction past the bytes", 0, 0);
}

int main(void)
{
    static struct made made;
    static uint8_t block_data[MOST_BYTES], spent_data[MOST_BYTES];
    made.block.data = block_data;
    made.spent.data = spent_data;
    const int blocks = 60;
    for (int block = 0; block < blocks; block++) {
        make_block(&made);
        check_whole(&made, block);
        check_spent_ends(&made, block);
        check_spent_rooms(&made, block);
        for (int draw = 0; draw < 300; draw++)
            check_foreign_records(&made, block);
        check_damaged(&made, block);
        if (block == 0)
            check_edges(&made);
    }
    printf("walk: %d blocks, %d failures. By refusal, from 0: walks of damaged bytes",
           blocks, failures);
    for (size_t i = 0; i < sizeof ended / sizeof ended[0]; i++)
        printf(" %zu", ended[i]);
    printf("; of records drawn at random");
    for (size_t i = 0; i < sizeof foreign / sizeof foreign[0]; i++)
        printf(" %zu", foreign[i]);
    printf("\n");
    return failures > 0;
}
