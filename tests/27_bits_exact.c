/* Milestone 17's safety net: bitwise ops and shifts on random operands at
 * every width, hashed, against native. Expected output: gcc on x86-64
 * (wasm32 and x86-64 agree on these, with fixed-width types). */
#include <stdint.h>
int printf(const char *, ...);

static uint64_t s = 0x9E3779B97F4A7C15u;
__attribute__((noinline)) uint64_t rnd(void) {      /* xorshift64* */
    s ^= s >> 12; s ^= s << 25; s ^= s >> 27;
    return s * 2685821657736338717u;
}
static uint64_t h = 1469598103934665603u;
__attribute__((noinline)) void mix(uint64_t v) { h = (h ^ v) * 1099511628211u; }

/* operands are often small, negative or all-ones: the edges that break things */
__attribute__((noinline)) uint64_t pick(void) {
    uint64_t r = rnd();
    switch (r & 7) {
    case 0: return 0;
    case 1: return ~0ull;
    case 2: return r >> 60;
    case 3: return -(r >> 58);
    case 4: return 1ull << (r >> 58);
    default: return rnd();
    }
}

/* T: the type; U: its unsigned twin. Left shifts happen on U (shifting a
 * negative signed value left is undefined); right shifts on T, so signed
 * types get arithmetic shifts (implementation-defined; both compilers agree). */
#define OPS(T, U, W) do { \
    T a = (T)pick(), b = (T)pick(); unsigned k = (unsigned)(rnd() % W); \
    mix((uint64_t)(T)(a & b)); mix((uint64_t)(T)(a | b)); mix((uint64_t)(T)(a ^ b)); \
    mix((uint64_t)(T)~a); mix((uint64_t)(U)((U)a << k)); mix((uint64_t)(T)(a >> k)); \
    mix((uint64_t)(T)(a & 0xF0)); mix((uint64_t)(T)(a | 1)); mix((uint64_t)(T)(a ^ 0x55)); \
    mix((uint64_t)(T)(a & (T)(~0ull >> (65 - W)))); \
    mix((uint64_t)(T)(a >> (W - 1))); mix((uint64_t)(U)((U)a << 3)); mix((uint64_t)(T)(a >> 5)); \
} while (0)

int main(void) {
    for (int i = 0; i < 300; i++) {
        OPS(uint8_t, uint8_t, 8);    OPS(int8_t, uint8_t, 8);
        OPS(uint16_t, uint16_t, 16); OPS(int16_t, uint16_t, 16);
        OPS(uint32_t, uint32_t, 32); OPS(int32_t, uint32_t, 32);
        OPS(uint64_t, uint64_t, 64); OPS(int64_t, uint64_t, 64);
        mix((uint64_t)__builtin_popcountll(pick()));
        mix((uint64_t)__builtin_bswap32((uint32_t)pick()));
        mix((uint64_t)__builtin_bswap64(pick()));
    }
    printf("%08x%08x\n", (unsigned)(h >> 32), (unsigned)h);
    return 42;
}
