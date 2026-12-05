/*
 * Randomised torture test.  Linked directly against mallard.c, so mallard is
 * the process allocator (libc included).  Every live block is filled with a
 * pattern derived from its id and re-verified before it is resized or freed,
 * so any overlap, lost realloc contents or stray write is detected.  Blocks
 * migrate between threads through a shared exchange so remote frees happen
 * constantly, and mallard_check() audits every allocator invariant.
 *
 *   stress <threads> <ops-per-thread> <seed>
 */
#define _GNU_SOURCE
#include <errno.h>
#include <malloc.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

long mallard_check(void);

typedef struct {
    unsigned char *p;
    size_t n;
    uint64_t id;
} blk_t;

#define SLOTS 4096
#define XCHG 256

static _Atomic(blk_t *) exchange[XCHG];
static atomic_long failures, total_ops, align_checks, zero_checks, moves;
static long ops_per_thread;
static int check_often;

static uint64_t rng(uint64_t *s) {
    *s ^= *s << 13;
    *s ^= *s >> 7;
    *s ^= *s << 17;
    return *s;
}

static inline unsigned char pat(uint64_t id, size_t i) { return (unsigned char)((id * 0x9E3779B97F4A7C15ULL + i * 131) >> 29); }

/* full fill for small blocks, sparse (every 509th byte + both ends) for big */
static void fill(blk_t *b) {
    if (b->n <= 8192) {
        for (size_t i = 0; i < b->n; i++) b->p[i] = pat(b->id, i);
        return;
    }
    for (size_t i = 0; i < b->n; i += 509) b->p[i] = pat(b->id, i);
    for (size_t i = b->n - 64; i < b->n; i++) b->p[i] = pat(b->id, i);
}

/* `b->n` decides the fill mode; only the first `upto` bytes are checked */
static int verify(const blk_t *b, size_t upto) {
    size_t n = upto < b->n ? upto : b->n;
    if (b->n <= 8192) {
        for (size_t i = 0; i < n; i++)
            if (b->p[i] != pat(b->id, i)) return 0;
        return 1;
    }
    for (size_t i = 0; i < n; i += 509)
        if (b->p[i] != pat(b->id, i)) return 0;
    if (n == b->n)
        for (size_t i = b->n - 64; i < b->n; i++)
            if (b->p[i] != pat(b->id, i)) return 0;
    return 1;
}

static void fail(const char *what, const blk_t *b) {
    fprintf(stderr, "FAIL: %s (block %p size %zu id %llu)\n", what, (void *)b->p, b->n, (unsigned long long)b->id);
    atomic_fetch_add(&failures, 1);
}

static size_t rand_size(uint64_t *s) {
    unsigned r = rng(s) % 1000;
    if (r < 650) return rng(s) % 257;                       /* tiny */
    if (r < 900) return 257 + rng(s) % 3840;                /* small */
    if (r < 975) return 4096 + rng(s) % (128 * 1024);       /* medium */
    if (r < 995) return 128 * 1024 + rng(s) % (900 * 1024); /* large runs */
    return (1 << 20) + rng(s) % (6 << 20);                  /* huge mappings */
}

static void *worker(void *arg) {
    uint64_t seed = (uint64_t)(uintptr_t)arg * 0x2545F4914F6CDD1DULL + 1;
    blk_t *slot = calloc(SLOTS, sizeof *slot);
    uint64_t next_id = (uint64_t)(uintptr_t)arg << 40;
    for (long op = 0; op < ops_per_thread; op++) {
        blk_t *b = &slot[rng(&seed) % SLOTS];
        unsigned kind = rng(&seed) % 100;
        if (b->p) {
            if (!verify(b, b->n)) fail("pattern corrupted", b);
            if (kind < 15) { /* realloc */
                size_t n = rand_size(&seed);
                unsigned char *q = realloc(b->p, n ? n : 1);
                if (!q) { fail("realloc returned NULL", b); continue; }
                blk_t nb = {q, n ? n : 1, b->id}, moved = {q, b->n, b->id};
                if (!verify(&moved, nb.n)) fail("realloc lost contents", &nb);
                if (malloc_usable_size(q) < nb.n) fail("usable size too small after realloc", &nb);
                nb.id = next_id++;
                *b = nb;
                fill(b);
            } else if (kind < 25) { /* hand the block to another thread */
                blk_t *h = malloc(sizeof *h);
                *h = *b;
                blk_t *got = atomic_exchange(&exchange[rng(&seed) % XCHG], h);
                b->p = NULL;
                if (got) {
                    *b = *got;
                    free(got);
                    atomic_fetch_add(&moves, 1);
                }
            } else {
                free(b->p);
                b->p = NULL;
            }
        } else {
            size_t n = rand_size(&seed);
            b->id = next_id++;
            b->n = n ? n : 1;
            if (kind < 10) {
                size_t align = (size_t)1 << (4 + rng(&seed) % 18); /* 16 B .. 2 MiB */
                int how = (int)(rng(&seed) % 3);
                if (how == 0) b->p = memalign(align, n);
                else if (how == 1) b->p = aligned_alloc(align, n);
                else if (posix_memalign((void **)&b->p, align, n)) b->p = NULL;
                if (b->p && ((uintptr_t)b->p & (align - 1))) fail("misaligned", b);
                atomic_fetch_add(&align_checks, 1);
            } else if (kind < 25) {
                size_t cnt = 1 + rng(&seed) % 16;
                b->n = (n / cnt ? n / cnt : 1) * cnt;
                b->p = calloc(cnt, b->n / cnt);
                if (b->p)
                    for (size_t i = 0; i < b->n; i += (b->n > 8192 ? 61 : 1))
                        if (b->p[i]) { fail("calloc memory not zero", b); break; }
                atomic_fetch_add(&zero_checks, 1);
            } else {
                b->p = malloc(n);
            }
            if (!b->p) { fail("allocation returned NULL", b); continue; }
            if (((uintptr_t)b->p & 15)) fail("not 16-byte aligned", b);
            if (malloc_usable_size(b->p) < b->n) fail("usable size too small", b);
            fill(b);
        }
        if (check_often && op % 20000 == 0 && mallard_check()) {
            fprintf(stderr, "FAIL: invariant check at op %ld\n", op);
            atomic_fetch_add(&failures, 1);
        }
    }
    for (int i = 0; i < SLOTS; i++)
        if (slot[i].p) {
            if (!verify(&slot[i], slot[i].n)) fail("pattern corrupted at end", &slot[i]);
            free(slot[i].p);
        }
    free(slot);
    atomic_fetch_add(&total_ops, ops_per_thread);
    return NULL;
}

int main(int argc, char **argv) {
    int threads = argc > 1 ? atoi(argv[1]) : 4;
    ops_per_thread = argc > 2 ? atol(argv[2]) : 1000000;
    unsigned seed = argc > 3 ? (unsigned)atoi(argv[3]) : 1;
    check_often = threads == 1;

    /* edge cases first */
    void *z = malloc(0);
    if (!z || malloc_usable_size(z) < 1) { puts("FAIL malloc(0)"); return 1; }
    free(z);
    free(NULL);
    errno = 0;
    volatile size_t big = (size_t)-1;
    if (malloc(big) || errno != ENOMEM) { puts("FAIL malloc(SIZE_MAX)"); return 1; }
    if (calloc(big / 2, 4)) { puts("FAIL calloc overflow"); return 1; }
    void *a;
    if (posix_memalign(&a, 24, 8) != EINVAL) { puts("FAIL posix_memalign(24)"); return 1; }
    if (realloc(malloc(10), 0)) { puts("FAIL realloc(p,0)"); return 1; }

    pthread_t th[64];
    for (int i = 0; i < threads; i++) pthread_create(&th[i], NULL, worker, (void *)(uintptr_t)(seed * 1000 + i + 1));
    for (int i = 0; i < threads; i++) pthread_join(th[i], NULL);
    for (int i = 0; i < XCHG; i++) {
        blk_t *h = exchange[i];
        if (h) {
            if (!verify(h, h->n)) fail("pattern corrupted in exchange", h);
            free(h->p);
            free(h);
        }
    }
    long errs = mallard_check();
    printf("threads=%d ops=%ld cross-thread moves=%ld aligned=%ld calloc=%ld invariant-errors=%ld failures=%ld\n",
           threads, (long)total_ops, (long)moves, (long)align_checks, (long)zero_checks, errs, (long)failures);
    return (failures || errs) ? 1 : 0;
}
