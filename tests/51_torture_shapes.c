/* Shapes gcc's C torture suite found (ROADMAP 24):
 *  - small structs through "...": clang coerces a 2-byte struct to an i16
 *    vararg, and wasm32's va_arg still steps 4 bytes (931004-4, 931004-8)
 *  - asm(""), gcc's optimization barrier: no instructions, outputs tied to
 *    inputs (64 tests used it)
 *  - complex * and /: clang calls compiler-rt's __mulsc3, __divdc3, ...,
 *    with C99 Annex G's recovery of infinities (complex-5)
 * Expected output: gcc -m32 -msse2 -mfpmath=sse, linked with the same
 * compiler-rt complex routines (third_party/compiler-rt-tf/{mul,div}{s,d}c3.c).
 * Complex division is not correctly rounded, so implementations differ:
 * libgcc's __divdc3 gives divdtiny 1 ULP lower. And without SSE, i386
 * computes doubles in x87's 80 bits, which moves a last bit too. clang
 * agrees. Long double complex is checked in the test, since x86's long
 * double is not binary128. */
#include <stdarg.h>
int printf(const char *, ...);
void abort(void);

struct tiny { short c; };
struct three { char a, b, c; };
struct one { char x; };

__attribute__((noinline)) int sum_tiny(int n, ...) {
    va_list ap;
    va_start(ap, n);
    int t = 0;
    for (int i = 0; i < n; i++) {
        struct tiny x = va_arg(ap, struct tiny);
        struct one o = va_arg(ap, struct one);
        struct three h = va_arg(ap, struct three);
        t = t * 7 + x.c * 100 + o.x * 10 + h.a + h.b + h.c;
    }
    t += va_arg(ap, int);
    va_end(ap);
    return t;
}

__attribute__((noinline)) int barrier(int x) {
    asm volatile("" : "+r"(x));              /* "=r,0": the same value comes back */
    asm volatile("" : : "r"(x) : "memory");  /* inputs only, a memory clobber */
    asm volatile("");
    return x + 1;
}
__attribute__((noinline)) double barrier_d(double d) { asm("" : "+r"(d)); return d * 2; }
__attribute__((noinline)) int *barrier_p(int *p) { asm("" : "+r"(p)); return p + 1; }
__attribute__((noinline)) int through_memory(int v) {
    int m = v;
    asm volatile("" : "+m"(m));             /* "=*m": memory output through a pointer */
    return m;
}

typedef _Complex float cf;
typedef _Complex double cd;
typedef _Complex long double cl;
__attribute__((noinline)) cf mulf(cf a, cf b) { return a * b; }
__attribute__((noinline)) cf divf(cf a, cf b) { return a / b; }
__attribute__((noinline)) cd muld(cd a, cd b) { return a * b; }
__attribute__((noinline)) cd divd(cd a, cd b) { return a / b; }
__attribute__((noinline)) cl mull(cl a, cl b) { return a * b; }
__attribute__((noinline)) cl divl(cl a, cl b) { return a / b; }

static unsigned fb(float f) { union { float f; unsigned u; } x = { f }; return x.u; }
static unsigned long long db(double d) { union { double d; unsigned long long u; } x = { d }; return x.u; }
static void pf(const char *w, cf z) { printf("%s %08x %08x\n", w, fb(__real__ z), fb(__imag__ z)); }
static void pd(const char *w, cd z) { printf("%s %016llx %016llx\n", w, db(__real__ z), db(__imag__ z)); }

int main(void) {
    volatile int seven = 7;
    struct tiny t1 = { 3 }, t2 = { -4 };
    struct one o1 = { 5 }, o2 = { 6 };
    struct three h1 = { 1, 2, 3 }, h2 = { 4, 5, 6 };
    printf("varargs %d\n", sum_tiny(2, t1, o1, h1, t2, o2, h2, 1000 + seven));

    int arr[2] = { 40, 41 };
    printf("asm %d %g %d %d\n", barrier(seven), barrier_d(seven * 0.25), *barrier_p(arr), through_memory(seven));

    volatile float one = 1.0f, zero = 0.0f;
    float inf = one / zero, nan = zero / zero;
    cf a = 1.0f + 2.0f * __builtin_complex(0.0f, 1.0f) * one, b = 3.0f - 4.0f * __builtin_complex(0.0f, 1.0f);
    pf("mulf", mulf(a, b));
    pf("divf", divf(a, b));
    pf("divf0", divf(a, __builtin_complex(zero, zero)));          /* (1+2i)/0: infinities */
    pf("mulfinf", mulf(__builtin_complex(inf, nan), __builtin_complex(one, one)));  /* inf survives */
    pf("divfinf", divf(__builtin_complex(one, one), __builtin_complex(inf, nan)));   /* to zeros */
    cd c = (double)one * 1.5 + 2.5 * __builtin_complex(0.0, 1.0), d = -0.5 + 1e-300 * __builtin_complex(0.0, 1.0);
    pd("muld", muld(c, d));
    pd("divd", divd(c, d));
    pd("divdtiny", divd(c, __builtin_complex(1e-300, 1e-300)));   /* scaled by logb */
    pd("muldnan", muld(__builtin_complex((double)nan, (double)inf), c));

    /* long double: exact cases */
    cl x = __builtin_complex(6.0L * one, 8.0L), y = __builtin_complex(3.0L, 4.0L * one);
    cl q = divl(x, y), p = mull(__builtin_complex(1.0L * one, 1.0L), __builtin_complex(1.0L, -1.0L * one));
    if (__real__ q != 2.0L || __imag__ q != 0.0L) abort();
    if (__real__ p != 2.0L || __imag__ p != 0.0L) abort();
    cl r = mull(__builtin_complex((long double)inf, (long double)nan), y);
    if (!__builtin_isinf(__real__ r) && !__builtin_isinf(__imag__ r)) abort();
    printf("long double ok\n");
    return 42;
}
