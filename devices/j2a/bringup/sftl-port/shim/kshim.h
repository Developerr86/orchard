/* Userspace stand-ins for the kernel APIs that apple-sftl-core.c / -account.c use (test harness only). */
#ifndef KSHIM_H
#define KSHIM_H
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>
#include <limits.h>

typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;
typedef int8_t s8; typedef int16_t s16; typedef int32_t s32; typedef int64_t s64;
typedef u16 __le16; typedef u32 __le32; typedef u64 __le64; typedef unsigned int gfp_t;
#define GFP_KERNEL 0
#define GFP_NOIO 0
#define __GFP_ZERO 1
#ifndef EUCLEAN
#define EUCLEAN 117
#endif
#ifndef ENOTSUPP
#define ENOTSUPP 524
#endif
#define U8_MAX 0xffu
#define U16_MAX 0xffffu
#define U32_MAX 0xffffffffu
#define U64_MAX 0xffffffffffffffffull
#define S32_MAX INT_MAX
#define BIT(n) (1ul << (n))
#define BIT_ULL(n) (1ull << (n))
#define GENMASK_ULL(h, l) (((~0ull) << (l)) & (~0ull >> (63 - (h))))
#define GENMASK(h, l) (((~0ul) << (l)) & (~0ul >> (sizeof(long) * 8 - 1 - (h))))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define BITS_PER_LONG (sizeof(long) * 8)
#define BITS_TO_LONGS(n) (((n) + BITS_PER_LONG - 1) / BITS_PER_LONG)
#define DECLARE_BITMAP(name, bits) unsigned long name[BITS_TO_LONGS(bits)]
#define DIV_ROUND_UP(n, d) (((n) + (d) - 1) / (d))
#define round_up(x, y) ((((x) + (y) - 1) / (y)) * (y))
#define min(a, b) ((a) < (b) ? (a) : (b))
#define max(a, b) ((a) > (b) ? (a) : (b))
#define min3(a, b, c) min(min(a, b), c)
#define min_t(t, a, b) ((t)(a) < (t)(b) ? (t)(a) : (t)(b))
#define max_t(t, a, b) ((t)(a) > (t)(b) ? (t)(a) : (t)(b))
#define clamp(v, lo, hi) min(max(v, lo), hi)
#define swap(a, b) do { __typeof__(a) _t = (a); (a) = (b); (b) = _t; } while (0)
#define likely(x) __builtin_expect(!!(x), 1)
#define unlikely(x) __builtin_expect(!!(x), 0)
#define READ_ONCE(x) (*(volatile __typeof__(x) *)&(x))
#define WRITE_ONCE(x, v) (*(volatile __typeof__(x) *)&(x) = (v))
#define WARN_ON(c) ({ int _c = !!(c); if (_c) fprintf(stderr, "WARN_ON %s:%d\n", __FILE__, __LINE__); _c; })
#define WARN_ON_ONCE(c) WARN_ON(c)
#define BUILD_BUG_ON(c) _Static_assert(!(c), #c)
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define __always_inline inline
#define __must_check
#define __rcu
#define fallthrough __attribute__((fallthrough))
#define EXPORT_SYMBOL(x)
#define EXPORT_SYMBOL_GPL(x)
#define MODULE_LICENSE(x)
#define MODULE_DESCRIPTION(x)
#define MODULE_AUTHOR(x)
#define rcu_assign_pointer(p, v) ((p) = (v))
#define rcu_dereference_raw(p) (p)
#define HZ 100
extern unsigned long jiffies;
#define time_after_eq(a, b) ((long)((a) - (b)) >= 0)
#define time_after(a, b) ((long)((b) - (a)) < 0)
#define might_sleep() do {} while (0)
#define cond_resched() do {} while (0)

struct mutex { int x; };
#define mutex_init(m) ((void)(m))
#define mutex_lock(m) ((void)(m))
#define mutex_unlock(m) ((void)(m))
#define lockdep_assert_held(m) ((void)(m))
struct rw_semaphore { int x; };
#define init_rwsem(s) ((void)(s))
#define down_read(s) ((void)(s))
#define up_read(s) ((void)(s))
#define down_write(s) ((void)(s))
#define up_write(s) ((void)(s))
struct device { const char *name; };
#define dev_warn(d, ...) fprintf(stderr, "[warn] " __VA_ARGS__)
#define dev_info(d, ...) fprintf(stderr, "[info] " __VA_ARGS__)
#define dev_err(d, ...) fprintf(stderr, "[err] " __VA_ARGS__)
#define pr_warn(...) fprintf(stderr, "[warn] " __VA_ARGS__)
#define pr_info(...) fprintf(stderr, "[info] " __VA_ARGS__)
#define pr_err(...) fprintf(stderr, "[err] " __VA_ARGS__)

static inline void *kmalloc(size_t n, gfp_t f) { void *p = malloc(n ? n : 1); if (p && (f & __GFP_ZERO)) memset(p, 0, n); return p; }
static inline void *kzalloc(size_t n, gfp_t f) { return calloc(1, n ? n : 1); }
static inline void *kcalloc(size_t n, size_t s, gfp_t f) { return calloc(n ? n : 1, s ? s : 1); }
#define kvmalloc kmalloc
#define kvzalloc kzalloc
#define kvcalloc kcalloc
static inline void *kvmalloc_array(size_t n, size_t s, gfp_t f) { return malloc(n * s ? n * s : 1); }
static inline void *kvrealloc(void *p, size_t n, gfp_t f) { return realloc(p, n ? n : 1); }
#define kfree free
#define kvfree free
static inline size_t array_size(size_t a, size_t b) { return a * b; }
#define struct_size(p, m, n) (sizeof(*(p)) + sizeof(*(p)->m) * (n))

static inline unsigned int hweight16(unsigned int w) { return __builtin_popcount(w & 0xffff); }
static inline unsigned int hweight32(unsigned int w) { return __builtin_popcount(w); }
static inline unsigned long hweight_long(unsigned long w) { return __builtin_popcountl(w); }
static inline int k_fls(unsigned int x) { return x ? 32 - __builtin_clz(x) : 0; }
#define fls k_fls
static inline void __set_bit(unsigned long n, unsigned long *a) { a[n / BITS_PER_LONG] |= 1ul << (n % BITS_PER_LONG); }
static inline void __clear_bit(unsigned long n, unsigned long *a) { a[n / BITS_PER_LONG] &= ~(1ul << (n % BITS_PER_LONG)); }
#define set_bit __set_bit
#define clear_bit __clear_bit
static inline bool test_bit(unsigned long n, const unsigned long *a) { return (a[n / BITS_PER_LONG] >> (n % BITS_PER_LONG)) & 1; }
static inline unsigned long find_next_bit(const unsigned long *a, unsigned long size, unsigned long off)
{ for (; off < size; off++) if (test_bit(off, a)) return off; return size; }
#define for_each_set_bit(bit, addr, size) \
	for ((bit) = find_next_bit((addr), (size), 0); (bit) < (size); (bit) = find_next_bit((addr), (size), (bit) + 1))
static inline void bitmap_zero(unsigned long *a, unsigned int n) { memset(a, 0, BITS_TO_LONGS(n) * sizeof(long)); }

static inline u64 div_u64(u64 a, u32 b) { return a / b; }
static inline u64 div_u64_rem(u64 a, u32 b, u32 *r) { *r = a % b; return a / b; }
static inline u64 div64_u64(u64 a, u64 b) { return a / b; }
#define do_div(n, base) ({ u32 _r = (n) % (base); (n) /= (base); _r; })
#define check_add_overflow(a, b, d) __builtin_add_overflow(a, b, d)
#define check_mul_overflow(a, b, d) __builtin_mul_overflow(a, b, d)

static inline u16 get_unaligned_le16(const void *p) { u16 v; memcpy(&v, p, 2); return v; }
static inline u32 get_unaligned_le32(const void *p) { u32 v; memcpy(&v, p, 4); return v; }
static inline u64 get_unaligned_le64(const void *p) { u64 v; memcpy(&v, p, 8); return v; }
static inline void put_unaligned_le16(u16 v, void *p) { memcpy(p, &v, 2); }
static inline void put_unaligned_le32(u32 v, void *p) { memcpy(p, &v, 4); }
static inline void put_unaligned_le64(u64 v, void *p) { memcpy(p, &v, 8); }
static inline void *memchr_inv(const void *s, int c, size_t n)
{ const u8 *p = s; for (size_t i = 0; i < n; i++) if (p[i] != (u8)c) return (void *)(p + i); return NULL; }

static inline void sort(void *base, size_t num, size_t size, int (*cmp)(const void *, const void *), void *swap_fn)
{ qsort(base, num, size, cmp); }
static inline unsigned int memalloc_noio_save(void) { return 0; }
static inline void memalloc_noio_restore(unsigned int f) { }
#endif
