/* __builtin_{add,sub,mul}_overflow on __int128 and unsigned __int128:
 * llvm.{s,u}{add,sub,mul}.with.overflow.i128, a {i128, i1} pair.
 * Expected output: clang -O0 on x86-64 (gcc -m32 has no __int128). */
#include <stdint.h>
int printf(const char *, ...);
typedef __int128 s128;
typedef unsigned __int128 u128;
typedef unsigned long long ull;

static ull mix;
static void eat(u128 v, int o) {
    mix = (mix ^ (ull)v ^ (ull)o << 7) * 1099511628211ull;
    mix = (mix ^ (ull)(v >> 64)) * 1099511628211ull;
}
#define OPS(T, P) \
__attribute__((noinline)) int P##add(T a, T b, T *r) { return __builtin_add_overflow(a, b, r); } \
__attribute__((noinline)) int P##sub(T a, T b, T *r) { return __builtin_sub_overflow(a, b, r); } \
__attribute__((noinline)) int P##mul(T a, T b, T *r) { return __builtin_mul_overflow(a, b, r); }
OPS(s128, s)
OPS(u128, u)

static uint64_t seed = 0x2545F4914F6CDD1Dull;
static uint64_t rnd(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return seed; }
static u128 rnd128(void) { u128 v = (u128)rnd() << 64 | rnd(); return v >> (rnd() % 128); }

int main(void) {
    volatile int one = 1;
    s128 smax = (s128)(((u128)1 << 127) - one), smin = -smax - 1;
    u128 umax = ~(u128)0 * (u128)one;
    s128 sv[] = { 0, 1, -1, 2, -2, smax, smin, smax / 2, smin / 2, (s128)1 << 64, -((s128)1 << 63),
                  (s128)3037000499ll * 4294967296ll };
    u128 uv[] = { 0, 1, 2, umax, umax / 2, umax / 2 + 1, (u128)1 << 64, ((u128)1 << 64) - 1, 3 };
    int ns = sizeof sv / sizeof sv[0], nu = sizeof uv / sizeof uv[0];
    int overflows = 0;
    s128 sr; u128 ur;
    for (int i = 0; i < ns; i++)
        for (int j = 0; j < ns; j++) {
            int o;
            o = sadd(sv[i], sv[j], &sr); overflows += o; eat((u128)sr, o);
            o = ssub(sv[i], sv[j], &sr); overflows += o; eat((u128)sr, o);
            o = smul(sv[i], sv[j], &sr); overflows += o; eat((u128)sr, o);
        }
    printf("signed edges %d %016llx\n", overflows, mix);
    mix = 0; overflows = 0;
    for (int i = 0; i < nu; i++)
        for (int j = 0; j < nu; j++) {
            int o;
            o = uadd(uv[i], uv[j], &ur); overflows += o; eat(ur, o);
            o = usub(uv[i], uv[j], &ur); overflows += o; eat(ur, o);
            o = umul(uv[i], uv[j], &ur); overflows += o; eat(ur, o);
        }
    printf("unsigned edges %d %016llx\n", overflows, mix);
    mix = 0; overflows = 0;
    for (int i = 0; i < 500; i++) {
        u128 a = rnd128(), b = rnd128();
        if (rnd() & 1) a = -a;
        int o;
        o = sadd((s128)a, (s128)b, &sr); overflows += o; eat((u128)sr, o);
        o = ssub((s128)a, (s128)b, &sr); overflows += o; eat((u128)sr, o);
        o = smul((s128)a, (s128)b, &sr); overflows += o; eat((u128)sr, o);
        o = uadd(a, b, &ur); overflows += o; eat(ur, o);
        o = usub(a, b, &ur); overflows += o; eat(ur, o);
        o = umul(a, b, &ur); overflows += o; eat(ur, o);
    }
    printf("random %d %016llx\n", overflows, mix);
    /* 35! overflows 128 bits; 34! does not */
    u128 f = 1;
    int k = 2;
    while (!umul(f, (u128)k, &f)) k++;
    printf("first factorial past 128 bits: %d!\n", k);
    return 42;
}
