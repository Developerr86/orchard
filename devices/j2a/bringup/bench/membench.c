/* J2A cache check: pointer-chase latency over working sets, memcpy bandwidth, a compute loop. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static double chase(size_t bytes) {
    size_t n = bytes / sizeof(void *), i;
    void **a = malloc(n * sizeof(void *));
    size_t *perm = malloc(n * sizeof(size_t));
    for (i = 0; i < n; i++) perm[i] = i;
    srand(1);
    for (i = n - 1; i > 0; i--) { size_t j = rand() % (i + 1), t = perm[i]; perm[i] = perm[j]; perm[j] = t; }
    for (i = 0; i < n; i++) a[perm[i]] = &a[perm[(i + 1) % n]];
    void **p = &a[perm[0]];
    long steps = 4000000;
    for (long k = 0; k < n; k++) p = *p;  /* warm */
    double t0 = now();
    for (long k = 0; k < steps; k++) p = *p;
    double t = now() - t0;
    if (!p) puts("");
    free(a); free(perm);
    return t / steps * 1e9;
}
int main(void) {
    size_t sizes[] = { 16 << 10, 64 << 10, 256 << 10, 512 << 10, 1 << 20, 4 << 20, 16 << 20 };
    for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++)
        printf("latency %6zu KiB: %6.1f ns\n", sizes[i] >> 10, chase(sizes[i]));
    size_t cb = 8 << 20; char *s = malloc(cb), *d = malloc(cb); memset(s, 1, cb); memset(d, 2, cb);
    double t0 = now(); for (int r = 0; r < 20; r++) { s[r] = r; memcpy(d, s, cb); __asm__ volatile("" ::: "memory"); } double t = now() - t0;
    printf("memcpy 8 MiB: %.0f MB/s\n", 20.0 * cb / t / 1e6);
    size_t sb = 256 << 10; t0 = now(); for (int r = 0; r < 400; r++) { s[r] = r; memcpy(d, s, sb); __asm__ volatile("" ::: "memory"); } t = now() - t0;
    printf("memcpy 256 KiB: %.0f MB/s\n", 400.0 * sb / t / 1e6);
    volatile uint32_t x = 1; t0 = now(); for (long k = 0; k < 200000000; k++) x = x * 1664525u + 1013904223u; t = now() - t0;
    printf("compute loop: %.2f s for 2e8 iterations\n", t);
    printf("(check %d)\n", d[123] + d[cb - 1]);
    return 0;
}
