/* printf's floating-point conversions in the stand-in libc (no --wasi):
 * %e %E %g %G, and %f for any double (it stopped at 38 digits), with the
 * flags - + space 0 #, widths and precisions. Every digit is exact and
 * rounded half-to-even on the exact binary value, like glibc.
 * Expected output: gcc -m32 (glibc 2.39), except for one conversion where
 * glibc is wrong: printf("%#g", 999999.5) is "1.00000e+06" (a tie, rounded to
 * even, carries into a seventh digit, and "#" keeps the zeros). glibc prints
 * "1.e+06", yet "1.00000e+07" for 9999995.0. musl (this test built --wasi,
 * through cobolc) and Python agree with 1.00000e+06; so does this output. */
#include <stdint.h>
int printf(const char *, ...);

__attribute__((noinline)) double bits(uint64_t u) { union { uint64_t u; double d; } x = { u }; return x.d; }
__attribute__((noinline)) double third(double a) { return a / 3.0; }

int main(void) {
    volatile double one = 1.0;
    double v[] = {
        0.0, -0.0, one, -one, 0.1, third(one), 2.5, 0.5, 1.5, 0.125, 0.375,
        1e-4, 9.99995e-5, 1e-5, 0.0001234567, 123456.0, 1234567.0, 999999.5, 9.9999995,
        99.95, 1e15, 1e16, 1e17, 123456789012345678.0, 1e21, 1e22, 1e23,
        6.02214076e23, 1.0 / 7.0 * 1e-300, 1e300 * 3.3,
        bits(0x7FEFFFFFFFFFFFFFull),   /* DBL_MAX */
        bits(0x0010000000000000ull),   /* DBL_MIN */
        bits(0x0000000000000001ull),   /* the smallest denormal */
        bits(0x000FFFFFFFFFFFFFull),   /* the largest denormal */
        bits(0x7FF0000000000000ull), bits(0xFFF0000000000000ull), bits(0x7FF8000000000000ull),
    };
    const char *fmt[] = {
        "[%e]", "[%E]", "[%.0e]", "[%.3e]", "[%#.0e]", "[%.17e]", "[%+14.4e]", "[%-14.2e]", "[%014.3e]", "[% e]",
        "[%g]", "[%G]", "[%.0g]", "[%.1g]", "[%.3g]", "[%.10g]", "[%.17g]", "[%#g]", "[%#.3g]", "[%+12g]", "[%-12g]",
        "[%012g]", "[% g]",
        "[%f]", "[%.0f]", "[%.2f]", "[%#.0f]", "[%+.3f]", "[%012.4f]", "[% .1f]", "[%-10.1f]", "[%.20f]",
    };
    int nv = sizeof v / sizeof v[0], nf = sizeof fmt / sizeof fmt[0];
    for (int i = 0; i < nv; i++) {
        for (int j = 0; j < nf; j++) {
            /* %f of a denormal or DBL_MAX at .20 is long but exact; keep it */
            printf(fmt[j], v[i]);
        }
        printf("\n");
    }
    printf("%.40f|%.30e|%.25g\n", third(one), third(one), third(one));
    printf("%5.1f|%-8.3e|%08.2g|%+.0f\n", (float)2.25f, (float)-1.5f, 1e-10, -0.4);
    return 42;
}
