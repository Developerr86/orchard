/* J2A L2 timing check: patterns and copies over a buffer larger than the L2, verified, on N threads for S seconds. */
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static size_t words; static int seconds; static volatile long errors;
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static void *run(void *arg) {
    uint32_t seed = (uint32_t)(uintptr_t)arg * 2654435761u + 1;
    uint32_t *a = malloc(words * 4), *b = malloc(words * 4);
    double end = now() + seconds; long passes = 0;
    while (now() < end) {
        uint32_t x = seed + passes;
        for (size_t i = 0; i < words; i++) { x = x * 1664525u + 1013904223u; a[i] = x; }
        memcpy(b, a, words * 4);
        x = seed + passes;
        for (size_t i = 0; i < words; i++) {
            x = x * 1664525u + 1013904223u;
            if (a[i] != x || b[i] != x) { __sync_fetch_and_add(&errors, 1); if (errors < 5) fprintf(stderr, "mismatch at %zu\n", i); }
        }
        /* strided reads, the way a rotated copy walks */
        uint64_t s1 = 0, s2 = 0;
        for (size_t c = 0; c < 64; c++) for (size_t i = c; i < words; i += 64) { s1 += a[i]; s2 += b[i]; }
        if (s1 != s2) __sync_fetch_and_add(&errors, 1);
        passes++;
    }
    free(a); free(b);
    return (void *)passes;
}
int main(int argc, char **argv) {
    int threads = argc > 1 ? atoi(argv[1]) : 2; seconds = argc > 2 ? atoi(argv[2]) : 60;
    words = (argc > 3 ? atoi(argv[3]) : 16) * (1 << 20) / 4;
    pthread_t t[8]; long total = 0;
    for (int i = 0; i < threads; i++) pthread_create(&t[i], NULL, run, (void *)(uintptr_t)(i + 1));
    for (int i = 0; i < threads; i++) { void *r; pthread_join(t[i], &r); total += (long)r; }
    printf("memstress: %d threads, %d s, %zu MiB each x2: %ld passes, %ld errors\n", threads, seconds, words * 4 >> 20, total, errors);
    return errors != 0;
}
