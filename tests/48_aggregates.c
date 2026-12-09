/* Whole aggregates as SSA values (insertvalue, extractvalue, load/store,
 * select and freeze of structs and arrays, by-value struct arguments and
 * results): the functions are in 48_aggregates.ll, IR as another front end
 * writes it, since clang's C on wasm32 keeps structs in memory. Plus
 * __builtin_frexp, which C does turn into a { double, i32 } value.
 * Expected output: the same .c and .ll compiled natively by clang. */
#include <stdint.h>
int printf(const char *, ...);

struct Pt { int32_t x; int16_t y; };
struct Rec { int8_t tag; struct Pt pt; int32_t arr[3]; double half; struct { int64_t big; float f; } in; };
struct Wide { __int128 v; int8_t tag; };

int agg_use_divmod(int a, int b);
void agg_rec_build(struct Rec *out, int k);
int64_t agg_rec_sum(struct Rec *p);
int agg_pick(int c, struct Rec *a, struct Rec *b);
void agg_wide(struct Wide *out, int64_t x);

static unsigned long long dbits(double d) { union { double d; unsigned long long u; } x = { d }; return x.u; }
static unsigned fbits(float f) { union { float f; unsigned u; } x = { f }; return x.u; }
__attribute__((noinline)) double fx(double x, int *e) { return __builtin_frexp(x, e); }
__attribute__((noinline)) float fxf(float x, int *e) { return __builtin_frexpf(x, e); }

int main(void) {
    volatile int k = 23, m = -9;
    printf("divmod %d %d %d\n", agg_use_divmod(k * 17, 5), agg_use_divmod(-k, 4), agg_use_divmod(m, -2));

    struct Rec a, b;
    agg_rec_build(&a, k);
    agg_rec_build(&b, m);
    printf("rec %d %d %d [%d %d %d] %.2f %lld %.2f\n", a.tag, a.pt.x, a.pt.y, a.arr[0], a.arr[1], a.arr[2],
           a.half, (long long)a.in.big, a.in.f);
    printf("rec %d %d %d [%d %d %d] %.2f %lld %.2f\n", b.tag, b.pt.x, b.pt.y, b.arr[0], b.arr[1], b.arr[2],
           b.half, (long long)b.in.big, b.in.f);
    printf("sum %lld %lld\n", (long long)agg_rec_sum(&a), (long long)agg_rec_sum(&b));
    printf("pick %d %d\n", agg_pick(k, &a, &b), agg_pick(0, &a, &b));

    struct Wide w;
    agg_wide(&w, (int64_t)m * 1000);
    printf("wide %lld %llu %d\n", (long long)(w.v >> 64), (unsigned long long)w.v, w.tag);

    double ds[] = { 1.0, 0.75, -10.0, 1e-310, 3e300, 0.0, -0.0 };
    for (int i = 0; i < 7; i++) {
        int e = 99;
        double f = fx(ds[i] * (k - 22), &e);
        printf("frexp %016llx %d\n", dbits(f), e);
    }
    float fs[] = { 1.0f, 6.0f, -0.1f, 1e-40f };
    for (int i = 0; i < 4; i++) {
        int e = 99;
        float f = fxf(fs[i] * (float)(k - 22), &e);
        printf("frexpf %08x %d\n", fbits(f), e);
    }
    return 42;
}
