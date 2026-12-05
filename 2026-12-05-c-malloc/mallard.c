/*
 * mallard - a drop-in malloc replacement for Linux/glibc, written from scratch.
 *
 *   gcc -O2 -fPIC -shared -o libmallard.so mallard.c -lpthread
 *   LD_PRELOAD=./libmallard.so python3 ...
 *
 * Layout
 *   Memory comes from the OS in 4 MiB segments aligned to 4 MiB, so the
 *   segment that owns any pointer is just `p & ~(4 MiB - 1)`.  A segment is
 *   64 spans of 64 KiB; span 0 holds the segment header (one page touched).
 *
 *   small  (<= 128 KiB)  48 size classes, 4 per power of two.  Each class
 *                        carves a run of 1..8 spans into equal blocks
 *                        (lazy bump pointer, then an intrusive free list).
 *   large  (<= 2 MiB)    a run of whole spans, first-fit from per-length
 *                        free-run buckets, coalesced with both neighbours.
 *   huge   (>  2 MiB)    its own 4 MiB-aligned mmap; realloc grows it with
 *                        mremap so the pages are moved, never copied. A few
 *                        freed mappings are cached for reuse.
 *
 *   Every thread has a cache of free blocks per size class, so the common
 *   malloc/free is a lock-free pop/push of a singly linked list.  Caches
 *   refill and flush half their capacity at a time under one global lock.
 *
 *   A byte map over the 47-bit address space (lazily-touched, 32 MiB of
 *   reserved address space) records which 4 MiB regions are ours, so free()
 *   of a pointer we never handed out (ld.so's bootstrap allocator) is safe.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define likely(x)   __builtin_expect(!!(x), 1)
#define unlikely(x) __builtin_expect(!!(x), 0)
#define EXPORT      __attribute__((visibility("default")))

#define SEG_SHIFT   22
#define SEG_SIZE    ((size_t)1 << SEG_SHIFT)
#define SEG_MASK    (SEG_SIZE - 1)
#define SPAN_SHIFT  16
#define SPAN_SIZE   ((size_t)1 << SPAN_SHIFT)
#define NSPANS      ((int)(SEG_SIZE >> SPAN_SHIFT)) /* 64 */
#define NCLASS      48
#define SMALL_MAX   ((size_t)128 << 10)
#define LARGE_MAX   ((size_t)2 << 20)
#define MAX_ALIGN   (SEG_SIZE / 2)
#define PAGE        ((size_t)4096)
#define VA_BITS     47
#define SEG_MAGIC   0x214452414c4c414dULL /* "MALLARD!" */

enum { SP_FREE = 1, SP_SMALL = 2, SP_LARGE = 3, SP_HEADER = 4 };
enum { SEG_SMALL = 1, SEG_HUGE = 2 };

typedef struct span {
    struct span *next, *prev; /* partial-run list or free-run bucket       */
    void *free;               /* small: free list of returned blocks       */
    uint32_t bsize;           /* small: block size                         */
    uint32_t cap, used, bump; /* small: blocks total / live / ever carved  */
    uint16_t nspans;          /* run length (head span; also tail if free) */
    uint8_t state;            /* SP_*                                      */
    uint8_t cls;              /* small: size class                         */
    uint8_t head;             /* index of the head span of this run        */
    uint8_t in_list;
    uint8_t dirty;            /* free run: 2 = freed this epoch, 1 = idle
                                 for a whole epoch (purge it), 0 = purged  */
} span_t;

typedef struct seg {
    uint64_t magic;
    uint32_t kind;
    uint32_t free_spans;
    size_t map_size; /* huge: bytes mapped                 */
    size_t user_off; /* huge: offset of the user pointer   */
    struct seg *next, *prev;
    span_t spans[NSPANS];
} seg_t;

_Static_assert(sizeof(seg_t) <= PAGE, "segment header must fit in one page");

/* ------------------------------------------------------------------ */
/* size classes: 16..128 step 16, then 4 classes per power of two      */

static inline size_t class_size(unsigned c) {
    if (c < 8) return (size_t)(c + 1) * 16;
    unsigned e = 7 + (c - 8) / 4, i = (c - 8) % 4;
    return ((size_t)1 << e) + (size_t)(i + 1) * ((size_t)1 << (e - 2));
}

static inline unsigned size_class(size_t n) {
    if (n <= 128) return n ? (unsigned)((n - 1) >> 4) : 0;
    size_t m = n - 1;
    unsigned e = 63 - (unsigned)__builtin_clzl(m);
    return 8 + (e - 7) * 4 + (unsigned)((m - ((size_t)1 << e)) >> (e - 2));
}

static inline unsigned class_spans(unsigned c) {
    size_t b = class_size(c);
    if (b <= 8192) return 1;
    size_t min_blocks = b <= 32768 ? 8 : 4;
    return (unsigned)((min_blocks * b + SPAN_SIZE - 1) / SPAN_SIZE);
}

/* thread-cache capacity per class, filled once (before any cache is used) */
static uint16_t g_cap[NCLASS];
#define tc_cap(c) ((unsigned)g_cap[c])

static void caps_init(void) {
    for (unsigned c = 0; c < NCLASS; c++) {
        size_t n = 65536 / class_size(c);
        g_cap[c] = (uint16_t)(n < 2 ? 2 : n > 64 ? 64 : n);
    }
}

/* ------------------------------------------------------------------ */
/* global state (protected by g_lock)                                  */

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static span_t *g_partial[NCLASS]; /* small runs that have free blocks */
static span_t *g_freeruns[NSPANS]; /* free span runs, bucketed by length */
static seg_t *g_segs;              /* small segments in use */
static uint8_t *volatile g_segmap; /* 1 byte per 4 MiB region: is it ours */

#define NSPARE 8                   /* empty segments kept for reuse */
static seg_t *g_spare[NSPARE];
static uint8_t g_spare_dirty[NSPARE];
static int g_nspare;
static size_t g_dirty_spans;       /* spans freed since the clock was read */
#define EPOCH_SPANS 256            /* read the clock every 16 MiB of frees */
#define EPOCH_NS 500000000LL       /* epochs are at least 0.5 s apart */
static long long g_last_epoch;

#define HCACHE 8                   /* freed huge mappings kept for reuse */
#define HCACHE_BYTES ((size_t)64 << 20)
static seg_t *g_hcache[HCACHE];
static uint8_t g_hcache_age[HCACHE];
static size_t g_hcache_bytes;

static struct {
    size_t purges, purged_spans, hcache_hits;
    size_t segs_mapped, segs_unmapped, seg_peak, seg_live;
    size_t huge_allocs, huge_live_bytes, huge_peak_bytes, mremaps;
    size_t refills, flushes, large_allocs;
} g_stat;

static pthread_once_t g_key_once = PTHREAD_ONCE_INIT;
static pthread_key_t g_key;

typedef struct {
    void *head[NCLASS];
    uint16_t cnt[NCLASS];
    int state; /* 0 = new, 1 = live, 2 = thread exiting (bypass cache) */
} tcache_t;

static __thread tcache_t tc __attribute__((tls_model("initial-exec")));

static inline void lock(void) { pthread_mutex_lock(&g_lock); }
static inline void unlock(void) { pthread_mutex_unlock(&g_lock); }

static void fatal(const char *msg) {
    ssize_t r = write(2, "mallard: ", 9);
    r = write(2, msg, strlen(msg));
    r = write(2, "\n", 1);
    (void)r;
    abort();
}

/* ------------------------------------------------------------------ */
/* OS memory                                                           */

static void *os_map_aligned(size_t size, size_t align) {
    size_t total = size + align;
    char *p = mmap(NULL, total, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (p == MAP_FAILED) return NULL;
    uintptr_t a = ((uintptr_t)p + align - 1) & ~(uintptr_t)(align - 1);
    size_t pre = a - (uintptr_t)p, post = total - pre - size;
    if (pre) munmap(p, pre);
    if (post) munmap((char *)a + size, post);
    return (void *)a;
}

static int segmap_init(void) { /* locked */
    if (g_segmap) return 1;
    void *m = mmap(NULL, (size_t)1 << (VA_BITS - SEG_SHIFT), PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (m == MAP_FAILED) return 0;
    g_segmap = m;
    return 1;
}

static inline int is_ours(uintptr_t seg) {
    uint8_t *m = g_segmap;
    return m && (seg >> VA_BITS) == 0 && m[seg >> SEG_SHIFT];
}

static inline void segmap_set(void *seg, uint8_t v) { g_segmap[(uintptr_t)seg >> SEG_SHIFT] = v; }

/* ------------------------------------------------------------------ */
/* intrusive doubly linked lists of spans                              */

static inline void list_push(span_t **head, span_t *s) {
    s->prev = NULL;
    s->next = *head;
    if (*head) (*head)->prev = s;
    *head = s;
    s->in_list = 1;
}

static inline void list_remove(span_t **head, span_t *s) {
    if (s->prev) s->prev->next = s->next; else *head = s->next;
    if (s->next) s->next->prev = s->prev;
    s->next = s->prev = NULL;
    s->in_list = 0;
}

static inline seg_t *seg_of(const void *p) { return (seg_t *)((uintptr_t)p & ~(uintptr_t)SEG_MASK); }
static inline int span_index(seg_t *s, span_t *h) { return (int)(h - s->spans); }
static inline char *span_addr(seg_t *s, int i) { return (char *)s + ((size_t)i << SPAN_SHIFT); }

/* ------------------------------------------------------------------ */
/* span runs (locked)                                                  */

static void freerun_insert(seg_t *s, int i, int n, int dirty) {
    span_t *h = &s->spans[i], *t = &s->spans[i + n - 1];
    h->dirty = (uint8_t)dirty;
    h->state = t->state = SP_FREE;
    h->head = t->head = (uint8_t)i;
    h->nspans = t->nspans = (uint16_t)n;
    list_push(&g_freeruns[n], h);
}

static void seg_init_small(seg_t *s, int dirty) {
    memset(s, 0, sizeof *s);
    s->magic = SEG_MAGIC;
    s->kind = SEG_SMALL;
    s->spans[0].state = SP_HEADER;
    s->spans[0].nspans = 1;
    freerun_insert(s, 1, NSPANS - 1, dirty);
    s->free_spans = NSPANS - 1;
    s->next = g_segs;
    s->prev = NULL;
    if (g_segs) g_segs->prev = s;
    g_segs = s;
    if (++g_stat.seg_live > g_stat.seg_peak) g_stat.seg_peak = g_stat.seg_live;
}

static int seg_grow(void) {
    seg_t *s = NULL;
    int dirty = 0;
    if (g_nspare) {
        g_nspare--;
        s = g_spare[g_nspare];
        dirty = g_spare_dirty[g_nspare] ? 2 : 0;
    } else {
        if (!segmap_init()) return 0;
        s = os_map_aligned(SEG_SIZE, SEG_SIZE);
        if (!s) return 0;
        segmap_set(s, 1);
        g_stat.segs_mapped++;
    }
    seg_init_small(s, dirty);
    return 1;
}

/* Find a run of n spans; returns the segment and writes the head index. */
static seg_t *run_alloc(int n, int *out) {
    for (int attempt = 0; attempt < 2; attempt++) {
        for (int b = n; b < NSPANS; b++) {
            span_t *h = g_freeruns[b];
            if (!h) continue;
            seg_t *s = seg_of(h);
            int i = span_index(s, h);
            list_remove(&g_freeruns[b], h);
            if (b > n) freerun_insert(s, i + n, b - n, h->dirty);
            s->free_spans -= (uint32_t)n;
            for (int k = i; k < i + n; k++) s->spans[k].head = (uint8_t)i;
            h->nspans = (uint16_t)n;
            *out = i;
            return s;
        }
        if (!seg_grow()) return NULL;
    }
    return NULL;
}

static void seg_release(seg_t *s) {
    if (s->prev) s->prev->next = s->next; else g_segs = s->next;
    if (s->next) s->next->prev = s->prev;
    g_stat.seg_live--;
    if (g_nspare < NSPARE) {
        g_spare_dirty[g_nspare] = 1;
        g_spare[g_nspare++] = s;
        return;
    }
    segmap_set(s, 0);
    g_stat.segs_unmapped++;
    munmap(s, SEG_SIZE);
}

/* End of an epoch (checked every 16 MiB of freed spans, at most one epoch per
 * 0.5 s).  Memory that has sat free for a whole epoch without being reused
 * goes back to the kernel: free runs
 * are madvise'd (they stay mapped and fault back in as zero pages) and idle
 * cached huge mappings are unmapped.  Memory freed during this epoch is left
 * alone, so a program that frees and reallocates never pays page faults. */
static void epoch(void) {
    for (int b = 1; b < NSPANS; b++)
        for (span_t *h = g_freeruns[b]; h; h = h->next) {
            if (h->dirty == 2) {
                h->dirty = 1;
            } else if (h->dirty == 1) {
                h->dirty = 0;
                seg_t *s = seg_of(h);
                madvise(span_addr(s, span_index(s, h)), (size_t)b << SPAN_SHIFT, MADV_DONTNEED);
                g_stat.purged_spans += (size_t)b;
            }
        }
    /* keep one empty segment (purged), unmap the others */
    while (g_nspare > 1) {
        seg_t *x = g_spare[--g_nspare];
        segmap_set(x, 0);
        g_stat.segs_unmapped++;
        munmap(x, SEG_SIZE);
    }
    if (g_nspare && g_spare_dirty[0]) {
        madvise(span_addr(g_spare[0], 1), SEG_SIZE - SPAN_SIZE, MADV_DONTNEED);
        g_spare_dirty[0] = 0;
    }
    for (int k = 0; k < HCACHE; k++) {
        seg_t *h = g_hcache[k];
        if (!h) continue;
        if (g_hcache_age[k]++ == 0) continue;
        g_hcache[k] = NULL;
        g_hcache_bytes -= h->map_size;
        segmap_set(h, 0);
        munmap(h, h->map_size);
    }
    g_stat.purges++;
}

static long long now_ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC_COARSE, &t);
    return (long long)t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void run_free(seg_t *s, int i) {
    int n = s->spans[i].nspans;
    s->free_spans += (uint32_t)n;
    g_dirty_spans += (size_t)n;
    if (i + n < NSPANS && s->spans[i + n].state == SP_FREE) {
        span_t *r = &s->spans[i + n];
        n += r->nspans;
        list_remove(&g_freeruns[r->nspans], r);
    }
    if (s->spans[i - 1].state == SP_FREE) {
        int hi = s->spans[i - 1].head;
        span_t *l = &s->spans[hi];
        n += l->nspans;
        list_remove(&g_freeruns[l->nspans], l);
        i = hi;
    }
    if (n == NSPANS - 1) {
        seg_release(s);
    } else {
        freerun_insert(s, i, n, 2);
    }
    if (g_dirty_spans > EPOCH_SPANS) {
        g_dirty_spans = 0;
        long long t = now_ns();
        if (t - g_last_epoch >= EPOCH_NS) {
            g_last_epoch = t;
            epoch();
        }
    }
}

/* ------------------------------------------------------------------ */
/* small blocks (locked)                                               */

static span_t *small_run_new(unsigned c) {
    int n = (int)class_spans(c), i;
    seg_t *s = run_alloc(n, &i);
    if (!s) return NULL;
    for (int k = i; k < i + n; k++) s->spans[k].state = SP_SMALL;
    span_t *h = &s->spans[i];
    h->cls = (uint8_t)c;
    h->bsize = (uint32_t)class_size(c);
    h->cap = (uint32_t)(((size_t)n << SPAN_SHIFT) / h->bsize);
    h->used = h->bump = 0;
    h->free = NULL;
    list_push(&g_partial[c], h);
    return h;
}

/* Take up to `want` blocks of class c as a linked chain; returns count. */
static unsigned take_blocks(unsigned c, unsigned want, void **chain) {
    unsigned got = 0;
    void *head = NULL;
    while (got < want) {
        span_t *h = g_partial[c];
        if (!h && !(h = small_run_new(c))) break;
        seg_t *s = seg_of(h);
        while (got < want && h->free) {
            void *b = h->free;
            h->free = *(void **)b;
            *(void **)b = head;
            head = b;
            got++;
            h->used++;
        }
        if (got < want && h->bump < h->cap) {
            char *base = span_addr(s, span_index(s, h));
            while (got < want && h->bump < h->cap) {
                void *b = base + (size_t)h->bump++ * h->bsize;
                *(void **)b = head;
                head = b;
                got++;
                h->used++;
            }
        }
        if (!h->free && h->bump == h->cap) list_remove(&g_partial[c], h);
    }
    *chain = head;
    return got;
}

static inline span_t *run_of(seg_t *s, const void *p) {
    int idx = (int)(((uintptr_t)p - (uintptr_t)s) >> SPAN_SHIFT);
    return &s->spans[s->spans[idx].head];
}

static void give_block(void *b) {
    seg_t *s = seg_of(b);
    span_t *h = run_of(s, b);
    *(void **)b = h->free;
    h->free = b;
    h->used--;
    unsigned c = h->cls;
    if (!h->in_list) list_push(&g_partial[c], h);
    /* keep the last partial run of a class to avoid map/unmap ping-pong */
    if (h->used == 0 && (g_partial[c] != h || h->next)) {
        list_remove(&g_partial[c], h);
        run_free(s, span_index(s, h));
    }
}

/* ------------------------------------------------------------------ */
/* thread cache                                                        */

static void tc_flush_all(tcache_t *t) {
    lock();
    for (unsigned c = 0; c < NCLASS; c++) {
        void *b = t->head[c];
        while (b) {
            void *nx = *(void **)b;
            give_block(b);
            b = nx;
        }
        t->head[c] = NULL;
        t->cnt[c] = 0;
    }
    unlock();
}

static void tc_destructor(void *arg) {
    (void)arg;
    tc.state = 2;
    tc_flush_all(&tc);
}

static void make_key(void) {
    caps_init();
    pthread_key_create(&g_key, tc_destructor);
}

static void tc_init(void) {
    tc.state = 1;                 /* set first: setspecific may call malloc */
    pthread_once(&g_key_once, make_key);
    pthread_setspecific(g_key, &tc);
}

static __attribute__((noinline)) void *small_slow(unsigned c) {
    if (tc.state == 0) tc_init();
    void *chain;
    unsigned want = tc.state == 1 ? tc_cap(c) / 2 : 1;
    lock();
    unsigned got = take_blocks(c, want, &chain);
    g_stat.refills++;
    unlock();
    if (!got) {
        errno = ENOMEM;
        return NULL;
    }
    void *p = chain;
    if (tc.state == 1) {
        tc.head[c] = *(void **)p;
        tc.cnt[c] = (uint16_t)(got - 1);
    }
    return p;
}

static __attribute__((noinline)) void tc_overflow(unsigned c) {
    /* keep the most recently freed half (hot in cache), return the rest */
    unsigned keep = tc_cap(c) / 2;
    void *b = tc.head[c];
    for (unsigned k = 1; k < keep; k++) b = *(void **)b;
    void *rest = *(void **)b;
    *(void **)b = NULL;
    tc.cnt[c] = (uint16_t)keep;
    lock();
    while (rest) {
        void *nx = *(void **)rest;
        give_block(rest);
        rest = nx;
    }
    g_stat.flushes++;
    unlock();
}

static void free_small_slow(void *p) {
    if (tc.state == 0) tc_init();
    if (tc.state == 2) {
        lock();
        give_block(p);
        unlock();
        return;
    }
    seg_t *s = seg_of(p);
    unsigned c = run_of(s, p)->cls;
    *(void **)p = tc.head[c];
    tc.head[c] = p;
    if (++tc.cnt[c] > tc_cap(c)) tc_overflow(c);
}

/* ------------------------------------------------------------------ */
/* large runs and huge mappings                                        */

static void *alloc_big(size_t n, size_t align, int *fresh) {
    if (n == 0) n = 1;
    *fresh = 0;
    if (n <= LARGE_MAX && align <= SPAN_SIZE) {
        int spans = (int)((n + SPAN_SIZE - 1) >> SPAN_SHIFT), i;
        if (spans == 0) spans = 1;
        lock();
        seg_t *s = run_alloc(spans, &i);
        if (s) {
            for (int k = i; k < i + spans; k++) s->spans[k].state = SP_LARGE;
            g_stat.large_allocs++;
        }
        unlock();
        if (!s) goto oom;
        return span_addr(s, i);
    }
    if (align > MAX_ALIGN || n > ((size_t)1 << 46)) goto oom;
    size_t off = align > PAGE ? align : PAGE;
    size_t map = (off + n + PAGE - 1) & ~(PAGE - 1);
    lock();
    int ok = segmap_init();
    /* best fit from the cache of freed mappings; trim any excess */
    int best = -1;
    if (off == PAGE)
        for (int k = 0; k < HCACHE; k++)
            if (g_hcache[k] && g_hcache[k]->map_size >= map &&
                (best < 0 || g_hcache[k]->map_size < g_hcache[best]->map_size))
                best = k;
    seg_t *s = NULL;
    if (best >= 0) {
        s = g_hcache[best];
        g_hcache[best] = NULL;
        g_hcache_bytes -= s->map_size;
        g_stat.hcache_hits++;
    }
    unlock();
    if (!ok) goto oom;
    if (s) {
        if (s->map_size > map) munmap((char *)s + map, s->map_size - map);
        s->map_size = map;
        lock();
        g_stat.huge_live_bytes += map;
        if (g_stat.huge_live_bytes > g_stat.huge_peak_bytes) g_stat.huge_peak_bytes = g_stat.huge_live_bytes;
        unlock();
        return (char *)s + off;
    }
    s = os_map_aligned(map, SEG_SIZE);
    if (!s) goto oom;
    *fresh = 1;
    s->magic = SEG_MAGIC;
    s->kind = SEG_HUGE;
    s->map_size = map;
    s->user_off = off;
    lock();
    segmap_set(s, 1);
    g_stat.huge_allocs++;
    g_stat.huge_live_bytes += map;
    if (g_stat.huge_live_bytes > g_stat.huge_peak_bytes) g_stat.huge_peak_bytes = g_stat.huge_live_bytes;
    unlock();
    return (char *)s + off;
oom:
    errno = ENOMEM;
    return NULL;
}

static void free_huge(seg_t *s) {
    lock();
    g_stat.huge_live_bytes -= s->map_size;
    if (s->user_off == PAGE && g_hcache_bytes + s->map_size <= HCACHE_BYTES)
        for (int k = 0; k < HCACHE; k++)
            if (!g_hcache[k]) {
                g_hcache[k] = s;
                g_hcache_age[k] = 0;
                g_hcache_bytes += s->map_size;
                unlock();
                return;
            }
    segmap_set(s, 0);
    unlock();
    munmap(s, s->map_size);
}

/* Grow or shrink a huge mapping in place (or move its pages); NULL if not. */
static void *huge_resize(seg_t *s, size_t n) {
    size_t off = s->user_off, old = s->map_size;
    if (n > ((size_t)1 << 46)) return NULL;
    size_t map = (off + n + PAGE - 1) & ~(PAGE - 1);
    if (map == old) return (char *)s + off;
    if (map < old) {
        munmap((char *)s + map, old - map);
    } else if (mremap(s, old, map, 0) == MAP_FAILED) {
        /* reserve an aligned destination, then let the kernel move the pages */
        void *dst = os_map_aligned(map, SEG_SIZE);
        if (!dst) return NULL;
        void *r = mremap(s, old, map, MREMAP_MAYMOVE | MREMAP_FIXED, dst);
        if (r == MAP_FAILED) {
            munmap(dst, map);
            return NULL;
        }
        lock();
        segmap_set(s, 0);
        segmap_set(dst, 1);
        g_stat.mremaps++;
        unlock();
        s = dst;
    }
    lock();
    g_stat.huge_live_bytes += map - old;
    if (g_stat.huge_live_bytes > g_stat.huge_peak_bytes) g_stat.huge_peak_bytes = g_stat.huge_live_bytes;
    unlock();
    s->map_size = map;
    return (char *)s + off;
}

/* ------------------------------------------------------------------ */
/* public API                                                          */

EXPORT void *malloc(size_t n) {
    if (likely(n <= SMALL_MAX)) {
        unsigned c = size_class(n);
        void *p = tc.head[c];
        if (likely(p)) {
            tc.head[c] = *(void **)p;
            tc.cnt[c]--;
            return p;
        }
        return small_slow(c);
    }
    int fresh;
    return alloc_big(n, 0, &fresh);
}

EXPORT void free(void *p) {
    if (unlikely(!p)) return;
    seg_t *s = seg_of(p);
    if (unlikely(!is_ours((uintptr_t)s))) return; /* not ours (ld.so bootstrap) */
    if (unlikely(s->kind != SEG_SMALL)) {
        free_huge(s);
        return;
    }
    span_t *h = run_of(s, p);
    if (likely(h->state == SP_SMALL)) {
        unsigned c = h->cls;
        if (likely(tc.state == 1 && tc.cnt[c] < tc_cap(c))) {
            *(void **)p = tc.head[c];
            tc.head[c] = p;
            tc.cnt[c]++;
            return;
        }
        free_small_slow(p);
        return;
    }
    if (h->state == SP_LARGE) {
        lock();
        run_free(s, span_index(s, h));
        unlock();
        return;
    }
    fatal("free(): invalid pointer");
}

EXPORT size_t malloc_usable_size(void *p) {
    if (!p) return 0;
    seg_t *s = seg_of(p);
    if (!is_ours((uintptr_t)s)) return 0;
    if (s->kind == SEG_HUGE) return (size_t)((char *)s + s->map_size - (char *)p);
    span_t *h = run_of(s, p);
    char *base = span_addr(s, span_index(s, h));
    if (h->state == SP_SMALL) {
        size_t off = (size_t)((char *)p - base);
        return h->bsize - off % h->bsize;
    }
    return (size_t)(base + ((size_t)h->nspans << SPAN_SHIFT) - (char *)p);
}

EXPORT void *calloc(size_t a, size_t b) {
    size_t n;
    if (__builtin_mul_overflow(a, b, &n)) {
        errno = ENOMEM;
        return NULL;
    }
    if (n <= SMALL_MAX) {
        void *p = malloc(n);
        if (p) memset(p, 0, n);
        return p;
    }
    int fresh;
    void *p = alloc_big(n, 0, &fresh);
    if (p && !fresh) memset(p, 0, n); /* new mappings are already zero pages */
    return p;
}

EXPORT void *realloc(void *p, size_t n) {
    if (!p) return malloc(n);
    if (n == 0) {
        free(p);
        return NULL;
    }
    seg_t *s = seg_of(p);
    if (!is_ours((uintptr_t)s)) fatal("realloc(): pointer not from this allocator");
    size_t old = malloc_usable_size(p);
    if (s->kind == SEG_HUGE && n > LARGE_MAX) {
        void *q = huge_resize(s, n);
        if (q) return q;
    } else if (n <= old && n >= old / 2) {
        return p;
    }
    void *q = malloc(n);
    if (!q) return NULL;
    memcpy(q, p, n < old ? n : old);
    free(p);
    return q;
}

EXPORT void *reallocarray(void *p, size_t a, size_t b) {
    size_t n;
    if (__builtin_mul_overflow(a, b, &n)) {
        errno = ENOMEM;
        return NULL;
    }
    return realloc(p, n);
}

EXPORT void *memalign(size_t align, size_t n) {
    if (align <= 16) return malloc(n);
    if (align & (align - 1)) { /* glibc rounds odd alignments up */
        align = (size_t)1 << (64 - __builtin_clzl(align));
    }
    if (align > MAX_ALIGN) {
        errno = EINVAL;
        return NULL;
    }
    if (align <= SPAN_SIZE) {
        /* power-of-two classes up to 64 KiB are naturally aligned to their size */
        size_t m = n > align ? n : align;
        if (m <= SPAN_SIZE) {
            size_t pw = m <= 16 ? 16 : (size_t)1 << (64 - __builtin_clzl(m - 1));
            return malloc(pw);
        }
    }
    int fresh;
    return alloc_big(n, align, &fresh); /* span runs are 64 KiB aligned */
}

EXPORT int posix_memalign(void **out, size_t align, size_t n) {
    if (align < sizeof(void *) || (align & (align - 1))) return EINVAL;
    if (align > MAX_ALIGN) return ENOMEM;
    int saved = errno;
    void *p = memalign(align, n);
    if (!p) return ENOMEM;
    errno = saved;
    *out = p;
    return 0;
}

EXPORT void *aligned_alloc(size_t align, size_t n) {
    if (align == 0 || (align & (align - 1))) {
        errno = EINVAL;
        return NULL;
    }
    return memalign(align, n);
}

EXPORT void *valloc(size_t n) { return memalign(PAGE, n); }

EXPORT void *pvalloc(size_t n) { return memalign(PAGE, (n + PAGE - 1) & ~(PAGE - 1)); }

/* ------------------------------------------------------------------ */
/* introspection                                                       */

#define CHECK(cond, ...)                                       \
    do {                                                       \
        if (!(cond)) {                                         \
            if (errors++ < 10) {                               \
                fprintf(stderr, "mallard_check: " __VA_ARGS__); \
                fputc('\n', stderr);                           \
            }                                                  \
        }                                                      \
    } while (0)

/* Walk every segment and verify all allocator invariants. Returns #errors. */
EXPORT long mallard_check(void) {
    long errors = 0;
    lock();
    for (seg_t *s = g_segs; s; s = s->next) {
        CHECK(s->magic == SEG_MAGIC && s->kind == SEG_SMALL, "bad segment header %p", (void *)s);
        CHECK(is_ours((uintptr_t)s), "segment %p missing from segment map", (void *)s);
        uint32_t free_spans = 0;
        int i = 1;
        while (i < NSPANS) {
            span_t *h = &s->spans[i];
            int n = h->nspans;
            if (n < 1 || i + n > NSPANS) {
                CHECK(0, "seg %p span %d: bad run length %d", (void *)s, i, n);
                break;
            }
            if (h->state == SP_FREE) {
                span_t *t = &s->spans[i + n - 1];
                CHECK(t->state == SP_FREE && t->head == i && t->nspans == n, "free run %d tail mismatch", i);
                CHECK(h->in_list, "free run %d not in its bucket", i);
                int found = 0;
                for (span_t *x = g_freeruns[n]; x; x = x->next) found |= x == h;
                CHECK(found, "free run %d (len %d) missing from bucket", i, n);
                if (i + n < NSPANS) CHECK(s->spans[i + n].state != SP_FREE, "free run %d not coalesced right", i);
                free_spans += (uint32_t)n;
            } else if (h->state == SP_SMALL || h->state == SP_LARGE) {
                for (int k = i; k < i + n; k++)
                    CHECK(s->spans[k].state == h->state && s->spans[k].head == i, "run %d span %d mismarked", i, k);
                if (h->state == SP_SMALL) {
                    CHECK(h->cls < NCLASS && h->bsize == class_size(h->cls), "run %d bad class", i);
                    CHECK(n == (int)class_spans(h->cls), "run %d wrong span count", i);
                    CHECK(h->bump <= h->cap, "run %d bump past capacity", i);
                    static uint8_t seen[4096 / 8];
                    memset(seen, 0, sizeof seen);
                    uint32_t fl = 0;
                    char *base = span_addr(s, i);
                    for (void *b = h->free; b && fl <= h->cap; b = *(void **)b, fl++) {
                        size_t off = (size_t)((char *)b - base);
                        size_t idx = off / h->bsize;
                        if (off % h->bsize || idx >= h->bump) {
                            CHECK(0, "run %d free list has bad block %p", i, b);
                            break;
                        }
                        CHECK(!(seen[idx / 8] & (1u << (idx % 8))), "run %d block %zu freed twice", i, idx);
                        seen[idx / 8] |= (uint8_t)(1u << (idx % 8));
                    }
                    CHECK(h->used + fl == h->bump, "run %d: used %u + free %u != carved %u", i, h->used, fl, h->bump);
                    int has_room = h->free || h->bump < h->cap;
                    CHECK(has_room == h->in_list, "run %d partial-list membership wrong", i);
                }
            } else {
                CHECK(0, "seg %p span %d: bad state %d", (void *)s, i, h->state);
                break;
            }
            i += n;
        }
        CHECK(free_spans == s->free_spans, "seg %p free span count %u != %u", (void *)s, free_spans, s->free_spans);
        CHECK(free_spans < NSPANS - 1, "empty segment %p not released", (void *)s);
    }
    for (int b = 1; b < NSPANS; b++)
        for (span_t *x = g_freeruns[b]; x; x = x->next)
            CHECK(x->state == SP_FREE && x->nspans == b, "bucket %d holds a bad run", b);
    for (unsigned c = 0; c < NCLASS; c++)
        for (span_t *x = g_partial[c]; x; x = x->next)
            CHECK(x->state == SP_SMALL && x->cls == c, "partial list %u holds a bad run", c);
    unlock();
    return errors;
}

EXPORT void mallard_stats(FILE *f) {
    lock();
    size_t used_small = 0, carved = 0, large = 0;
    for (seg_t *s = g_segs; s; s = s->next) {
        for (int i = 1; i < NSPANS; i += s->spans[i].nspans) {
            span_t *h = &s->spans[i];
            if (h->state == SP_SMALL) {
                used_small += (size_t)h->used * h->bsize;
                carved += (size_t)h->bump * h->bsize;
            } else if (h->state == SP_LARGE) {
                large += (size_t)h->nspans << SPAN_SHIFT;
            }
        }
    }
    fprintf(f,
            "mallard: segments live %zu (peak %zu, mapped %zu, unmapped %zu)\n"
            "mallard: small blocks in use %.1f KiB of %.1f KiB carved; large runs %.1f KiB\n"
            "mallard: huge allocs %zu (cache hits %zu, live %.1f KiB, peak %.1f KiB, page-moving reallocs %zu)\n"
            "mallard: cache refills %zu, flushes %zu, large allocs %zu, purges %zu (%.1f MiB)\n",
            g_stat.seg_live, g_stat.seg_peak, g_stat.segs_mapped, g_stat.segs_unmapped,
            used_small / 1024.0, carved / 1024.0, large / 1024.0, g_stat.huge_allocs,
            g_stat.hcache_hits, g_stat.huge_live_bytes / 1024.0, g_stat.huge_peak_bytes / 1024.0, g_stat.mremaps,
            g_stat.refills, g_stat.flushes, g_stat.large_allocs, g_stat.purges,
            g_stat.purged_spans / 16.0);
    unlock();
}

/* ------------------------------------------------------------------ */
/* fork safety and exit report                                         */

static void at_prepare(void) { lock(); }
static void at_parent(void) { unlock(); }
static void at_child(void) { pthread_mutex_init(&g_lock, NULL); }

__attribute__((constructor)) static void mallard_init(void) {
    pthread_atfork(at_prepare, at_parent, at_child);
}

__attribute__((destructor)) static void mallard_fini(void) {
    const char *e = getenv("MALLARD_STATS");
    if (e && *e && *e != '0') mallard_stats(stderr);
}
