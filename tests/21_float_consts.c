/* Float constants, bit for bit. LLVM prints a constant in decimal
   ("9.995000e+01") whenever that string round-trips, which does NOT make
   it exact, and GnuCOBOL's decimal->float conversion is 1 ULP off. cobolc
   converts with integers and round-to-nearest-even. This once made musl's
   printf("%.1f", 99.95) print 99.9. */
int printf(const char *, ...);
typedef unsigned long long u64;
static u64 b(double d) { union { double d; u64 u; } x = { d }; return x.u; }
static unsigned bf(float f) { union { float f; unsigned u; } x = { f }; return x.u; }
__attribute__((noinline)) double scale(double x) {
    return x * 99.95 + x * 1e-4 - x * 6.25e-2 + x * 123456.7 - x * 3.3e-27 + x * 4.4e44;
}
__attribute__((noinline)) float scalef(float x) { return x * 99.95f + x * 0.1f - x * 1e-4f; }
__attribute__((noinline)) int cmp(double x) { return (x > 9.2e18) + (x < -2.1e9) * 2 + (x == 1e20) * 4; }
int main(void) {
    printf("%llx %llx %llx\n", b(scale(1.0)), b(scale(-3.0)), b(scale(0.5)));
    printf("%x %x\n", bf(scalef(1.0f)), bf(scalef(7.0f)));
    printf("%d %d %d\n", cmp(1e20), cmp(-3e9), cmp(0.0));
    printf("%.1f %.2f %.17f\n", 99.95, 0.125, 0.1);
    return 42;
}
