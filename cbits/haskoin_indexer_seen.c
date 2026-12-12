/*
 * The coder of the seen set: see haskoin_indexer_seen.h.
 */

#include <string.h>

#include "haskoin_indexer_scan.h"
#include "haskoin_indexer_seen.h"

#ifndef __SIZEOF_INT128__
#error "the coder of the seen set needs unsigned __int128 (GCC or Clang on a 64-bit processor)"
#endif

__extension__ typedef unsigned __int128 u128;

#define BLOCK HASKOIN_INDEXER_SEEN_BLOCK
#define HEADER HASKOIN_INDEXER_SEEN_HEADER
#define PAYLOAD_BITS HASKOIN_INDEXER_SEEN_PAYLOAD_BITS
#define MAX_COUNT HASKOIN_INDEXER_SEEN_MAX_COUNT

static int width_ok(unsigned width)
{
    return width >= HASKOIN_INDEXER_SEEN_MIN_WIDTH &&
           width <= HASKOIN_INDEXER_SEEN_MAX_WIDTH;
}

/*
 * A fingerprint of 8 bytes, the most significant first, and back: the
 * second path of the header. Written as shifts of each byte with a fixed
 * count, which GCC and Clang at -O2 can make one load or one store and a byte
 * swap where the processor needs it: right on every byte order by its
 * form, and with no cast of the bytes to a wider pointer, which could be
 * unaligned.
 */
static inline uint64_t load8(const uint8_t *b)
{
    return (uint64_t)b[0] << 56 | (uint64_t)b[1] << 48 | (uint64_t)b[2] << 40 |
           (uint64_t)b[3] << 32 | (uint64_t)b[4] << 24 | (uint64_t)b[5] << 16 |
           (uint64_t)b[6] << 8 | b[7];
}

static inline void store8(uint8_t *b, uint64_t value)
{
    b[0] = (uint8_t)(value >> 56);
    b[1] = (uint8_t)(value >> 48);
    b[2] = (uint8_t)(value >> 40);
    b[3] = (uint8_t)(value >> 32);
    b[4] = (uint8_t)(value >> 24);
    b[5] = (uint8_t)(value >> 16);
    b[6] = (uint8_t)(value >> 8);
    b[7] = (uint8_t)value;
}

/* A fingerprint from its bytes, the most significant first. */
static u128 load(const uint8_t *bytes, unsigned width)
{
    if (width == 8)
        return load8(bytes);
    u128 value = 0;
    for (unsigned i = 0; i < width; i++)
        value = value << 8 | bytes[i];
    return value;
}

/* The bytes of a fingerprint, which is at most the largest of the width. */
static void store(uint8_t *bytes, unsigned width, u128 value)
{
    if (width == 8) {
        store8(bytes, (uint64_t)value);
        return;
    }
    for (unsigned i = width; i-- > 0;) {
        bytes[i] = (uint8_t)value;
        value >>= 8;
    }
}

/* A number of 128 bits in two words, and back. */
static u128 joined(const uint64_t words[2])
{
    return (u128)words[0] << 64 | words[1];
}

static void split(uint64_t words[2], u128 value)
{
    words[0] = (uint64_t)(value >> 64);
    words[1] = (uint64_t)value;
}

/* The largest fingerprint of a width: 2^(8 * width) - 1. */
static u128 largest(unsigned width)
{
    return ((u128)1 << (8 * width)) - 1;
}

/*
 * The Rice parameter for gaps of a mean: the largest k below "bits" with
 * 2^k * 10000 <= 9624 * mean, or 0 when there is none (see the header).
 * The mean is at most 2^96, so 9624 * mean and 10000 * 2^95 stay below
 * 2^111.
 */
static unsigned parameter(u128 mean, unsigned bits)
{
    u128 scaled = mean * 9624;
    unsigned k = 0;
    while (k + 1 < bits && ((u128)10000 << (k + 1)) <= scaled)
        k++;
    return k;
}

/*
 * Writes the "count" low bits of "value", the most significant first, at
 * bit "at" of the codes of a block, where every bit is 0. count <= 64.
 */
static void put(uint8_t *codes, uint32_t at, uint64_t value, unsigned count)
{
    while (count > 0) {
        unsigned room = 8 - (at & 7);
        unsigned take = count < room ? count : room;
        unsigned piece = (unsigned)(value >> (count - take)) & ((1u << take) - 1);
        codes[at >> 3] |= (uint8_t)(piece << (room - take));
        at += take;
        count -= take;
    }
}

/* The same for up to 128 bits. */
static void put_wide(uint8_t *codes, uint32_t at, u128 value, unsigned count)
{
    if (count > 64) {
        put(codes, at, (uint64_t)(value >> 64), count - 64);
        at += count - 64;
        count = 64;
    }
    put(codes, at, (uint64_t)value, count);
}

/* The "count" bits at bit "at" of the codes of a block, which hold them.
 * count <= 64. */
static uint64_t get(const uint8_t *codes, uint32_t at, unsigned count)
{
    uint64_t value = 0;
    while (count > 0) {
        unsigned room = 8 - (at & 7);
        unsigned take = count < room ? count : room;
        unsigned piece = (unsigned)(codes[at >> 3] >> (room - take)) & ((1u << take) - 1);
        value = value << take | piece;
        at += take;
        count -= take;
    }
    return value;
}

/* The same for up to 128 bits. */
static u128 get_wide(const uint8_t *codes, uint32_t at, unsigned count)
{
    u128 high = 0;
    if (count > 64) {
        high = get(codes, at, count - 64);
        at += count - 64;
        count = 64;
    }
    return high << 64 | get(codes, at, count);
}

/*
 * Reads the bits of 0 from bit "at" up to a bit of 1, which it passes:
 * sets "zeros" to their count and "at" after the bit of 1, and returns 1;
 * returns 0 when no bit of 1 comes before the end of the codes.
 */
static int unary(const uint8_t *codes, uint32_t *at, uint32_t *zeros)
{
    uint32_t place = *at, count = 0;
    while (place < PAYLOAD_BITS) {
        unsigned used = place & 7;
        unsigned rest = (unsigned)(uint8_t)(codes[place >> 3] << used);
        if (rest == 0) {
            count += 8 - used;
            place += 8 - used;
            continue;
        }
        while (!(rest & 0x80)) {
            rest <<= 1;
            count++;
            place++;
        }
        *zeros = count;
        *at = place + 1;
        return 1;
    }
    return 0;
}

/* Whether every bit of the codes from bit "at" on is 0. */
static int zero_after(const uint8_t *codes, uint32_t at)
{
    uint32_t byte = at >> 3;
    if ((at & 7) != 0) {
        if (codes[byte] & (0xff >> (at & 7)))
            return 0;
        byte++;
    }
    for (; byte < PAYLOAD_BITS / 8; byte++)
        if (codes[byte] != 0)
            return 0;
    return 1;
}

int64_t haskoin_indexer_seen_decode(const uint8_t *block, const uint8_t *first,
                                    unsigned width, uint8_t *out,
                                    size_t capacity)
{
    if (!width_ok(width))
        return -HASKOIN_INDEXER_SEEN_BAD_WIDTH;
    uint32_t count = (uint32_t)block[0] << 8 | block[1];
    unsigned k = block[2];
    if (count == 0 || count > MAX_COUNT)
        return -HASKOIN_INDEXER_SEEN_BAD_COUNT;
    if (count > capacity)
        return -HASKOIN_INDEXER_SEEN_NO_ROOM;
    if (k >= 8 * width)
        return -HASKOIN_INDEXER_SEEN_BAD_PARAMETER;
    const uint8_t *codes = block + HEADER;
    u128 top = largest(width);
    u128 value = load(first, width);
    store(out, width, value);
    uint32_t at = 0;
    for (uint32_t i = 1; i < count; i++) {
        uint32_t q;
        if (!unary(codes, &at, &q) || k > PAYLOAD_BITS - at)
            return -HASKOIN_INDEXER_SEEN_PAST_END;
        /* q < 2^15 and k < 96: no bit of the gap is lost. At 64 bits too
         * the gap may pass 2^64, in a block to refuse: it stays in 128 */
        u128 gap = (u128)q << k | get_wide(codes, at, k);
        at += k;
        /* value + gap + 1 <= top */
        if (gap >= top - value)
            return -HASKOIN_INDEXER_SEEN_TOO_LARGE;
        value += gap + 1;
        store(out + (size_t)i * width, width, value);
    }
    if (!zero_after(codes, at))
        return -HASKOIN_INDEXER_SEEN_NOT_ZERO;
    return count;
}

size_t haskoin_indexer_seen_encoder_size(void)
{
    return sizeof(struct haskoin_indexer_seen_encoder);
}

int haskoin_indexer_seen_start(struct haskoin_indexer_seen_encoder *encoder,
                               unsigned width, unsigned part_bits,
                               uint64_t count)
{
    if (!width_ok(width) || part_bits > 8 * width)
        return HASKOIN_INDEXER_SEEN_BAD_WIDTH;
    memset(encoder, 0, sizeof *encoder);
    encoder->width = width;
    /* 2^64 at 64 bits with no part: the range and the mean stay in 128 */
    u128 range = (u128)1 << (8 * width - part_bits);
    split(encoder->mean, range / (count > 0 ? count : 1));
    return HASKOIN_INDEXER_SEEN_OK;
}

/* Writes the header of the open block, then the block and its first
 * fingerprint where they go. */
static void emit(struct haskoin_indexer_seen_encoder *encoder, uint8_t *block,
                 uint8_t *first)
{
    encoder->block[0] = (uint8_t)(encoder->count >> 8);
    encoder->block[1] = (uint8_t)encoder->count;
    encoder->block[2] = (uint8_t)encoder->parameter;
    memcpy(block, encoder->block, BLOCK);
    store(first, encoder->width, joined(encoder->first));
}

/* Opens a block whose first fingerprint is this one. */
static void open_block(struct haskoin_indexer_seen_encoder *encoder, u128 value)
{
    memset(encoder->block, 0, BLOCK);
    split(encoder->first, value);
    encoder->count = 1;
    encoder->used = 0;
    encoder->parameter = parameter(joined(encoder->mean), 8 * encoder->width);
}

int64_t haskoin_indexer_seen_encode(struct haskoin_indexer_seen_encoder *encoder,
                                    const uint8_t *fingerprints, size_t count,
                                    uint8_t *blocks, uint8_t *firsts,
                                    size_t capacity, size_t *taken)
{
    unsigned width = encoder->width;
    uint8_t *codes = encoder->block + HEADER;
    size_t made = 0;
    for (size_t i = 0; i < count; i++) {
        u128 value = load(fingerprints + i * width, width);
        u128 previous = joined(encoder->previous);
        if (encoder->started && value <= previous) {
            if (value == previous)
                continue;
            *taken = i;
            return -HASKOIN_INDEXER_SEEN_NOT_SORTED;
        }
        if (encoder->count > 0) {
            unsigned k = encoder->parameter;
            u128 gap = value - previous - 1;
            u128 zeros = gap >> k;
            if (zeros < PAYLOAD_BITS &&
                zeros + 1 + k <= PAYLOAD_BITS - encoder->used) {
                encoder->used += (uint32_t)zeros;
                put(codes, encoder->used, 1, 1);
                put_wide(codes, encoder->used + 1, gap, k);
                encoder->used += 1 + k;
                encoder->count++;
                split(encoder->previous, value);
                continue;
            }
            /* The code does not fit: the block is full */
            if (made == capacity) {
                *taken = i;
                return (int64_t)made;
            }
            emit(encoder, blocks + made * BLOCK, firsts + made * width);
            made++;
            split(encoder->mean, (value - joined(encoder->first)) / encoder->count);
        }
        open_block(encoder, value);
        encoder->started = 1;
        split(encoder->previous, value);
    }
    *taken = count;
    return (int64_t)made;
}

int haskoin_indexer_seen_finish(struct haskoin_indexer_seen_encoder *encoder,
                                uint8_t *block, uint8_t *first)
{
    if (encoder->count == 0)
        return 0;
    emit(encoder, block, first);
    encoder->count = 0;
    return 1;
}

/*
 * Puts the next fingerprint of a merge of 8 bytes after the "written" ones,
 * of which "last" is the last: once, as a repeat of the last is dropped.
 * Returns 0 for a fingerprint below the last. It is stored before the
 * test of a repeat, where the next one goes when it is one, so that the
 * count grows by a sum and not by a branch: the room of both arrays holds
 * it. The test "written > 0", and not a start value of "last", keeps a
 * first fingerprint of 0.
 */
static inline int put_merged(uint8_t *out, size_t *written, uint64_t *last,
                             uint64_t value)
{
    if (*written > 0 && value < *last)
        return 0;
    store8(out + *written * 8, value);
    *written += (*written == 0) | (value != *last);
    *last = value;
    return 1;
}

/* Puts fingerprints "at" to "count" of an array of 8 bytes, the rest of a
 * merge after the other array ended: 0 for one that goes down. */
static inline int put_rest(const uint8_t *from, size_t at, size_t count,
                           uint8_t *out, size_t *written, uint64_t *last)
{
    for (; at < count; at++)
        if (!put_merged(out, written, last, load8(from + at * 8)))
            return 0;
    return 1;
}

/*
 * The merge of two arrays of fingerprints of 8 bytes, with the results of
 * the loop of haskoin_indexer_seen_merge. A head is loaded only while both
 * arrays have one, never at the index of a count: an array may be a slice
 * of a larger buffer, where no tool sees a read past it. A pointer is
 * moved only to a fingerprint that exists, as an empty array may be a
 * null pointer. The choice of a head is a comparison and sums, which the
 * compiler makes without a branch.
 */
static int64_t merge8(const uint8_t *first, size_t first_count,
                      const uint8_t *second, size_t second_count, uint8_t *out)
{
    size_t i = 0, j = 0, written = 0;
    uint64_t last = 0;
    while (i < first_count && j < second_count) {
        uint64_t a = load8(first + i * 8), b = load8(second + j * 8);
        int from_first = a <= b;
        i += from_first;
        j += !from_first;
        if (!put_merged(out, &written, &last, from_first ? a : b))
            return -HASKOIN_INDEXER_SEEN_NOT_SORTED;
    }
    if (!put_rest(first, i, first_count, out, &written, &last) ||
        !put_rest(second, j, second_count, out, &written, &last))
        return -HASKOIN_INDEXER_SEEN_NOT_SORTED;
    return (int64_t)written;
}

int64_t haskoin_indexer_seen_merge(unsigned width, const uint8_t *first,
                                   size_t first_count, const uint8_t *second,
                                   size_t second_count, uint8_t *out)
{
    if (!width_ok(width))
        return -HASKOIN_INDEXER_SEEN_BAD_WIDTH;
    if (width == 8)
        return merge8(first, first_count, second, second_count, out);
    size_t i = 0, j = 0, written = 0;
    u128 last = 0;
    while (i < first_count || j < second_count) {
        u128 value;
        if (j >= second_count ||
            (i < first_count &&
             load(first + i * width, width) <= load(second + j * width, width)))
            value = load(first + i++ * width, width);
        else
            value = load(second + j++ * width, width);
        if (written > 0 && value <= last) {
            if (value == last)
                continue;
            return -HASKOIN_INDEXER_SEEN_NOT_SORTED;
        }
        store(out + written++ * width, width, value);
        last = value;
    }
    return (int64_t)written;
}

/* Copies the first "width" bytes of each of "count" address keys. */
static void copy_fingerprints(const uint8_t *keys, size_t count, unsigned width,
                              uint8_t *out)
{
    for (size_t i = 0; i < count; i++)
        memcpy(out + i * width, keys + i * HASKOIN_INDEXER_SCAN_ADDRESS_KEY, width);
}

int haskoin_indexer_seen_fingerprints(const uint8_t *keys, size_t count,
                                      unsigned width, uint8_t *out)
{
    if (!width_ok(width))
        return HASKOIN_INDEXER_SEEN_BAD_WIDTH;
    /* A width fixed when compiling makes each copy one move */
    if (width == 8)
        copy_fingerprints(keys, count, 8, out);
    else
        copy_fingerprints(keys, count, width, out);
    return HASKOIN_INDEXER_SEEN_OK;
}
