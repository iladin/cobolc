/* Found running the Lua test suite (milestone 20): the unsigned overflow
 * check for i64 multiplies computed ua * ub (up to 2^128, past 38 COBOL
 * digits, with no ON SIZE ERROR), and 64-bit rotates (llvm.fshl) computed
 * (x mod 2^64) * 2^k (up to 2^127). Both overflowed silently. */
#include <stdint.h>
int printf(const char *, ...);
__attribute__((noinline)) int um(uint64_t a, uint64_t b, uint64_t *r) { return __builtin_mul_overflow(a, b, r); }
__attribute__((noinline)) int sm(int64_t a, int64_t b, int64_t *r) { return __builtin_mul_overflow(a, b, r); }
__attribute__((noinline)) uint64_t rotl(uint64_t x, int k) { return (x << k) | (x >> (64 - k)); }
int main(void) {
    volatile uint64_t v[] = { 0, 1, 3, 0xFFFFFFFFull, 0x100000000ull, 0xFFFFFFFFFFFFFFFFull, 0x8000000000000000ull, 12345678901234567ull };
    unsigned h = 0;
    for (int i = 0; i < 8; i++) for (int j = 0; j < 8; j++) {
        uint64_t r; int64_t sr; int o = um(v[i], v[j], &r), so = sm((int64_t)v[i], (int64_t)v[j], &sr);
        h = h * 31 + o + 2 * so + (unsigned)r + (unsigned)(r >> 32) + (unsigned)sr + (unsigned)(rotl(v[i], 1 + j * 7) >> 7);
    }
    printf("%u\n", h);
    return 42;
}
