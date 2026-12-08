/* Milestone 18's safety net: integer arithmetic on binary slots. Wrapping
 * + - * << at 8/16/32/64 bits (unsigned types wrap; signed types use nsw
 * on UB-free operands), 64-bit overflow, division and remainder, and
 * conversions, hashed against native gcc. */
#include <stdint.h>
int printf(const char *, ...);

static uint64_t s = 0x2545F4914F6CDD1Du;
__attribute__((noinline)) uint64_t rnd(void) { s ^= s >> 12; s ^= s << 25; s ^= s >> 27; return s * 2685821657736338717u; }
static uint64_t h = 1469598103934665603u;
__attribute__((noinline)) void mix(uint64_t v) { h = (h ^ v) * 1099511628211u; }
__attribute__((noinline)) uint64_t pick(void) {
    uint64_t r = rnd();
    switch (r & 7) {
    case 0: return 0;  case 1: return ~0ull;  case 2: return r >> 60;
    case 3: return -(r >> 58);  case 4: return 1ull << (r >> 58);
    case 5: return 0x7FFFFFFFFFFFFFFFull - (r >> 62);
    default: return rnd();
    }
}
/* unsigned: wraparound is defined, so these exercise the wrap paths */
#define UOPS(U, W) do { U a = (U)pick(), b = (U)pick(); unsigned k = (unsigned)(rnd() % W); \
    mix((U)(1ull * a + b)); mix((U)(1ull * a - b)); mix((U)(1ull * a * b)); mix((U)(1ull * a << k)); \
    if (b) { mix((U)(a / b)); mix((U)(a % b)); } mix((U)(0ull - a)); } while (0)
/* signed: halve the operands so + - can't overflow, keep * small: UB-free
 * nsw arithmetic, which cobolc now emits with no wrap at all */
#define SOPS(T, W) do { T a = (T)((T)pick() / 2), b = (T)((T)pick() / 2); \
    T c = (T)((T)pick() % 1000), d = (T)((T)pick() % 1000); \
    mix((uint64_t)(T)(a + b)); mix((uint64_t)(T)(a - b)); mix((uint64_t)(T)(c * d)); \
    if (b && !(a == (T)-1 && b == -1)) { mix((uint64_t)(T)(a / b)); mix((uint64_t)(T)(a % b)); } \
    mix((uint64_t)(int64_t)a); mix((uint64_t)(uint64_t)(U8 = (uint8_t)a)); } while (0)
static uint8_t U8;

int main(void) {
    for (int i = 0; i < 400; i++) {
        UOPS(uint8_t, 8); UOPS(uint16_t, 16); UOPS(uint32_t, 32); UOPS(uint64_t, 64);
        SOPS(int8_t, 8); SOPS(int16_t, 16); SOPS(int32_t, 32); SOPS(int64_t, 64);
        int64_t x = (int64_t)pick(), y = (int64_t)pick();        /* 64-bit overflow detection */
        int64_t r; mix((uint64_t)__builtin_add_overflow(x, y, &r)); mix((uint64_t)r);
        mix((uint64_t)__builtin_mul_overflow(x, y, &r)); mix((uint64_t)r);
    }
    printf("%08x%08x\n", (unsigned)(h >> 32), (unsigned)h);
    return 42;
}
