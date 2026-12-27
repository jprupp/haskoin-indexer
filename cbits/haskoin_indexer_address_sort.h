/*
 * The address sort kernel of haskoin-indexer: sorts the funding records
 * or the history records of a bucket by address key, transaction and
 * position.
 *
 * Why: step 4 of the first build writes one record for each address,
 * from 3.7 billion funding records and 3.6 billion history records of
 * mainnet, which step 2 left in buckets by the first bits of the address
 * key, in the order of the scan. The step needs each bucket by key, then
 * by transaction number, then by position. A sort that knows nothing of
 * the records (sediment_sort, which the step called before) moves each
 * record at each byte of the key where the records of its group differ:
 * three times for a bucket of mainnet, by swaps. It was half of the
 * processor time of the step.
 *
 * What is known of the records, and makes less work:
 *
 *   - The keys of a bucket are hashes in one range of values, evenly
 *     spread. So one pass can deal each record to a small group of
 *     neighbour keys, which the caches of the processor hold.
 *   - An address has several records: 2.4 funding records for each
 *     address of mainnet. So the records of a group are not sorted: a
 *     table finds the address of each, and only the addresses are
 *     sorted, 16 bytes each.
 *   - The scan wrote the records of a block file in the order of the
 *     chain. So the records of one address are in order already, or are a
 *     few runs that are in order, and these only need to be merged.
 *
 * Only the time depends on this. Keys that are not spread, one address
 * with all the records, records in the reverse order of the chain or in
 * no order: every array comes out sorted.
 *
 * The contract. A funding record is 28 bytes and a history record 16, as
 * the scanner writes them (struct haskoin_indexer_scan_funding and
 * struct haskoin_indexer_scan_history): the address key in 12 bytes,
 * the transaction number in 4 and, in a funding record, the position in
 * 4 and the amount in 8, each number with its most significant byte
 * first. The sort key is the first 20 bytes of a funding record, and the
 * whole of a history record. Keys are compared as unsigned bytes, from
 * the first to the last, as memcmp compares them, and a record whose key
 * compares lower comes first: the order that sediment_sort gives with
 * the same key. Records with equal keys keep the order that they had in
 * the array. The step has none that differ: two outputs never share a
 * transaction and a position, and two history records with one key are
 * the same bytes. So the result is the same bytes as before.
 *
 * "first" and "last" say where the keys are: the lowest and the highest
 * value that the first 4 bytes of a key of the bucket can have, as a
 * number with its most significant byte first. They are a hint, for the
 * time only: a key outside them is sorted to its place like any other,
 * and so is every key when "first" is not below "last". The caller knows
 * the range from the count of the buckets (haskoin_indexer_route_even);
 * the kernel would need a pass over the bucket to find it.
 *
 * The spare is memory that the caller lends for the call: the kernel
 * may write anything to it, and keeps nothing in it. It must start at a
 * multiple of 8 and have room for half of the records, rounded up, and
 * HASKOIN_INDEXER_ADDRESS_SORT_LEAST bytes more at least. What it has
 * above the half of the records is the working memory, where a group is
 * ordered, up to HASKOIN_INDEXER_ADDRESS_SORT_GROUP bytes, 4 MiB: these
 * hold a group of 53,000 funding records or 65,000 history records. A
 * group takes 68 bytes of the working memory for a funding record and
 * 56 for a history record, and 8 to 16 more for its table. More than
 * 4 MiB is not used.
 *
 * The design, in three parts.
 *
 * 1. The groups. The group of a record is its value in the range,
 *    shifted so that the range gives 1,025 to 2,048 groups: a bucket of
 *    12 million records then has groups of 6,000 to 12,000. A shift, and
 *    not a division, so that the groups are in the order of the keys
 *    whatever the range. A value outside the range goes to the first or
 *    to the last group. A pass counts the records of each group. Then
 *    the first half of the records is dealt to the spare, each record
 *    after the last one of its group, and the second half to the start
 *    of the array, which is free by then. So a group is two parts, one
 *    in the spare and one in the array, and each part has its records
 *    in the order that they had: the runs of an address are still runs.
 *    The back of the array is free.
 * 2. The order of a group, which is the method of haskoin-store
 *    (cbits/haskoin_store_addresses.c of its commit 44a800c6). A table
 *    with open addressing gives each record the number of its address.
 *    The addresses are sorted: one pass by their place between the
 *    lowest and the highest leaves them in bins of about one, which are
 *    then put right. The records are copied to the working memory, those
 *    of each address together, in the order that they had, and from
 *    there to the place of the group in the array. An address whose
 *    records were not in order is known by then: its runs are merged two
 *    by two, by transaction and position, from one array to the other.
 *
 *    The two parts of a group are read where the deal left them, and
 *    the groups are ordered from the last to the first. The place of a
 *    group is then free, or holds records of this group only: the
 *    records of the second half of the groups before it are before its
 *    place, because these groups will take the room between with their
 *    records of the first half. A group reads all its records before it
 *    writes one. cut_and_sort, in the .c file, has the proof.
 * 3. A group that is too large for part 2: one address with a hundred
 *    thousand records, keys that are not spread, or a hint that was
 *    wrong. Its two parts are put together in its place. A pass reads
 *    the lowest and the highest value of its records, and the group is
 *    cut into groups again, as in 1, by that range. When all the values
 *    are the same, the next 4 bytes of the key are read: the key, then
 *    the transaction number, then the position. So the records of one
 *    large address end in groups by transaction number, which are
 *    ordered as in 2. Each cut makes the range of a group 1,024 times
 *    smaller or more, so there are 3 cuts at most for 4 bytes of the
 *    key.
 *
 *    The cut of a group may have less of the spare than the half of
 *    its records: the groups before it still have their first parts there.
 *    But the array has free room before the place of the group, as
 *    many records as these first parts. So the cut deals to the spare
 *    the half of the records that this room does not hold, and the
 *    others to the room and to the place of those. The spare of the
 *    call is then enough for every cut: cut_and_sort has the count.
 *
 * A group of HASKOIN_INDEXER_ADDRESS_SORT_SMALL records or fewer is put
 * together in its place and sorted by insertion.
 *
 * How often a record is copied: once from one place of memory to
 * another that the caches do not hold, in the deal, and twice in the
 * order of its group, to the working memory and to its place. Each
 * record is read once more, by the pass that counts. That matters
 * because the memory of the machine, and not the processor, limits the
 * sort when many threads sort at once: see the first of the rejected
 * designs.
 *
 * No input makes the time quadratic, but keys that are made for it, and
 * those within a bound (below). The table is searched from a product of
 * the whole key, so keys that share bytes do not meet in it. A bin of
 * many addresses, which evenly spread keys never give, is sorted as a
 * heap. Runs of one record each, as in the reverse order of the chain,
 * are merged in as many passes as their count has bits.
 *
 * Keys that are made to meet in the table are the one exception, and it
 * is bounded. The product has no secret, so someone can search for
 * addresses of one group that all start at one slot of the table: the
 * search of the table is then linear, and the order of that group
 * quadratic. A group is 53,970 funding records at most, so one such
 * group costs about a second (0.79 s measured for 48,000 records, against
 * 0.002 s), for 48,000 outputs that its maker paid for on the chain, each
 * of an address found among half a million. Rejected: a seed from the
 * caller in the product. It makes the search for such keys impossible,
 * for one more parameter, against a delay that costs its maker far more
 * than it costs a first build.
 *
 * Memory, and why half of the records. Step 4 writes the address
 * records of a bucket to one buffer, which has room for half of the
 * bytes of the records of the bucket, after the sorts. The sorts work in
 * that buffer before: it is their spare. Half of the funding records and
 * 4 MiB is less than that room. So the spare takes no memory that the
 * task of a bucket did not have already, but for the smallest buckets
 * (Haskoin.Indexer.Build.AddressesPlan), and the system gives the
 * buffer its memory once.
 *
 * Rejected. The times are of a micro-benchmark, not of the step: one
 * made-up bucket of 8 million records for each thread, as 24 scans leave
 * it, on a processor with 8 fast and 16 slow cores and two channels of
 * memory (Intel Core Ultra 9 275HX), in nanoseconds for a record.
 *
 *   - The groups put together in the array before their order: the
 *     records of the first half of each group, then those of the second,
 *     from the last group to the first. An earlier version of this
 *     kernel did that. It is one more copy of every record from one
 *     place of memory to another, three passes that write the whole
 *     bucket where there are two now, and with many threads the memory
 *     limits the sort. Funding records, sediment_sort, then that
 *     version, then this one: 42, 26 and 25 on one fast core; 52, 39
 *     and 35 on the 8 fast cores; 78, 63 and 50 on the 16 slow cores;
 *     88, 80 and 63 on all 24. History records: 37, 22 and 22; 42, 29
 *     and 27; 56, 43 and 35; 61, 52 and 42.
 *   - The records of each address put together in the place of the
 *     group, and not in the working memory first, for a group whose
 *     second part is before its place: one copy fewer. Built and
 *     measured: 67 for a funding record on 24 threads, where the copy
 *     through the working memory takes 63, and 28 against 23 for a
 *     history record on one slow core. The place is memory that the
 *     caches do not hold, and the records of 3,000 addresses are written
 *     to it at as many places at once, which the processor cannot guess;
 *     the copy from the working memory writes it from its start to its
 *     end.
 *   - A second array as large as the bucket, which each record is
 *     copied to at the place of its group, as haskoin-store does. It
 *     copies a record from one place of memory to another once, as the
 *     halves now do, and needs no pass from the last group to the
 *     first. But it does not fit in the room that the task has: the
 *     funding records are 0.64 of the bytes of a bucket of mainnet, and
 *     the room is half. The task would take a tenth more memory, and on
 *     a machine with 8 GB that memory is better spent on larger buckets
 *     (sediment_sort.h rejects a second array for the same reason).
 *   - Stores that go past the caches, for the deal or for the copy to
 *     the place of a group: what they gain depends on the processor.
 *   - Groups made in place, by swaps, as a pass of sediment_sort makes
 *     them, with a spare of 4 MiB only. Built first, and measured on a
 *     made-up bucket of 4 million funding records, on one core: the
 *     swaps leave the records of a group in no order, so the runs of
 *     every address were lost, and the merges took a third of the time.
 *     The whole sort was 1.2 times as fast as sediment_sort, where this
 *     one is 1.7 to 2.5 times as fast.
 *   - The count of the buckets and the number of this one in place of
 *     the range, with a refusal of a key of another bucket. The kernel
 *     would be right only when its arithmetic of the buckets is the one
 *     of the router. With a hint, a wrong range costs time and nothing
 *     else, and the caller checks the bucket of the lowest and of the
 *     highest key after the sort, which is two records to read.
 *   - sediment_sort for a group that is too large. It is a symbol of
 *     another package, and it reads the 12 bytes of the key of one large
 *     address one after the other, in 12 passes, where the cut by range
 *     reads them in 3.
 *   - 1,024 groups in place of 2,048: the same time on one fast core,
 *     and 3 to 7 hundredths more on 16 and on 24 threads. 4,096 groups:
 *     1 to 3 hundredths less, for places that take the whole of the
 *     least working memory. More groups keep the groups of the largest
 *     buckets in the caches.
 *
 * The kernel allocates nothing. It calls itself once for each cut, 16
 * times at most for a key of 20 bytes, and its frames hold a few numbers
 * each: the places of a cut are in the working memory, and the order of
 * a group is a function of its own, which is not in these frames. A cut
 * takes 320 bytes of stack with GCC 15 at -O2, so the stack stays under
 * 8 KB.
 *
 * The code is plain C11 for any processor: numbers are read byte by byte
 * and records are moved through memcpy, so neither the byte order nor
 * the alignment of the records matters. No function keeps a state or
 * does input or output: several threads can sort at once, each its own
 * array with its own spare.
 *
 * Haskoin.Indexer.Kernel.AddressSort is the Haskell binding.
 */

#ifndef HASKOIN_INDEXER_ADDRESS_SORT_H
#define HASKOIN_INDEXER_ADDRESS_SORT_H

#include <stddef.h>
#include <stdint.h>

/* Bytes of a funding record, and of its sort key. */
#define HASKOIN_INDEXER_ADDRESS_SORT_FUNDING 28
#define HASKOIN_INDEXER_ADDRESS_SORT_FUNDING_KEY 20

/* Bytes of a history record, which is its sort key. */
#define HASKOIN_INDEXER_ADDRESS_SORT_HISTORY 16

/* The bytes that a spare has besides the half of the records, at least:
 * a working memory for the places of a cut into groups, or for a group
 * of 843 funding records or 1,024 history records. */
#define HASKOIN_INDEXER_ADDRESS_SORT_LEAST 65536

/* The most bytes of the spare that are the working memory, where a
 * group is ordered: memory that the caches of a processor hold, or
 * nearly. */
#define HASKOIN_INDEXER_ADDRESS_SORT_GROUP 4194304

/* A group of this many records or fewer is sorted by insertion. */
#define HASKOIN_INDEXER_ADDRESS_SORT_SMALL 24

/* What a call answers. */
enum haskoin_indexer_address_sort_status {
    HASKOIN_INDEXER_ADDRESS_SORT_OK = 0,
    /* The spare does not start at a multiple of 8, or it has not the
     * room that the count of the records asks for. Nothing was read or
     * written. */
    HASKOIN_INDEXER_ADDRESS_SORT_BAD_SPARE = 1,
};

/*
 * Sorts the "count" funding records at "records" by their first 20
 * bytes: address key, transaction number, position. "first" and "last"
 * are the range of the first 4 bytes of the keys, as a hint, and "spare"
 * is "spare_size" bytes that the call may write to: see the head of this
 * file. The spare has room for half of the records, rounded up, and
 * HASKOIN_INDEXER_ADDRESS_SORT_LEAST bytes more at least.
 *
 * "records" may be NULL when "count" is 0. The records and the spare
 * must not overlap.
 */
int haskoin_indexer_address_sort_fundings(uint8_t *records, size_t count,
                                          uint32_t first, uint32_t last,
                                          void *spare, size_t spare_size);

/*
 * The same for history records, sorted by all their 16 bytes: address
 * key, transaction number.
 */
int haskoin_indexer_address_sort_histories(uint8_t *records, size_t count,
                                           uint32_t first, uint32_t last,
                                           void *spare, size_t spare_size);

#endif
