/* __int128 arithmetic: integers of 121 to 256 bits doing math,
 * not just carrying bitfields around (ROADMAP 19b, second part).
 * add, sub, mul, the four divisions, all ten compares, shifts by a variable,
 * select, and i128 arguments and return values. (clang 18 allows no _BitInt
 * over 128 bits on wasm32, so wider widths share the code but not the test.)
 * Expected output: clang -O0 on x86-64 (gcc -m32 has no __int128); every
 * value is printed through fixed-width 64-bit halves, so targets agree. */
#include <stdint.h>
#include <stdarg.h>
int printf(const char *, ...);

typedef __int128 s128;
typedef unsigned __int128 u128;
typedef unsigned long long ull;

static ull mix;
__attribute__((noinline)) static void eat(u128 v) {
    mix = (mix ^ (ull)v) * 1099511628211ull;
    mix = (mix ^ (ull)(v >> 64)) * 1099511628211ull;
}
static void show(const char *what, u128 v) {
    printf("%s %016llx%016llx\n", what, (ull)(v >> 64), (ull)v);
}

__attribute__((noinline)) u128 mulfull(uint64_t a, uint64_t b) { return (u128)a * b; }
__attribute__((noinline)) s128 addsub(s128 a, s128 b) { return a + b - (b - a) * 3; }
__attribute__((noinline)) u128 mul(u128 a, u128 b) { return a * b; }
__attribute__((noinline)) s128 neg(s128 a) { return -a; }
__attribute__((noinline)) u128 udiv(u128 a, u128 b) { return a / b; }
__attribute__((noinline)) u128 urem(u128 a, u128 b) { return a % b; }
__attribute__((noinline)) s128 sdiv(s128 a, s128 b) { return a / b; }
__attribute__((noinline)) s128 srem(s128 a, s128 b) { return a % b; }
__attribute__((noinline)) int cmps(s128 a, s128 b) {
    u128 ua = (u128)a, ub = (u128)b;
    return (a == b) | (a != b) << 1 | (a < b) << 2 | (a <= b) << 3 | (a > b) << 4 | (a >= b) << 5
         | (ua < ub) << 6 | (ua <= ub) << 7 | (ua > ub) << 8 | (ua >= ub) << 9;
}
__attribute__((noinline)) u128 shl(u128 a, int k) { return a << k; }
__attribute__((noinline)) u128 lshr(u128 a, int k) { return a >> k; }
__attribute__((noinline)) s128 ashr(s128 a, int k) { return a >> k; }
__attribute__((noinline)) s128 pick(s128 a, s128 b) { return a < b ? b : a; }

/* 34! is the largest factorial in 128 bits; print it in decimal the hard way */
__attribute__((noinline)) void decimal(u128 v) {
    char buf[48];
    int n = 0;
    do { buf[n++] = (char)('0' + (int)(v % 10)); v /= 10; } while (v);
    while (n) printf("%c", buf[--n]);
    printf("\n");
}

/* through memory, varargs and a function pointer */
struct tagged { char tag; s128 v; short after; };
static struct tagged tags[3] = { {'a', -5, 1}, {'b', (s128)1 << 100, 2}, {'c', 0, 3} };
__attribute__((noinline)) s128 sum_va(int n, ...) {
    va_list ap;
    va_start(ap, n);
    s128 t = 0;
    for (int i = 0; i < n; i++) t += va_arg(ap, s128) * (i + 1);
    va_end(ap);
    return t;
}
typedef u128 (*binop)(u128, u128);

static uint64_t seed = 0x9E3779B97F4A7C15ull;
static uint64_t rnd(void) { seed = seed * 6364136223846793005ull + 1442695040888963407ull; return seed >> 11 ^ seed << 7; }
static u128 rnd128(void) { u128 v = (u128)rnd() << 64 | rnd(); return v >> (rnd() % 128); }

int main(void) {
    volatile uint64_t x = 0xFFFFFFFFFFFFFFFFull, y = 3, z = 0x0123456789ABCDEFull;
    volatile int seven = 7;
    u128 m = mulfull(x, x);
    show("mulfull", m);
    show("mulfull2", mulfull(z, y));
    s128 a = (s128)(((u128)z << 64) | x);           /* bit 127 clear */
    s128 b = -(s128)(((u128)y << 100) + z);         /* negative */
    show("addsub", (u128)addsub(a, b));
    show("addsub2", (u128)addsub(b, b));
    show("mul", mul((u128)a, (u128)b));
    show("mul2", mul(m, m + 1));
    show("neg", (u128)neg(b));
    show("neg2", (u128)neg(a));

    /* divisions: small, mixed and over 2^124 dividends, every sign */
    s128 ds[] = { 1000, -1000, a, b, (s128)m, -(s128)(m >> 1), 7, -7 };
    s128 dv[] = { 3, -3, 10, (s128)z, -(s128)z, (s128)x, 1, -1, (s128)((u128)z << 40), b,
                  ((s128)1 << 94) - 1, (s128)1 << 94, -((s128)1 << 94) };
    for (int i = 0; i < 8; i++)
        for (int j = 0; j < 13; j++) {
            eat(udiv((u128)ds[i], (u128)dv[j]));
            eat(urem((u128)ds[i], (u128)dv[j]));
            eat((u128)sdiv(ds[i], dv[j]));
            eat((u128)srem(ds[i], dv[j]));
        }
    printf("div %016llx\n", mix);
    show("udiv", udiv(m, z));
    show("sdiv", (u128)sdiv(b, (s128)seven));
    show("srem", (u128)srem(b, (s128)seven));

    /* compares: equal, sign differs, high limb equal, unsigned vs signed */
    s128 cv[] = { 0, -1, 1, a, b, (s128)((u128)1 << 127), (s128)m, a + 1, a - ((s128)1 << 64) };
    unsigned cs = 0;   /* unsigned: cs * 31 wraps, which is UB for an int */
    for (int i = 0; i < 9; i++)
        for (int j = 0; j < 9; j++) cs = cs * 31 + cmps(cv[i], cv[j]);
    printf("cmp %d %d %d\n", (int)cs, cmps(a, b), cmps(b, a));

    /* every shift amount */
    mix = 0;
    for (int k = 0; k < 128; k++) {
        eat(shl((u128)b, k));
        eat(lshr((u128)b, k));
        eat((u128)ashr(b, k));
        eat((u128)ashr(a, k));
    }
    printf("shift %016llx\n", mix);
    show("pick", (u128)pick(a, b) - (u128)pick(b, -a));

    /* random operands of every size against every op */
    mix = 0;
    binop ops[] = { mul, udiv, urem };
    for (int i = 0; i < 400; i++) {
        u128 p = rnd128(), q = rnd128();
        if (rnd() & 1) p = -p;
        if (rnd() & 1) q = -q;
        int k = (int)(rnd() % 128);
        eat(p + q); eat(p - q); eat(mul(p, q));
        eat(shl(p, k)); eat(lshr(p, k)); eat((u128)ashr((s128)p, k));
        eat((u128)cmps((s128)p, (s128)q));
        if (q) {
            eat(ops[i % 3](p, q) ^ ops[(i + 1) % 3](p, q));
            if (!((s128)q == -1 && p == (u128)1 << 127)) {
                eat((u128)sdiv((s128)p, (s128)q));
                eat((u128)srem((s128)p, (s128)q));
            }
        }
    }
    printf("random %016llx\n", mix);

    tags[2].v = tags[0].v * tags[1].v + sum_va(3, tags[0].v, tags[1].v, (s128)-7);
    show("memory", (u128)tags[2].v);
    printf("layout %d %d %d %d\n", (int)sizeof(struct tagged), tags[0].after, tags[1].after, tags[2].after);

    u128 f = 1;
    for (int i = 2; i <= 34; i++) f *= (u128)(i + seven - 7);
    decimal(f);
    decimal((u128)-1);

    return 42;
}
