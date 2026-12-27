/*
 * A check of the address sort kernel, for run.sh, which compiles it with
 * the address and undefined-behaviour sanitizers. It sorts arrays of 0 to
 * 60,000 funding records and history records and compares each result
 * with qsort of the C library, which compares the keys with memcmp, and
 * leaves records with one key in the order that they had.
 *
 * The arrays are of every shape that changes the path of the kernel:
 *
 *   - keys that are spread in the range of a bucket, with several
 *     records for an address; one address with all the records; three
 *     addresses; keys that differ in their last byte only, or in their
 *     last 4 bytes only; keys in clusters inside clusters; keys anywhere;
 *     records that are all the same;
 *   - transactions in the order of the chain, in the reverse order, in
 *     runs, in no order, all the same with positions in no order, and
 *     three positions of one transaction only, so that many funding
 *     records have one key and amounts that differ;
 *   - a hint that is the range of the keys, the whole range of 32 bits,
 *     a range below all the keys, one above them, one that some keys are
 *     outside of on both sides, one value, and a first above the last;
 *   - a spare of the least size for the count, whose working memory
 *     holds 843 funding records or 1,024 history records as one group,
 *     so that larger arrays are cut into groups, several times for some
 *     shapes, and a spare of 1 MiB more;
 *   - counts of 0, 1, 2 and 3 records, the counts around the few that
 *     are sorted by insertion and around what the least spare holds, odd
 *     counts, and counts of many groups.
 *
 * A cut deals the first half of its records to the spare and the second
 * half to the start of the array, and each group is then sorted from
 * these two parts straight to its place in the array. So the check also
 * places the records of the groups in the halves:
 *
 *   - as they were made: most groups have records in both halves;
 *   - the lower keys first: the groups of the lower keys are in the
 *     first half only and the others in the second half only, each far
 *     before its place;
 *   - the higher keys first: the groups of the lower keys are in the
 *     second half only, and the place of each starts where its records
 *     are, or a few records after: the nearest that a place comes to
 *     records that are still to be read.
 *
 * Each with and without one address that has two records in five, at
 * the lowest key, in the middle or at the highest: a group that is too
 * large for the working memory of the least spare, which is put
 * together and cut again, with room before it in the array that is none,
 * less than its records, or more. With 1 MiB more the working memory
 * holds that group, which is then sorted from its two parts.
 *
 * The records and the spare are each an allocation of its exact size, so
 * that an access outside one is caught. A result must be the array of
 * the reference, byte for byte: in the order of the keys, with the
 * records that were given, those with one key in the order that they
 * had. A record that is written over before it is read is a record that
 * the result lacks.
 *
 * It also gives the kernel the spares that it must refuse.
 *
 * Prints what failed and exits with 1, or exits with 0.
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "haskoin_indexer_address_sort.h"

#define LEAST HASKOIN_INDEXER_ADDRESS_SORT_LEAST
#define SMALL HASKOIN_INDEXER_ADDRESS_SORT_SMALL

/* The two kinds of records. */
struct kind {
    const char *name;
    size_t size, key;
    int (*sort)(uint8_t *, size_t, uint32_t, uint32_t, void *, size_t);
};

static const struct kind kinds[2] = {
    {"funding", HASKOIN_INDEXER_ADDRESS_SORT_FUNDING,
     HASKOIN_INDEXER_ADDRESS_SORT_FUNDING_KEY,
     haskoin_indexer_address_sort_fundings},
    {"history", HASKOIN_INDEXER_ADDRESS_SORT_HISTORY,
     HASKOIN_INDEXER_ADDRESS_SORT_HISTORY,
     haskoin_indexer_address_sort_histories},
};

enum { SPREAD, ONE_ADDRESS, THREE_ADDRESSES, LAST_BYTE, LAST_NUMBER, CLUSTERS,
       ANYWHERE, ALL_THE_SAME, SHAPES };
enum { CHAIN, REVERSE, RUNS, NO_ORDER, ONE_TRANSACTION, THREE_OUTPUTS, ORDERS };
enum { RIGHT, WHOLE, BELOW, ABOVE, INSIDE, ONE_VALUE, FIRST_ABOVE_LAST, HINTS };
enum { AS_MADE, LOWER_FIRST, HIGHER_FIRST, PLACEMENTS };
enum { NO_LARGE, LARGE_LOWEST, LARGE_MIDDLE, LARGE_HIGHEST, LARGES };

static const char *const shape_names[SHAPES] = {
    "spread", "one address", "three addresses", "last byte", "last number",
    "clusters", "anywhere", "all the same"};
static const char *const order_names[ORDERS] = {
    "chain", "reverse", "runs", "no order", "one transaction",
    "three outputs"};
static const char *const hint_names[HINTS] = {
    "right", "whole", "below", "above", "inside", "one value",
    "first above last"};
static const char *const placement_names[PLACEMENTS] = {
    "as made", "lower keys first", "higher keys first"};
static const char *const large_names[LARGES] = {
    "no large address", "a large address at the lowest key",
    "a large address in the middle", "a large address at the highest key"};

/* The range of the first 4 bytes of the keys of bucket 77 of 200. */
#define BUCKET_FIRST 0x628f5c29u
#define BUCKET_LAST 0x63d70a3du

static int failures = 0, cases = 0;

/* splitmix64: a fixed sequence of numbers that look random */
static uint64_t seed = 0x243f6a8885a308d3u;

static uint64_t next_random(void)
{
    uint64_t z = (seed += 0x9e3779b97f4a7c15u);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
    return z ^ (z >> 31);
}

/* An allocation of exactly "size" bytes, to be freed with free(). */
static void *exact(size_t size)
{
    void *memory = malloc(size + (size == 0));
    if (memory == NULL) {
        printf("no memory\n");
        exit(1);
    }
    return memory;
}

static void put_number(uint8_t *bytes, uint32_t number)
{
    for (int i = 0; i < 4; i++)
        bytes[i] = (uint8_t)(number >> (24 - 8 * i));
}

/* A number near "base": the same, or above it by less than a power of
 * two that changes from one call to the next. */
static uint32_t clustered(uint32_t base)
{
    static const unsigned widths[6] = {0, 4, 11, 12, 22, 32};
    unsigned width = widths[next_random() % 6];
    if (next_random() % 2 == 0 || width == 0)
        return base;
    return base + (uint32_t)(next_random() & (((uint64_t)1 << width) - 1));
}

/* Writes the address key of a new address of a shape. */
static void new_key(uint8_t *key, int shape)
{
    static const uint8_t common[12] = {0x62, 0x90, 0x01, 0x02, 0x03, 0x04,
                                       0x05, 0x06, 0x07, 0x08, 0x09, 0x0a};
    memcpy(key, common, 12);
    switch (shape) {
    case SPREAD:
    case THREE_ADDRESSES:
        put_number(key, BUCKET_FIRST + (uint32_t)(next_random() %
                                                  (BUCKET_LAST - BUCKET_FIRST + 1)));
        put_number(key + 4, (uint32_t)next_random());
        put_number(key + 8, (uint32_t)next_random());
        break;
    case LAST_BYTE:
        key[11] = (uint8_t)next_random();
        break;
    case LAST_NUMBER:
        put_number(key + 8, (uint32_t)next_random());
        break;
    case CLUSTERS:
        put_number(key, clustered(0x62900000u));
        put_number(key + 4, clustered(0x80000000u));
        put_number(key + 8, clustered(0xfffff000u));
        break;
    case ANYWHERE:
        for (int i = 0; i < 12; i++)
            key[i] = (uint8_t)next_random();
        break;
    default:
        break;
    }
}

/* Makes "count" records of "size" bytes of a shape, their transactions
 * in an order. */
static void make_records(uint8_t *records, size_t count, size_t size,
                         int shape, int order)
{
    /* how many records in 1,000 start a new address */
    unsigned fresh = shape == SPREAD || shape == CLUSTERS ? 388
                     : shape == ANYWHERE ? 900
                     : shape == LAST_NUMBER ? 500
                     : shape == LAST_BYTE ? 100 : 0;
    for (size_t i = 0; i < count; i++) {
        uint8_t *record = records + i * size;
        uint32_t tx, position = (uint32_t)(next_random() % 5000);
        if (i == 0 || next_random() % 1000 < fresh ||
            (shape == THREE_ADDRESSES && i < 3))
            new_key(record, shape);
        else if (shape == THREE_ADDRESSES)
            memcpy(record, records + (next_random() % 3) * size, 12);
        else
            memcpy(record, records + (next_random() % i) * size, 12);
        switch (order) {
        case CHAIN:
            tx = (uint32_t)(i / 3);
            position = (uint32_t)(i % 3);
            break;
        case REVERSE:
            tx = (uint32_t)(count - i);
            break;
        case RUNS:
            /* runs of 500 records, each from a place of its own */
            tx = (uint32_t)((i / 500 * 7919 % 97) * 100000 + i % 500);
            break;
        case NO_ORDER:
            tx = (uint32_t)next_random() % 1400000000u;
            break;
        case ONE_TRANSACTION:
            tx = 123456789;
            position = (uint32_t)next_random();
            break;
        default:
            tx = 123456789;
            position = (uint32_t)(next_random() % 3);
            break;
        }
        if (shape == ALL_THE_SAME)
            tx = position = 7;
        put_number(record + 12, tx);
        if (size > 16) {
            put_number(record + 16, position);
            for (int b = 20; b < 28; b++)
                record[b] = shape == ALL_THE_SAME ? 9 : (uint8_t)next_random();
        }
    }
}

/* The number of the first 4 bytes of a record. */
static uint32_t number_of(const uint8_t *record)
{
    return (uint32_t)record[0] << 24 | (uint32_t)record[1] << 16 |
           (uint32_t)record[2] << 8 | record[3];
}

/* Makes "count" records with keys that are spread in the range of the
 * bucket, then gives two records in five to one large address, and
 * places the records of the lower half of the range and those of the
 * higher half: see the head of this file. Records that stay on one side
 * keep their order. */
static void make_placed(uint8_t *records, size_t count, size_t size,
                        int order, int large, int placement)
{
    const uint32_t middle = BUCKET_FIRST + (BUCKET_LAST - BUCKET_FIRST) / 2;
    make_records(records, count, size, SPREAD, order);
    if (large != NO_LARGE) {
        uint8_t key[12];
        new_key(key, SPREAD);
        put_number(key, large == LARGE_LOWEST ? BUCKET_FIRST
                        : large == LARGE_HIGHEST ? BUCKET_LAST : middle);
        for (size_t i = 0; i < count; i++)
            if (next_random() % 5 < 2)
                memcpy(records + i * size, key, 12);
    }
    if (placement == AS_MADE)
        return;
    uint8_t *made = exact(count * size);
    size_t at = 0;
    memcpy(made, records, count * size);
    for (int lower = placement == LOWER_FIRST, side = 0; side < 2;
         side++, lower = !lower)
        for (size_t i = 0; i < count; i++)
            if ((number_of(made + i * size) < middle) == lower)
                memcpy(records + at++ * size, made + i * size, size);
    free(made);
}

/* The lowest and the highest number of the first 4 bytes of the records. */
static void range_of(const uint8_t *records, size_t count, size_t size,
                     uint32_t *low, uint32_t *high)
{
    *low = UINT32_MAX;
    *high = 0;
    for (size_t i = 0; i < count; i++) {
        uint32_t n = number_of(records + i * size);
        *low = n < *low ? n : *low;
        *high = n > *high ? n : *high;
    }
    if (count == 0)
        *low = *high = 0;
}

/* The comparison of qsort, of two numbers of records: their keys, as
 * memcmp says, then their numbers, so that records with one key stay in
 * their order. */
static const uint8_t *compared;
static size_t compared_size, compared_key;

static int compare(const void *a, const void *b)
{
    size_t i = *(const size_t *)a, j = *(const size_t *)b;
    int keys = memcmp(compared + i * compared_size, compared + j * compared_size,
                      compared_key);
    return keys != 0 ? keys : (i > j) - (i < j);
}

/* Writes the records in the order that the kernel must give to "sorted". */
static void reference_sort(const uint8_t *records, uint8_t *sorted,
                           size_t count, const struct kind *kind)
{
    size_t *numbers = exact(count * sizeof *numbers);
    for (size_t i = 0; i < count; i++)
        numbers[i] = i;
    compared = records;
    compared_size = kind->size;
    compared_key = kind->key;
    if (count > 0)
        qsort(numbers, count, sizeof *numbers, compare);
    for (size_t i = 0; i < count; i++)
        memcpy(sorted + i * kind->size, records + numbers[i] * kind->size,
               kind->size);
    free(numbers);
}

/* The least spare for a count of records: the half of them, rounded up,
 * and HASKOIN_INDEXER_ADDRESS_SORT_LEAST bytes. */
static size_t least_spare(const struct kind *kind, size_t count)
{
    return LEAST + (count - count / 2) * kind->size;
}

/* Sorts "count" records, which it frees, with a spare of "more" bytes
 * above the least and a hint, and compares the result with the
 * reference. "made" says how the records were made. */
static void check_sort(const struct kind *kind, size_t more, int hint,
                       uint8_t *records, size_t count, const char *made)
{
    size_t bytes = count * kind->size;
    size_t spare_size = least_spare(kind, count) + more;
    uint8_t *expected = exact(bytes);
    void *spare = exact(spare_size);
    uint32_t low, high, first, last;
    const char *failed = NULL;
    reference_sort(records, expected, count, kind);
    range_of(records, count, kind->size, &low, &high);
    switch (hint) {
    case RIGHT: first = low, last = high; break;
    case WHOLE: first = 0, last = UINT32_MAX; break;
    case BELOW: first = low / 4, last = low / 2; break;
    case ABOVE: first = high + (UINT32_MAX - high) / 2, last = UINT32_MAX; break;
    case INSIDE:
        first = low + (high - low) / 3, last = high - (high - low) / 3;
        break;
    case ONE_VALUE: first = last = low + (high - low) / 2; break;
    default: first = high, last = low; break;
    }
    cases++;
    if (kind->sort(records, count, first, last, spare, spare_size) !=
        HASKOIN_INDEXER_ADDRESS_SORT_OK)
        failed = "refused";
    for (size_t i = 1; i < count && failed == NULL; i++)
        if (memcmp(records + (i - 1) * kind->size, records + i * kind->size,
                   kind->key) > 0)
            failed = "not in the order of the keys";
    if (failed == NULL && count > 0 && memcmp(records, expected, bytes) != 0)
        failed = "not the records that were given, those with one key in "
                 "their order";
    if (failed != NULL && failures++ < 20)
        printf("FAIL %s: %zu %s records, %s, hint %s, spare %zu\n", failed,
               count, kind->name, made, hint_names[hint], spare_size);
    free(spare);
    free(expected);
    free(records);
}

/* Records of a shape, their transactions in an order. */
static void check_case(const struct kind *kind, size_t more, int shape,
                       int order, int hint, size_t count)
{
    char made[100];
    uint8_t *records = count == 0 ? NULL : exact(count * kind->size);
    make_records(records, count, kind->size, shape, order);
    snprintf(made, sizeof made, "%s, %s", shape_names[shape],
             order_names[order]);
    check_sort(kind, more, hint, records, count, made);
}

/* Records that are placed in the halves, with or without a large
 * address. */
static void check_placed(const struct kind *kind, size_t more, int order,
                         int hint, int large, int placement, size_t count)
{
    char made[160];
    uint8_t *records = exact(count * kind->size);
    make_placed(records, count, kind->size, order, large, placement);
    snprintf(made, sizeof made, "%s, %s, %s", order_names[order],
             large_names[large], placement_names[placement]);
    check_sort(kind, more, hint, records, count, made);
}

/* A spare that the kernel must refuse: the status, and the records left
 * as they were. */
static void check_refusal(const struct kind *kind, const char *what,
                          size_t offset, size_t spare_size)
{
    enum { COUNT = 2001 };
    uint8_t *records = exact(COUNT * kind->size);
    uint8_t *before = exact(COUNT * kind->size);
    uint8_t *spare = exact(offset + spare_size);
    make_records(records, COUNT, kind->size, SPREAD, NO_ORDER);
    memcpy(before, records, COUNT * kind->size);
    cases++;
    if (kind->sort(records, COUNT, BUCKET_FIRST, BUCKET_LAST, spare + offset,
                   spare_size) != HASKOIN_INDEXER_ADDRESS_SORT_BAD_SPARE ||
        memcmp(before, records, COUNT * kind->size) != 0) {
        failures++;
        printf("FAIL %s records: %s was not refused\n", kind->name, what);
    }
    free(spare);
    free(before);
    free(records);
}

int main(void)
{
    /* The working memory of the least spare holds 843 funding records or
     * 1,024 history records as one group, and not one more */
    static const size_t counts[] = {
        0, 1, 2, 3, 7, SMALL - 1, SMALL, SMALL + 1, SMALL + 2, 99, 501,
        842, 843, 844, 845, 1023, 1024, 1025, 1026, 1999, 5003, 20011};
    static const size_t spares[] = {0, 1024 * 1024};
    /* The hints of the placed records: groups of 10 or 30 records, which
     * the least spare holds; 10 groups, which it does not hold; and both */
    static const int placed_hints[] = {RIGHT, WHOLE, INSIDE};
    static const size_t placed_counts[] = {3301, 20011, 60000};
    for (int k = 0; k < 2; k++) {
        const struct kind *kind = &kinds[k];
        for (size_t s = 0; s < 2; s++) {
            int turn = 0;
            for (int shape = 0; shape < SHAPES; shape++) {
                /* every count, the orders and the hints in turn */
                for (size_t c = 0; c < sizeof counts / sizeof counts[0]; c++)
                    for (int twice = 0; twice < 2; twice++, turn++)
                        check_case(kind, spares[s], shape, turn % ORDERS,
                                   turn % HINTS, counts[c]);
                /* every order with every hint, on groups that the least
                 * spare does not hold */
                for (int order = 0; order < ORDERS; order++)
                    for (int hint = 0; hint < HINTS; hint++)
                        check_case(kind, spares[s], shape, order, hint, 3301);
                /* many groups, cut again where the keys are not spread */
                check_case(kind, spares[s], shape, shape % ORDERS, RIGHT,
                           60000);
            }
            /* every placement with every large address, hint and count,
             * the orders in turn */
            for (int placement = 0; placement < PLACEMENTS; placement++)
                for (int large = 0; large < LARGES; large++)
                    for (size_t h = 0; h < 3; h++)
                        for (size_t c = 0; c < 3; c++, turn++)
                            check_placed(kind, spares[s], turn % ORDERS,
                                         placed_hints[h], large, placement,
                                         placed_counts[c]);
        }
        /* more records than the working memory of the least spare has
         * bytes */
        check_case(kind, 0, SPREAD, CHAIN, ONE_VALUE, 70001);
        /* 2,001 records: the half is 1,001 */
        check_refusal(kind, "a spare one byte below the least", 0,
                      LEAST + 1001 * kind->size - 1);
        check_refusal(kind, "a spare for 2 records fewer", 0,
                      LEAST + 1000 * kind->size);
        check_refusal(kind, "a spare of no byte", 0, 0);
        check_refusal(kind, "a spare that starts 4 bytes after a multiple of 8",
                      4, LEAST + 1001 * kind->size);
    }
    printf("address_sort: %d cases, %d failures\n", cases, failures);
    return failures > 0;
}
