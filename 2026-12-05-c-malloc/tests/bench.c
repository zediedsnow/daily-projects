/*
 * Allocator micro-benchmarks.  Built against plain libc; run it as-is for
 * glibc's ptmalloc and with LD_PRELOAD=./libmallard.so for mallard.
 *
 *   bench <workload>      workloads: churn threads xthread strings large
 *
 * Prints "<workload> <Mops/s> <peak RSS MiB>".
 */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}

static long peak_rss_kib(void) {
    FILE *f = fopen("/proc/self/status", "r");
    char line[256];
    long v = 0;
    while (f && fgets(line, sizeof line, f))
        if (!strncmp(line, "VmHWM:", 6)) v = atol(line + 6);
    if (f) fclose(f);
    return v;
}

static inline uint64_t rng(uint64_t *s) {
    *s ^= *s << 13;
    *s ^= *s >> 7;
    *s ^= *s << 17;
    return *s;
}

/* sizes skewed small like real programs: 50% <= 64 B, 90% <= 512 B */
static inline size_t real_size(uint64_t *s) {
    unsigned r = rng(s) % 100;
    if (r < 50) return 8 + rng(s) % 57;
    if (r < 90) return 64 + rng(s) % 449;
    if (r < 99) return 512 + rng(s) % 3585;
    return 4096 + rng(s) % 28673;
}

typedef struct { long ops; uint64_t seed; } churn_arg;

static void *churn(void *a) {
    churn_arg *ca = a;
    enum { SLOTS = 20000 };
    void **slot = calloc(SLOTS, sizeof *slot);
    uint64_t s = ca->seed;
    for (long i = 0; i < ca->ops; i++) {
        unsigned k = (unsigned)(rng(&s) % SLOTS);
        if (slot[k]) {
            free(slot[k]);
            slot[k] = NULL;
        } else {
            size_t n = real_size(&s);
            char *p = malloc(n);
            p[0] = (char)i; /* touch it */
            slot[k] = p;
        }
    }
    for (int k = 0; k < SLOTS; k++) free(slot[k]);
    free(slot);
    return NULL;
}

/* producer/consumer: every block is freed by a different thread */
#define QN 4096
static _Atomic(void *) ring[QN];
static atomic_long head_, tail_;

static void *producer(void *a) {
    long n = *(long *)a;
    uint64_t s = 99;
    for (long i = 0; i < n; i++) {
        void *p = malloc(16 + rng(&s) % 240);
        while (atomic_load_explicit(&head_, memory_order_acquire) - atomic_load_explicit(&tail_, memory_order_acquire) >= QN) ;
        long h = atomic_load_explicit(&head_, memory_order_relaxed);
        atomic_store_explicit(&ring[h % QN], p, memory_order_relaxed);
        atomic_store_explicit(&head_, h + 1, memory_order_release);
    }
    return NULL;
}

static void *consumer(void *a) {
    long n = *(long *)a;
    for (long i = 0; i < n; i++) {
        while (atomic_load_explicit(&tail_, memory_order_acquire) >= atomic_load_explicit(&head_, memory_order_acquire)) ;
        long t = atomic_load_explicit(&tail_, memory_order_relaxed);
        free(atomic_load_explicit(&ring[t % QN], memory_order_relaxed));
        atomic_store_explicit(&tail_, t + 1, memory_order_release);
    }
    return NULL;
}

int main(int argc, char **argv) {
    const char *w = argc > 1 ? argv[1] : "churn";
    double t0 = now(), ops = 0;
    if (!strcmp(w, "churn")) {
        churn_arg a = {30000000, 7};
        churn(&a);
        ops = a.ops;
    } else if (!strcmp(w, "threads")) {
        pthread_t th[2];
        churn_arg a[2] = {{15000000, 11}, {15000000, 13}};
        for (int i = 0; i < 2; i++) pthread_create(&th[i], NULL, churn, &a[i]);
        for (int i = 0; i < 2; i++) pthread_join(th[i], NULL);
        ops = 30000000;
    } else if (!strcmp(w, "xthread")) {
        long n = 10000000;
        pthread_t p, c;
        pthread_create(&p, NULL, producer, &n);
        pthread_create(&c, NULL, consumer, &n);
        pthread_join(p, NULL);
        pthread_join(c, NULL);
        ops = 2.0 * n;
    } else if (!strcmp(w, "strings")) {
        /* grow 200k strings one append at a time, the way string builders do */
        enum { N = 200000 };
        char **v = calloc(N, sizeof *v);
        size_t *len = calloc(N, sizeof *len);
        uint64_t s = 5;
        for (int round = 0; round < 60; round++)
            for (int i = 0; i < N; i++) {
                size_t add = 1 + rng(&s) % 8;
                v[i] = realloc(v[i], len[i] + add + 1);
                memset(v[i] + len[i], 'a' + round % 26, add);
                len[i] += add;
                v[i][len[i]] = 0;
                ops++;
            }
        /* plus one big buffer doubled up to 512 MiB */
        size_t cap = 4096;
        char *big = malloc(cap);
        for (int i = 0; i < 17; i++) {
            cap *= 2;
            big = realloc(big, cap);
            big[cap - 1] = 1;
            ops++;
        }
        free(big);
        for (int i = 0; i < N; i++) free(v[i]);
        free(v);
        free(len);
    } else if (!strcmp(w, "large")) {
        enum { SLOTS = 64 };
        void *slot[SLOTS] = {0};
        uint64_t s = 3;
        for (long i = 0; i < 400000; i++) {
            unsigned k = (unsigned)(rng(&s) % SLOTS);
            free(slot[k]);
            size_t n = 65536 + rng(&s) % (2 << 20);
            char *p = malloc(n);
            for (size_t o = 0; o < n; o += 65536) p[o] = 1; /* touch a page per 64K */
            slot[k] = p;
            ops++;
        }
        for (int k = 0; k < SLOTS; k++) free(slot[k]);
    } else {
        fprintf(stderr, "unknown workload %s\n", w);
        return 2;
    }
    double dt = now() - t0;
    printf("%-8s %8.2f Mops/s %7.1f MiB peak RSS  (%.2f s)\n", w, ops / dt / 1e6, peak_rss_kib() / 1024.0, dt);
    return 0;
}
