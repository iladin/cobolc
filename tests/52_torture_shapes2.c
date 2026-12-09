/* More shapes from gcc's C torture suite (ROADMAP 24):
 *  - float and double to and from __int128: compiler-rt's __fixsfti,
 *    __floattidf, ... (pr49218)
 *  - a call with 41 arguments: CC-ARG had 32 slots (multi-ix)
 *  - llvm.bitreverse (pr59388 makes an i1 one; __builtin_bitreverse* too)
 * Expected output: clang on x86-64 (gcc -m32 has no __int128, and gcc no
 * __builtin_bitreverse); gcc on x86-64 agrees on the rest. */
#include <stdint.h>
int printf(const char *, ...);
typedef __int128 s128;
typedef unsigned __int128 u128;
typedef unsigned long long ull;

__attribute__((noinline)) s128 f2q(float f) { return (s128)f; }
__attribute__((noinline)) s128 d2q(double d) { return (s128)d; }
__attribute__((noinline)) u128 f2uq(float f) { return (u128)f; }
__attribute__((noinline)) u128 d2uq(double d) { return (u128)d; }
__attribute__((noinline)) float q2f(s128 q) { return (float)q; }
__attribute__((noinline)) double q2d(s128 q) { return (double)q; }
__attribute__((noinline)) float uq2f(u128 q) { return (float)q; }
__attribute__((noinline)) double uq2d(u128 q) { return (double)q; }
static void pq(const char *w, u128 v) { printf("%s %016llx%016llx\n", w, (ull)(v >> 64), (ull)v); }
static unsigned fb(float f) { union { float f; unsigned u; } x = { f }; return x.u; }
static ull db(double d) { union { double d; ull u; } x = { d }; return x.u; }

#define A10(p) int p##0, int p##1, int p##2, int p##3, int p##4, int p##5, int p##6, int p##7, int p##8, int p##9
__attribute__((noinline)) unsigned long long many(A10(a), A10(b), A10(c), A10(d), int last) {
    unsigned long long t = 0;
    int v[] = { a0,a1,a2,a3,a4,a5,a6,a7,a8,a9, b0,b1,b2,b3,b4,b5,b6,b7,b8,b9,
                c0,c1,c2,c3,c4,c5,c6,c7,c8,c9, d0,d1,d2,d3,d4,d5,d6,d7,d8,d9 };
    for (int i = 0; i < 40; i++) t = t * 3 + v[i];
    return t * 1000 + last;
}

int a;
struct S { unsigned int f : 1; } b;

int main(void) {
    volatile float big = 1.7e38f, neg = -123456789.0f, frac = 2.9999f;
    volatile double dbig = 1.6e38, dneg = -1e30, dfr = -7.5;
    pq("f2q", (u128)f2q(big)); pq("f2qn", (u128)f2q(neg)); pq("f2qf", (u128)f2q(frac));
    pq("d2q", (u128)d2q(dbig)); pq("d2qn", (u128)d2q(dneg)); pq("d2qf", (u128)d2q(dfr));
    pq("f2uq", f2uq(big * 2)); pq("d2uq", d2uq(dbig * 2));
    s128 q = ((s128)0x123456789abcdefLL << 60) + 12345;
    u128 uq = ~(u128)0 - 999;
    printf("q2f %08x %08x %016llx %016llx\n", fb(q2f(q)), fb(q2f(-q)), db(q2d(q)), db(q2d(-q)));
    printf("uq2f %08x %016llx %016llx\n", fb(uq2f(uq)), db(uq2d(uq)), db(uq2d((u128)1 << 64 | 1)));
    /* round to nearest even at 2^53 + 1, and at a float tie */
    printf("ties %016llx %08x\n", db(q2d(((s128)1 << 60) + 128 + 1)), fb(q2f(((s128)1 << 40) + (1 << 16))));

    volatile int k = 1;
    printf("many %llu\n", many(k,2,3,4,5,6,7,8,9,10, 11,12,13,14,15,16,17,18,19,20,
                               21,22,23,24,25,26,27,28,29,30, 31,32,33,34,35,36,37,38,39,k * 40, 41));

    volatile unsigned x = 0x12345678u;
    volatile ull y = 0x0123456789abcdefull;
    printf("bitrev %02x %04x %08x %016llx\n", __builtin_bitreverse8((unsigned char)x),
           __builtin_bitreverse16((unsigned short)x), __builtin_bitreverse32(x), __builtin_bitreverse64(y));
    b.f = k;
    a = (0 < b.f) | b.f;
    printf("pr59388 %d\n", a);
    return 42;
}
