/* IEEE 754 conformance, the hard way: thousands of random float and
   double operations, hashed bit for bit. The expected output was produced
   by the same program compiled natively (x86-64 SSE, -ffp-contract=off).
   Every add, multiply, divide, sqrt and conversion here is done by
   runtime/softfloat.cob with COBOL integer arithmetic. It must match the
   silicon exactly, including subnormals, signed zeros, infinities and
   round-half-to-even. */
int printf(const char *, ...);

typedef unsigned long long u64;
typedef unsigned int u32;
static u64 state = 0x9E3779B97F4A7C15ull;
static u64 next(void) { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state; }

typedef union { double d; u64 u; } D;
typedef union { float f; u32 u; } F;

/* A mix of random bit patterns (anything, including NaN/inf/subnormal)
   and "nice" values, so both the edge cases and the common paths get hit. */
static double gen_d(void) {
    u64 r = next(); D x;
    switch (r & 7) {
    case 0: case 1: x.u = next(); break;
    case 2: x.d = (double)(long long)(next() % 2001) - 1000.0; break;
    case 3: x.u = next() & 0x800FFFFFFFFFFFFFull; break;            /* subnormal */
    case 4: x.u = (next() & 0x800FFFFFFFFFFFFFull) | 0x3FF0000000000000ull; break; /* [1,2) */
    case 5: { u64 e = (next() % 61) + 993; x.u = (next() & 0x800FFFFFFFFFFFFFull) | (e << 52); } break;
    case 6: { static const u64 sp[] = { 0, 0x8000000000000000ull, 0x7FF0000000000000ull,
              0xFFF0000000000000ull, 0x0000000000000001ull, 0x7FEFFFFFFFFFFFFFull,
              0x3FF0000000000000ull, 0x3FE0000000000000ull };
              x.u = sp[next() % 8]; } break;
    default: { u64 e = (next() % 2046) + 1; x.u = (next() & 0x800FFFFFFFFFFFFFull) | (e << 52); } break;
    }
    return x.d;
}
static float gen_f(void) {
    u64 r = next(); F x;
    switch (r & 3) {
    case 0: x.u = (u32)next(); break;
    case 1: x.f = (float)(int)(next() % 2001) - 1000.0f; break;
    case 2: x.u = ((u32)next() & 0x807FFFFFu) | ((u32)(next() % 31 + 112) << 23); break;
    default: x.u = (u32)next() & 0x807FFFFFu; break;
    }
    return x.f;
}

static u64 h = 1469598103934665603ull;
static void mixd(double v) { D x; x.d = v; if (v != v) x.u = 0x7FF8000000000000ull; h = (h ^ x.u) * 1099511628211ull; }
static void mixf(float v)  { F x; x.f = v; if (v != v) x.u = 0x7FC00000u; h = (h ^ x.u) * 1099511628211ull; }
static void mixi(u64 v)    { h = (h ^ v) * 1099511628211ull; }

__attribute__((noinline)) void round_double(int n) {
    for (int i = 0; i < n; i++) {
        double a = gen_d(), b = gen_d();
        mixd(a + b); mixd(a - b); mixd(a * b); mixd(a / b);
        mixd(__builtin_fmod(a, b)); mixd(__builtin_sqrt(a < 0 ? -a : a));
        mixi((a < b) | (a <= b) << 1 | (a == b) << 2 | (a != b) << 3 | (a > b) << 4 | (a >= b) << 5);
        mixf((float)a); mixd((double)(float)b);
        if (a > -9.2e18 && a < 9.2e18) mixi((u64)(long long)a);
        mixd((double)(long long)next()); mixd((double)next());
    }
}
__attribute__((noinline)) void round_float(int n) {
    for (int i = 0; i < n; i++) {
        float a = gen_f(), b = gen_f();
        mixf(a + b); mixf(a - b); mixf(a * b); mixf(a / b);
        mixf(__builtin_fmodf(a, b)); mixf(__builtin_sqrtf(a < 0 ? -a : a));
        mixi((a < b) | (a == b) << 1 | (a > b) << 2);
        mixd((double)a * (double)b);
        if (a > -2.1e9f && a < 2.1e9f) mixi((u64)(int)a);
        mixf((float)(int)next());
    }
}
int main(void) {
    for (int k = 0; k < 4; k++) {
        round_double(150); printf("double round %d: %llx\n", k, h);
        round_float(150);  printf("float  round %d: %llx\n", k, h);
    }
    printf("%.17f %.3f %f\n", 0.1 + 0.2, 1.0 / 3.0, -2.5);
    return 42;
}
