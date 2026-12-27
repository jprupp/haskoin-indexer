/*
 * The funding records or the history records of a bucket, sorted by
 * address key, transaction and position.
 * haskoin_indexer_address_sort.h says why and how to use it.
 *
 * The two kinds of records differ by two numbers: the size of a record
 * and the size of its key. Each function that works on records takes
 * them as arguments and is "inline", and SORT_OF_KIND makes a copy of
 * the sort for each kind, where they are constants: a record is then
 * moved by a few loads and stores, with no loop.
 */

#include <string.h>

#include "haskoin_indexer_address_sort.h"

/* Bytes of an address key, at the start of a record. */
#define ADDRESS 12

#define SMALL HASKOIN_INDEXER_ADDRESS_SORT_SMALL

/* A cut makes 2^CUT_BITS groups at most. More groups are smaller, and a
 * small group is ordered in the caches of the processor. But the passes
 * that deal the records write to all the groups in turn, and each group
 * that they write to takes a line of the cache and a page of the table of
 * the addresses of memory. */
#define CUT_BITS 11
#define MOST_GROUPS ((size_t)1 << CUT_BITS)

/* The bytes of the working memory that a cut takes while it deals the
 * records: where the next record of each group goes, for each of the two
 * parts of the records. */
#define CUT_PLACES (2 * MOST_GROUPS * sizeof(size_t))

#if defined(__GNUC__) || defined(__clang__)
#define ALWAYS_INLINE static inline __attribute__((always_inline))
/* For a function that the sort calls from a frame of each cut, and that
 * calls no cut: its numbers must not be in that frame. */
#define NEVER_INLINE static __attribute__((noinline))
#else
#define ALWAYS_INLINE static inline
#define NEVER_INLINE static
#endif

_Static_assert(CUT_PLACES <= HASKOIN_INDEXER_ADDRESS_SORT_LEAST,
               "the least working memory holds the places of a cut");
_Static_assert(HASKOIN_INDEXER_ADDRESS_SORT_GROUP <= UINT32_MAX,
               "the numbers of the records of a group are 32 bits");
_Static_assert(HASKOIN_INDEXER_ADDRESS_SORT_FUNDING_KEY == ADDRESS + 8 &&
                   HASKOIN_INDEXER_ADDRESS_SORT_HISTORY == ADDRESS + 4,
               "a key is an address key and one or two numbers of 4 bytes");

/* --- Numbers and records ------------------------------------------------ */

/* A number of 4 bytes, most significant byte first. */
static inline uint32_t number_at(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 |
           p[3];
}

/* A number of 8 bytes, most significant byte first. */
static inline uint64_t long_number_at(const uint8_t *p)
{
    return (uint64_t)number_at(p) << 32 | number_at(p + 4);
}

/* What follows the address key in a sort key of "key" bytes, as one
 * number: the transaction, and the position when the key has one. It
 * rises as the bytes do. */
ALWAYS_INLINE uint64_t tail_of(const uint8_t *record, size_t key)
{
    return key == ADDRESS + 8 ? long_number_at(record + ADDRESS)
                              : number_at(record + ADDRESS);
}

/* Whether the key of "a" is above the key of "b", as memcmp says. */
ALWAYS_INLINE int key_above(const uint8_t *a, const uint8_t *b, size_t key)
{
    uint64_t start_a = long_number_at(a), start_b = long_number_at(b);
    if (start_a != start_b)
        return start_a > start_b;
    uint32_t end_a = number_at(a + 8), end_b = number_at(b + 8);
    if (end_a != end_b)
        return end_a > end_b;
    return tail_of(a, key) > tail_of(b, key);
}

ALWAYS_INLINE void swap_records(uint8_t *a, uint8_t *b, size_t size)
{
    size_t i = 0;
    for (; i + 8 <= size; i += 8) {
        uint64_t x, y;
        memcpy(&x, a + i, 8);
        memcpy(&y, b + i, 8);
        memcpy(a + i, &y, 8);
        memcpy(b + i, &x, 8);
    }
    for (; i + 4 <= size; i += 4) {
        uint32_t x, y;
        memcpy(&x, a + i, 4);
        memcpy(&y, b + i, 4);
        memcpy(a + i, &y, 4);
        memcpy(b + i, &x, 4);
    }
}

/* Sorts a few records by their keys. */
ALWAYS_INLINE void insertion_sort(uint8_t *records, size_t count, size_t size,
                                  size_t key)
{
    for (size_t i = 1; i < count; i++)
        for (size_t j = i; j > 0; j--) {
            uint8_t *before = records + (j - 1) * size;
            uint8_t *after = records + j * size;
            if (!key_above(before, after, key))
                break;
            swap_records(before, after, size);
        }
}

/* --- The order of a group, in the working memory ------------------------ */

/* An address of a group: its key as two numbers, which are in the order
 * of its bytes. */
struct entry {
    uint64_t start;
    uint32_t end;
    /* the count of the addresses found before it */
    uint32_t index;
};

_Static_assert(sizeof(struct entry) == 16, "an entry has no gap");

static inline int entry_above(const struct entry *a, const struct entry *b)
{
    return a->start > b->start || (a->start == b->start && a->end > b->end);
}

static void insert_entries(struct entry *entries, uint32_t count)
{
    for (uint32_t i = 1; i < count; i++) {
        struct entry x = entries[i];
        uint32_t j = i;
        for (; j > 0 && entry_above(&entries[j - 1], &x); j--)
            entries[j] = entries[j - 1];
        entries[j] = x;
    }
}

/* Puts the entry at "root" at its place in the heap of "count" entries
 * below it, where an entry is not below the two after it. */
static void sift(struct entry *entries, uint32_t root, uint32_t count)
{
    struct entry x = entries[root];
    for (;;) {
        uint32_t child = 2 * root + 1;
        if (child >= count)
            break;
        if (child + 1 < count &&
            entry_above(&entries[child + 1], &entries[child]))
            child++;
        if (!entry_above(&entries[child], &x))
            break;
        entries[root] = entries[child];
        root = child;
    }
    entries[root] = x;
}

/* Sorts many entries in place, whatever they are: the keys of a bin are
 * few unless they are not spread, and then no order of theirs makes this
 * slow. */
static void heap_sort(struct entry *entries, uint32_t count)
{
    for (uint32_t i = count / 2; i-- > 0;)
        sift(entries, i, count);
    for (uint32_t end = count - 1; end > 0; end--) {
        struct entry x = entries[0];
        entries[0] = entries[end];
        entries[end] = x;
        sift(entries, 0, end);
    }
}

/* Sorts the addresses of a group, and answers where they are: at
 * "entries" or at "other", which has room for as many. "ends" has room
 * for "room" numbers, 64 at least.
 *
 * The keys are evenly spread between the lowest and the highest: one
 * pass by their place in that range leaves about one in each bin. */
static struct entry *sort_entries(struct entry *entries, struct entry *other,
                                  uint32_t count, uint32_t *ends,
                                  uint32_t room)
{
    if (count <= SMALL) {
        insert_entries(entries, count);
        return entries;
    }
    uint64_t low = entries[0].start, high = low;
    for (uint32_t i = 1; i < count; i++) {
        uint64_t start = entries[i].start;
        low = start < low ? start : low;
        high = start > high ? start : high;
    }
    uint32_t bins = 32;
    while (bins < count && bins <= room / 2)
        bins *= 2;
    unsigned shift = 0;
    while ((high - low) >> shift >= bins)
        shift++;
#define BIN(e) ((uint32_t)(((e).start - low) >> shift))
    memset(ends, 0, bins * sizeof *ends);
    for (uint32_t i = 0; i < count; i++)
        ends[BIN(entries[i])]++;
    for (uint32_t bin = 0, at = 0; bin < bins; bin++) {
        uint32_t size = ends[bin];
        ends[bin] = at;
        at += size;
    }
    for (uint32_t i = 0; i < count; i++)
        other[ends[BIN(entries[i])]++] = entries[i];
#undef BIN
    for (uint32_t bin = 0, at = 0; bin < bins; bin++) {
        uint32_t size = ends[bin] - at;
        if (size > SMALL)
            heap_sort(other + at, size);
        else if (size > 1)
            insert_entries(other + at, size);
        at = ends[bin];
    }
    return other;
}

/* The end of the records from "from" on that are in order. */
ALWAYS_INLINE uint32_t run_end(const uint8_t *records, uint32_t from,
                               uint32_t count, size_t size, size_t key)
{
    uint32_t end = from + 1;
    uint64_t last = tail_of(records + (size_t)from * size, key);
    for (; end < count; end++) {
        uint64_t tail = tail_of(records + (size_t)end * size, key);
        if (tail < last)
            break;
        last = tail;
    }
    return end;
}

/* Puts the "count" records of one address in the order of what follows
 * their address key, in "to", from "from", which it may write to: runs
 * that are in order already are merged two by two, from one array to
 * the other, until one run is left. Few runs take few passes, and
 * records with one key keep the order that they had. */
ALWAYS_INLINE void merge_runs(uint8_t *from, uint8_t *to, uint32_t count,
                              size_t size, size_t key)
{
    uint8_t *const target = to;
    for (;;) {
        uint32_t start = 0;
        uint8_t *out = to;
        while (start < count) {
            uint32_t a = start, middle = run_end(from, start, count, size, key);
            uint32_t b = middle;
            uint32_t end = middle < count
                               ? run_end(from, middle, count, size, key)
                               : count;
            while (a < middle && b < end) {
                const uint8_t *first = from + (size_t)a * size;
                const uint8_t *second = from + (size_t)b * size;
                uint32_t later = tail_of(second, key) < tail_of(first, key);
                memcpy(out, later ? second : first, size);
                out += size;
                b += later;
                a += !later;
            }
            memcpy(out, from + (size_t)a * size, (size_t)(middle - a) * size);
            out += (size_t)(middle - a) * size;
            memcpy(out, from + (size_t)b * size, (size_t)(end - b) * size);
            out += (size_t)(end - b) * size;
            if (start == 0 && end == count) {
                if (to != target)
                    memcpy(target, to, (size_t)count * size);
                return;
            }
            start = end;
        }
        uint8_t *was = from;
        from = to;
        to = was;
    }
}

/* The slots of the table of a group of "count" records of "size" bytes,
 * a power of two: twice the records or more, so that a search ends soon.
 * 0 when a working memory of "room" bytes does not hold the group. */
static inline uint32_t table_slots(size_t count, size_t size, size_t room)
{
    /* no more records than bytes: the sum below is exact, and their
     * numbers are 32 bits */
    if (count > room)
        return 0;
    uint32_t slots = 64;
    while (slots < 2 * count)
        slots *= 2;
    uint64_t needed =
        (uint64_t)count * (2 * sizeof(struct entry) + 2 * sizeof(uint32_t) + size) +
        (uint64_t)slots * sizeof(uint32_t);
    return needed <= room ? slots : 0;
}

/* The slot where the search of a key starts in a table of 2^bits slots:
 * the high bits of a product of all its bytes, so that keys which share
 * some bytes do not start at the same slots. */
static inline uint32_t slot_of(uint64_t start, uint32_t end, unsigned bits)
{
    uint64_t mixed = (start ^ ((uint64_t)end << 32) ^ end) * 0x9e3779b97f4a7c15u;
    mixed = (mixed ^ (start >> 29)) * 0xbf58476d1ce4e5b9u;
    return (uint32_t)(mixed >> (64 - bits));
}

/* What is known of an address while its records are put together: what
 * follows the key in the last one, and whether one came after a record
 * that it must be before. */
struct run {
    uint64_t last;
    uint32_t broken;
};

_Static_assert(sizeof(struct run) <= sizeof(struct entry),
               "an array of entries holds as many runs");

/* A group as a deal leaves it: two parts, and room for its records.
 *
 * The records of the first part are in the spare, and those of the
 * second part are in the array, each part in the order that its records
 * had. The first part came before the second. The place of the group,
 * where its records must be at the end, starts "lead" records after the
 * start of the second part, and nothing that is still to be read is
 * between the two. So the second part reaches into the place of the
 * group when it has more than "lead" records, and ends before it
 * otherwise.
 *
 * Records that are together already are a group with no first part and
 * no lead. */
struct group {
    uint8_t *first;
    size_t in_first;
    uint8_t *second;
    size_t in_second;
    size_t lead;
};

/* Where the records of a group must be at the end. */
static inline uint8_t *place_of(const struct group *group, size_t size)
{
    return group->second + group->lead * size;
}

/* Sorts the records of a group to its place, through the working memory,
 * which holds the group with a table of "slots" slots (table_slots).
 *
 * The records are read where the deal left them, and those of each
 * address are put together in the working memory. They are copied to the
 * place of the group when all are read, and not before: a record of the
 * second part that is still to be read may be there. */
ALWAYS_INLINE void order_group(const struct group *group, uint32_t slots,
                               void *work, size_t size, size_t key)
{
    const uint8_t *const part[2] = {group->first, group->second};
    const uint32_t in_part[2] = {(uint32_t)group->in_first,
                                 (uint32_t)group->in_second};
    uint32_t count = in_part[0] + in_part[1];
    struct entry *entries = work;
    struct entry *other = entries + count;
    /* the address of each record; how many records each has, then where the
     * next one goes; and the table: one more than an address, or 0 */
    uint32_t *address = (uint32_t *)(other + count);
    uint32_t *places = address + count;
    uint32_t *table = places + count;
    uint8_t *held = (uint8_t *)(table + slots);
    uint8_t *place = place_of(group, size);
    uint32_t addresses = 0, i = 0;
    unsigned bits = 0;
    while ((uint32_t)1 << bits < slots)
        bits++;
    memset(table, 0, slots * sizeof *table);
    for (int p = 0; p < 2; p++) {
        const uint8_t *record = part[p];
        for (uint32_t left = in_part[p]; left > 0; left--, record += size) {
            uint64_t start = long_number_at(record);
            uint32_t end = number_at(record + 8);
            uint32_t slot = slot_of(start, end, bits), found;
            while ((found = table[slot]) != 0 &&
                   (entries[found - 1].end != end ||
                    entries[found - 1].start != start))
                slot = (slot + 1) & (slots - 1);
            if (found == 0) {
                entries[addresses] = (struct entry){start, end, addresses};
                places[addresses] = 0;
                table[slot] = found = ++addresses;
            }
            address[i++] = found - 1;
            places[found - 1]++;
        }
    }
    /* The table has done its work: its memory holds the ends of the bins.
     * The array of entries that the sort leaves free holds the runs */
    const struct entry *ordered =
        sort_entries(entries, other, addresses, table, slots);
    struct run *runs = (void *)(ordered == entries ? other : entries);
    for (uint32_t a = 0, at = 0; a < addresses; a++) {
        uint32_t index = ordered[a].index, records = places[index];
        places[index] = at;
        at += records;
        runs[index] = (struct run){0, 0};
    }
    /* The records of each address together, in the order that they had.
     * Most addresses have their records in order already: no test of each
     * address here, which the processor would guess wrong, but a mark */
    i = 0;
    for (int p = 0; p < 2; p++) {
        const uint8_t *record = part[p];
        for (uint32_t left = in_part[p]; left > 0; left--, record += size) {
            uint32_t index = address[i++];
            struct run *run = &runs[index];
            uint64_t tail = tail_of(record, key);
            run->broken |= tail < run->last;
            run->last = tail;
            memcpy(held + (size_t)places[index]++ * size, record, size);
        }
    }
    memcpy(place, held, (size_t)count * size);
    /* The place of an address is now the end of its records */
    for (uint32_t a = 0, at = 0; a < addresses; a++) {
        uint32_t index = ordered[a].index, end = places[index];
        if (runs[index].broken)
            merge_runs(held + (size_t)at * size, place + (size_t)at * size,
                       end - at, size, key);
        at = end;
    }
}

/* --- The groups --------------------------------------------------------- */

/* A cut of records into groups, by the 4 bytes at "at" of each. */
struct cut {
    size_t at;
    /* The range of the values. A value outside it counts as the nearest
     * one inside. */
    uint32_t low, high;
    /* what makes a group of a value of the range */
    unsigned shift;
};

/* The cut of a range into MOST_GROUPS groups at most, and more than half
 * as many unless the range has fewer values. */
static inline struct cut cut_of(size_t at, uint32_t low, uint32_t high)
{
    struct cut cut = {at, low, high, 0};
    while ((high - low) >> cut.shift >= MOST_GROUPS)
        cut.shift++;
    return cut;
}

/* The group of a record: it rises with the 4 bytes of the cut. */
static inline size_t group_of(const struct cut *cut, const uint8_t *record)
{
    uint32_t value = number_at(record + cut->at);
    value = value < cut->low ? cut->low : value;
    value = value > cut->high ? cut->high : value;
    return (value - cut->low) >> cut->shift;
}

/* How many of "count" records a deal puts in the spare, when the array
 * has room for "lead" records before them: the half of those that the
 * room does not hold, rounded up. The others then fit in the room and
 * in the place of those: count - n <= lead + n. */
static inline size_t dealt_to_spare(size_t count, size_t lead)
{
    return count > lead ? count - lead - (count - lead) / 2 : 0;
}

/* Deals each record to its group, in two parts, and the records of a
 * group in the order that they had in their part: the runs of an address
 * are kept. The array has room for "lead" records before the records.
 * "places" has CUT_PLACES bytes, and "spare" has room for
 * dealt_to_spare(count, lead) records.
 *
 * The first records, as many as that, are dealt to the spare: the first
 * part. The others are dealt to the array, from the start of the room
 * on: the second part. It ends in the room or in the place of the first
 * part, which is free by then, so no record is written over before it is
 * read. In each of the two, the groups are in their order, one after
 * the other. */
ALWAYS_INLINE void deal_to_groups(uint8_t *records, size_t count, size_t lead,
                                  size_t size, const struct cut *cut,
                                  size_t *places, uint8_t *spare)
{
    size_t groups = ((cut->high - cut->low) >> cut->shift) + 1;
    /* how many records of each part a group has, then where its next one
     * goes */
    size_t *first = places, *second = first + MOST_GROUPS;
    uint8_t *room = records - lead * size;
    size_t in_first = dealt_to_spare(count, lead);
    memset(first, 0, groups * sizeof *first);
    memset(second, 0, groups * sizeof *second);
    for (size_t i = 0; i < in_first; i++)
        first[group_of(cut, records + i * size)]++;
    for (size_t i = in_first; i < count; i++)
        second[group_of(cut, records + i * size)]++;
    for (size_t group = 0, to_first = 0, to_second = 0; group < groups;
         group++) {
        size_t of_first = first[group], of_second = second[group];
        first[group] = to_first;
        second[group] = to_second;
        to_first += of_first;
        to_second += of_second;
    }
    for (size_t i = 0; i < in_first; i++) {
        const uint8_t *record = records + i * size;
        memcpy(spare + first[group_of(cut, record)]++ * size, record, size);
    }
    for (size_t i = in_first; i < count; i++) {
        const uint8_t *record = records + i * size;
        memcpy(room + second[group_of(cut, record)]++ * size, record, size);
    }
}

/* The lowest and the highest number of 4 bytes at "at" of the records,
 * which are one at least. */
ALWAYS_INLINE void range_of(const uint8_t *records, size_t count, size_t size,
                            size_t at, uint32_t *low, uint32_t *high)
{
    uint32_t least = number_at(records + at), most = least;
    for (size_t i = 1; i < count; i++) {
        uint32_t value = number_at(records + i * size + at);
        least = value < least ? value : least;
        most = value > most ? value : most;
    }
    *low = least;
    *high = most;
}

/* The working memory of a call: where a cut keeps its places while it
 * deals, and where a group is ordered. It is the start of the spare, and
 * the records that a cut deals to the spare are after it. */
struct work {
    void *at;
    size_t room;
};

/* Sorts a group to its place through a working memory that holds it
 * with a table of "slots" slots. */
typedef void order_part(const struct group *group, uint32_t slots, void *work);

/* Sorts a group, whose keys are equal before byte "at", to its place.
 * The spare is free from the first part of the group on. */
typedef void sort_part(const struct work *work, const struct group *group,
                       size_t at);

/* Cuts records into groups, then sorts each group. The array has room
 * for "lead" records before the records, and "spare" has room for
 * dealt_to_spare(count, lead) records. */
typedef void sort_groups(const struct work *work, uint8_t *records,
                         size_t count, size_t lead, uint8_t *spare,
                         struct cut cut);

/* The body of a sort_groups.
 *
 * After the deal, with F(g) the records of the first part and S(g) those
 * of the second part that are in the groups before group g, and n(g)
 * the records of group g, counted in records from the start of the room:
 *
 *   - the second part of group g is at S(g), and ends at S(g + 1);
 *   - the place of group g, where its records must be at the end, is at
 *     lead + F(g) + S(g): the place of the records, which starts at
 *     "lead", holds the groups in their order.
 *
 * The groups are sorted from the last to the first, each one from its two
 * parts straight to its place, so the records are not put together in
 * between. Why no record is lost: when group g is sorted, the records of
 * the array that are still to be read are the second parts of the groups
 * before it and its own. Those of the groups before it end at S(g), and
 * the place of group g starts at lead + F(g) + S(g), which is not before
 * S(g). The place ends where the place of group g + 1 starts, and the
 * first parts are in the spare, where a sort writes from the first part
 * of its group on. The second part of group g itself reaches into its
 * place when it has more than lead + F(g) records, as struct group
 * says. So the sort of a group reads all its records before it writes
 * one to the place, or moves the second part to its end first, with
 * memmove.
 *
 * Why the spare is enough for a group that is cut again: its records are
 * put together in its place, which leaves room for lead + F(g) records
 * before them, and the spare free from F(g) on. Its cut deals
 * dealt_to_spare(n(g), lead + F(g)) records to the spare, the half of
 * n(g) - lead - F(g), and this cut had room for the half of count - lead
 * there, of which F(g) records are taken. n(g) + F(g) is not above
 * count, as the F(g) records are of other groups, so
 * n(g) - lead - F(g) <= count - lead - 2 F(g): the half fits.
 *
 * The frame holds two counts and no place: the places are in the working
 * memory, which the sort of a group writes over. The start of each part
 * of a group is found by reading the group of its records again, which
 * the sort of the group needs in the cache right after. */
ALWAYS_INLINE void cut_and_sort(const struct work *work, uint8_t *records,
                                size_t count, size_t lead, uint8_t *spare,
                                struct cut cut, size_t size, sort_part *sort)
{
    deal_to_groups(records, count, lead, size, &cut, work->at, spare);
    uint8_t *room = records - lead * size;
    /* the records of each part that are in the groups still to sort */
    size_t in_first = dealt_to_spare(count, lead);
    size_t in_second = count - in_first;
    while (in_first + in_second > 0) {
        /* the last group that has records left, in either part */
        size_t last = 0, from_first = in_first, from_second = in_second;
        if (in_first > 0)
            last = group_of(&cut, spare + (in_first - 1) * size);
        if (in_second > 0) {
            size_t other = group_of(&cut, room + (in_second - 1) * size);
            last = other > last ? other : last;
        }
        while (from_first > 0 &&
               group_of(&cut, spare + (from_first - 1) * size) == last)
            from_first--;
        while (from_second > 0 &&
               group_of(&cut, room + (from_second - 1) * size) == last)
            from_second--;
        struct group group = {spare + from_first * size, in_first - from_first,
                              room + from_second * size,
                              in_second - from_second, lead + from_first};
        sort(work, &group, cut.at);
        in_first = from_first;
        in_second = from_second;
    }
}

/* The body of a sort_part: through the working memory when it holds the
 * group. Else the records are put together in the place of the group,
 * and sorted there: by insertion when they are few, and else cut into
 * groups by the first 4 bytes of the key, from "at", that are not the
 * same in all of them. Records with one key are left in their order. */
ALWAYS_INLINE void sort_records(const struct work *work,
                                const struct group *group, size_t at,
                                size_t size, size_t key, order_part *order,
                                sort_groups *cut_them)
{
    size_t count = group->in_first + group->in_second;
    uint32_t slots = count > SMALL ? table_slots(count, size, work->room) : 0;
    if (slots != 0) {
        order(group, slots, work->at);
        return;
    }
    /* The second part first: it may be where the first part goes */
    uint8_t *records = place_of(group, size);
    memmove(records + group->in_first * size, group->second,
            group->in_second * size);
    memcpy(records, group->first, group->in_first * size);
    if (count <= SMALL) {
        insertion_sort(records, count, size, key);
        return;
    }
    for (; at < key; at += 4) {
        uint32_t low, high;
        range_of(records, count, size, at, &low, &high);
        if (low != high) {
            cut_them(work, records, count, group->lead, group->first,
                     cut_of(at, low, high));
            return;
        }
    }
}

/* The sort of records of SIZE bytes with a key of KEY bytes: groups_NAME
 * and part_NAME call each other, once for each cut.
 *
 * The spare is the working memory, then the room of the records that
 * the first cut deals to it: the half of them. */
#define SORT_OF_KIND(NAME, SIZE, KEY)                                         \
    static sort_part part_##NAME;                                             \
    NEVER_INLINE void order_##NAME(const struct group *group, uint32_t slots, \
                                   void *work)                                \
    {                                                                         \
        order_group(group, slots, work, SIZE, KEY);                           \
    }                                                                         \
    static void groups_##NAME(const struct work *work, uint8_t *records,      \
                              size_t count, size_t lead, uint8_t *spare,      \
                              struct cut cut)                                 \
    {                                                                         \
        cut_and_sort(work, records, count, lead, spare, cut, SIZE,            \
                     part_##NAME);                                            \
    }                                                                         \
    static void part_##NAME(const struct work *work,                          \
                            const struct group *group, size_t at)             \
    {                                                                         \
        sort_records(work, group, at, SIZE, KEY, order_##NAME,                \
                     groups_##NAME);                                          \
    }                                                                         \
    static int sort_##NAME(uint8_t *records, size_t count, uint32_t first,    \
                           uint32_t last, void *memory, size_t spare_size)    \
    {                                                                         \
        size_t half = count - count / 2;                                      \
        if ((uintptr_t)memory % 8 != 0 ||                                     \
            spare_size < HASKOIN_INDEXER_ADDRESS_SORT_LEAST ||                \
            half > (spare_size - HASKOIN_INDEXER_ADDRESS_SORT_LEAST) / SIZE)  \
            return HASKOIN_INDEXER_ADDRESS_SORT_BAD_SPARE;                    \
        if (count < 2)                                                        \
            return HASKOIN_INDEXER_ADDRESS_SORT_OK;                           \
        size_t room = spare_size - half * SIZE;                               \
        struct work work = {memory,                                           \
                            room < HASKOIN_INDEXER_ADDRESS_SORT_GROUP         \
                                ? room                                        \
                                : HASKOIN_INDEXER_ADDRESS_SORT_GROUP};        \
        uint8_t *spare = (uint8_t *)memory + work.room;                       \
        /* The range of the caller saves the pass that reads it, when the    \
         * records are cut at all */                                          \
        if (count > SMALL && first < last &&                                  \
            table_slots(count, SIZE, work.room) == 0) {                       \
            groups_##NAME(&work, records, count, 0, spare, cut_of(0, first,   \
                                                                  last));     \
        } else {                                                              \
            struct group all = {spare, 0, records, count, 0};                 \
            part_##NAME(&work, &all, 0);                                      \
        }                                                                     \
        return HASKOIN_INDEXER_ADDRESS_SORT_OK;                               \
    }

SORT_OF_KIND(fundings, HASKOIN_INDEXER_ADDRESS_SORT_FUNDING,
             HASKOIN_INDEXER_ADDRESS_SORT_FUNDING_KEY)
SORT_OF_KIND(histories, HASKOIN_INDEXER_ADDRESS_SORT_HISTORY,
             HASKOIN_INDEXER_ADDRESS_SORT_HISTORY)

int haskoin_indexer_address_sort_fundings(uint8_t *records, size_t count,
                                          uint32_t first, uint32_t last,
                                          void *spare, size_t spare_size)
{
    return sort_fundings(records, count, first, last, spare, spare_size);
}

int haskoin_indexer_address_sort_histories(uint8_t *records, size_t count,
                                           uint32_t first, uint32_t last,
                                           void *spare, size_t spare_size)
{
    return sort_histories(records, count, first, last, spare, spare_size);
}
