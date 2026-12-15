// Tiny freestanding runtime for the demos: WASI imports, output helpers and
// a bump allocator. Built with clang --target=wasm32 -nostdlib, no libc.
#pragma once
#include <stdint.h>
#include <stddef.h>

#define WASI(name) __attribute__((import_module("wasi_snapshot_preview1"), import_name(#name)))

typedef struct { const void *buf; uint32_t len; } ciovec;
WASI(fd_write) int32_t fd_write(int32_t fd, const ciovec *iovs, int32_t n, uint32_t *written);
WASI(proc_exit) _Noreturn void proc_exit(int32_t code);
WASI(args_sizes_get) int32_t args_sizes_get(uint32_t *argc, uint32_t *size);
WASI(args_get) int32_t args_get(char **argv, char *buf);

static char out_buf[1 << 14];
static uint32_t out_len;

static void flush(void) {
    ciovec v = {out_buf, out_len};
    uint32_t w;
    if (out_len) fd_write(1, &v, 1, &w);
    out_len = 0;
}
static void putch(char c) {
    if (out_len == sizeof out_buf) flush();
    out_buf[out_len++] = c;
}
static void puts_(const char *s) { while (*s) putch(*s++); }
static void putu(uint64_t v) {
    char t[24];
    int n = 0;
    do { t[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) putch(t[--n]);
}
static void puti(int64_t v) {
    if (v < 0) { putch('-'); putu((uint64_t)(-(v + 1)) + 1); } else putu(v);
}
static void puthex(uint32_t v, int digits) {
    for (int i = digits - 1; i >= 0; i--) putch("0123456789abcdef"[(v >> (4 * i)) & 15]);
}
// fixed-point decimal with `prec` digits, rounded half away from zero
static void putf(double x, int prec) {
    if (x < 0) { putch('-'); x = -x; }
    double scale = 1;
    for (int i = 0; i < prec; i++) scale *= 10;
    uint64_t v = (uint64_t)(x * scale + 0.5);
    uint64_t s = (uint64_t)scale;
    putu(v / s);
    if (prec) {
        putch('.');
        uint64_t f = v % s;
        for (uint64_t d = s / 10; d; d /= 10) { putch('0' + f / d); f %= d; }
    }
}

// bump allocator on top of memory.grow
extern unsigned char __heap_base;
static uintptr_t heap_top;
static void *alloc(size_t n) {
    if (!heap_top) heap_top = (uintptr_t)&__heap_base;
    heap_top = (heap_top + 15) & ~(uintptr_t)15;
    uintptr_t p = heap_top;
    heap_top += n;
    size_t have = __builtin_wasm_memory_size(0) * 65536;
    if (heap_top > have) {
        size_t need = (heap_top - have + 65535) / 65536;
        if (__builtin_wasm_memory_grow(0, need) == (size_t)-1) { puts_("out of memory\n"); flush(); proc_exit(1); }
    }
    return (void *)p;
}

static void *memset_(void *d, int c, size_t n) { unsigned char *p = d; while (n--) *p++ = (unsigned char)c; return d; }

// first command-line argument as an integer, or `def`
static long arg_int(long def) {
    uint32_t argc, size;
    args_sizes_get(&argc, &size);
    if (argc < 2) return def;
    char **argv = alloc(argc * sizeof(char *));
    char *buf = alloc(size);
    args_get(argv, buf);
    long v = 0;
    for (char *p = argv[1]; *p; p++) v = v * 10 + (*p - '0');
    return v;
}

int main(void);
void _start(void) {
    int rc = main();
    flush();
    proc_exit(rc);
}
