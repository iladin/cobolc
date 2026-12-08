/* Found by the Lua test suite (milestone 20): clang computes shifts
 * speculatively ("y >= 64 ? 0 : x << y" becomes shl + select), so a shift
 * by >= the width is poison that nobody uses. COBOL computed x * 2^y for
 * real and overflowed (or took forever on 2^huge). Now out-of-range
 * variable amounts give 0 without arithmetic. */
#include <stdint.h>
int printf(const char *, ...);
/* Lua's luaV_shiftl: clang shifts speculatively, before checking y */
__attribute__((noinline)) int64_t shiftl(int64_t x, int64_t y) {
    if (y < 0) { if (y <= -64) return 0; return (int64_t)((uint64_t)x >> -y); }
    if (y >= 64) return 0;
    return (int64_t)((uint64_t)x << y);
}
int main(void) {
    volatile int64_t xs[] = { 1, -1, 0x123456789abcdefLL, INT64_MIN };
    volatile int64_t ys[] = { 0, 1, 63, 64, 65, 1000, -1, -63, -64, -1000, INT64_MAX, INT64_MIN };
    uint64_t h = 0;
    for (int i = 0; i < 4; i++) for (int j = 0; j < 12; j++) h = h * 1099511628211u ^ (uint64_t)shiftl(xs[i], ys[j]);
    printf("%08x%08x\n", (unsigned)(h >> 32), (unsigned)h);
    return 42;
}
