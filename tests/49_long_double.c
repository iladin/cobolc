/* long double: on wasm32, IEEE binary128. Arithmetic, every compare,
 * conversions to and from every integer and float type, fabs/copysign,
 * globals, structs, varargs, and printf's %Lf %Le %Lg in the stand-in libc.
 * The arithmetic is compiler-rt's soft-float, compiled to COBOL by cobolc;
 * printf is softfloat.cob's decimal bignum.
 * Expected output: gcc on x86-64 with __float128 (also binary128: libgcc's
 * soft-fp) and libquadmath for printing. NaN bits are never printed: the
 * two libraries may choose different default NaNs. */
#include <stdint.h>
#include <stdarg.h>
#ifdef __wasm__
typedef long double LD;
int printf(const char *, ...);
#define L(x) x##L
#define FABS __builtin_fabsl
#define COPYSIGN __builtin_copysignl
#define FMOD __builtin_fmodl
/* one conversion, then a separator (quadmath_snprintf takes nothing else) */
static void pld(const char *spec, LD v, const char *after) {
    char f[32]; int i = 0, j = 0;
    while (spec[i]) { if (spec[i] == 'Q') f[j++] = 'L'; else f[j++] = spec[i]; i++; }
    f[j] = 0;
    printf(f, v);
    printf("%s", after);
}
#else
#include <stdio.h>
#include <quadmath.h>
typedef __float128 LD;
#define L(x) x##Q
#define FABS __builtin_fabsq
#define COPYSIGN __builtin_copysignq
#define FMOD fmodq
static void pld(const char *spec, LD v, const char *after) {
    char b[600];
    quadmath_snprintf(b, sizeof b, spec, v);
    printf("%s%s", b, after);
}
#endif
typedef unsigned long long ull;

static void bits(const char *what, LD v) {
    union { LD v; ull u[2]; } x = { v };
    printf("%s %016llx%016llx\n", what, x.u[1], x.u[0]);
}

__attribute__((noinline)) LD add(LD a, LD b) { return a + b; }
__attribute__((noinline)) LD sub(LD a, LD b) { return a - b; }
__attribute__((noinline)) LD mul(LD a, LD b) { return a * b; }
__attribute__((noinline)) LD dvd(LD a, LD b) { return a / b; }
__attribute__((noinline)) int cmps(LD a, LD b) {
    return (a == b) | (a != b) << 1 | (a < b) << 2 | (a <= b) << 3 | (a > b) << 4 | (a >= b) << 5
         | __builtin_isunordered(a, b) << 6 | __builtin_islessgreater(a, b) << 7
         | !(a < b) << 8 | !(a >= b) << 9;
}
__attribute__((noinline)) LD neg(LD a) { return -a; }
__attribute__((noinline)) LD absl(LD a) { return FABS(a); }
__attribute__((noinline)) LD csign(LD a, LD b) { return COPYSIGN(a, b); }

__attribute__((noinline)) LD fmd(LD a, LD b) { return FMOD(a, b); }
__attribute__((noinline)) double to_d(LD a) { return (double)a; }
__attribute__((noinline)) float to_f(LD a) { return (float)a; }
__attribute__((noinline)) int to_i(LD a) { return (int)a; }
__attribute__((noinline)) short to_s(LD a) { return (short)a; }
__attribute__((noinline)) unsigned char to_uc(LD a) { return (unsigned char)a; }
__attribute__((noinline)) unsigned to_u(LD a) { return (unsigned)a; }
__attribute__((noinline)) long long to_ll(LD a) { return (long long)a; }
__attribute__((noinline)) ull to_ull(LD a) { return (ull)a; }
__attribute__((noinline)) __int128 to_q(LD a) { return (__int128)a; }
__attribute__((noinline)) unsigned __int128 to_uq(LD a) { return (unsigned __int128)a; }
__attribute__((noinline)) LD from_all(int i, unsigned u, short s, unsigned char c, long long ll, ull ul,
                                      __int128 q, unsigned __int128 uq, double d, float f) {
    return (LD)i + (LD)u + (LD)s + (LD)c + (LD)ll + (LD)ul + (LD)q + (LD)uq + (LD)d + (LD)f;
}

struct rec { char tag; LD v; short after; };
static struct rec recs[3] = { { 'a', L(0.1), 1 }, { 'b', L(-2.5e-3000), 2 }, { 'c', L(1e300) * L(1e300), 3 } };
static LD table[] = { L(1.0), L(0.1), L(3.141592653589793238462643383279503), L(1e4000), L(-1e-4000) };

__attribute__((noinline)) LD sum_va(int n, ...) {
    va_list ap;
    va_start(ap, n);
    LD t = 0;
    for (int i = 0; i < n; i++) t += va_arg(ap, LD) * (i + 1);
    va_end(ap);
    return t;
}

int main(void) {
    volatile double one = 1.0, zero = 0.0;
    LD o = one, z = zero, inf = o / z, nan = z / z;
    LD third = dvd(o, 3), tenth = dvd(o, 10);
    bits("third", third);
    bits("tenth", tenth);
    bits("add", add(third, tenth));
    bits("sub", sub(tenth, third));
    bits("mul", mul(third, tenth));
    bits("tiny", mul(table[4], table[4]));            /* underflows to +0 */
    bits("huge", mul(table[3], table[3]));            /* overflows to inf */
    bits("subnormal", dvd(L(1e-4930) * one, L(1e10)));
    bits("tie", add(o, dvd(o, L(10384593717069655257060992658440192.0)))); /* 1 + 2^-113: a tie, to even */
    bits("neg", neg(third));
    bits("abs", absl(neg(third)));
    bits("csign", csign(third, neg(o)));
    bits("negzero", neg(z));
    bits("fmod", fmd(L(10.5) * one, L(3.0)));
    bits("fmod-", fmd(L(-10.5) * one, L(-3.0)));
    bits("fmod-big", fmd(table[3], third));
    bits("fmod-sub", fmd(L(1e-4935) * one, L(3e-4940)));

    LD cv[] = { 0, -0.0, 1, -1, third, inf, -inf, nan, table[3] };
    int cs = 0;
    for (int i = 0; i < 9; i++)
        for (int j = 0; j < 9; j++) cs = cs * 31 + cmps(cv[i], cv[j]);
    printf("cmp %d %d %d\n", cs, cmps(nan, o), cmps(third, tenth));

    LD x = mul(third, L(-3e5) * one);
    printf("to %.17g %.9g %d %d %u %u %lld %llu\n", to_d(third), (double)to_f(third), to_i(x), to_s(x / 4),
           to_uc(L(200.7) * one), to_u(L(4000000000.5) * one), to_ll(mul(table[2], L(1e18))),
           to_ull(L(18446744073709551615.0) * one));
    __int128 q = to_q(mul(table[2], L(1e30)));
    unsigned __int128 uq = to_uq(mul(table[2], L(1e38)));
    printf("to128 %lld %llu %llu %llu\n", (long long)(q >> 64), (ull)q, (ull)(uq >> 64), (ull)uq);
    bits("from", from_all(-7, 4000000000u, -300, 250, -9000000000000000000ll, 18000000000000000000ull,
                          q, uq, 0.1, 0.1f));

    bits("recs", add(add(recs[0].v, recs[1].v), recs[2].v));
    printf("layout %d %d %d %d\n", (int)sizeof(struct rec), recs[0].after, recs[1].after, recs[2].after);
    bits("va", sum_va(3, third, tenth, table[2]));

    /* e to 34 digits, the slow way */
    LD e = 0, term = 1;
    for (int k = 1; k < 40; k++) { e += term; term /= k; }
    printf("e "); pld("%.33Qf", e, "\n");
    printf("pi "); pld("%.36Qe", table[2], "\n");
    pld("%Qg", third, " "); pld("%Qg", table[3], " "); pld("%Qg", table[4], " "); pld("%Qg", tenth, "\n");
    pld("%.3Qe", mul(table[3], table[3]), " "); pld("%Qf", neg(z), " "); pld("%Qe", absl(nan), " ");
    pld("%+.2Qf", x, "\n");
    pld("%Qe", L(1.18973149535723176508575932662800702e4932) * one, " ");  /* LDBL_MAX */
    pld("%Qe", L(3.36210314311209350626267781732175260e-4932) * one, " "); /* LDBL_MIN */
    pld("%.4Qe", L(6.47517511943802511092443895822764655e-4966) * one, "\n"); /* the smallest subnormal */
    pld("%.20Qf", L(123456789012345678901234567890.0) * one, "\n");
    pld("%#.0Qf", third, " "); pld("%-12.3Qg", tenth, "|"); pld("%012.4Qe", neg(third), "\n");
    return 42;
}
