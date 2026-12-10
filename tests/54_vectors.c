/* Milestone 27: vectors (GCC's vector extensions, which clang shares).
 *
 * A <N x T> value is N scalar leaves, like a struct (DESIGN.md §6g), and an
 * element-wise operation is N scalar ones. The shapes gcc's torture suite
 * uses: vector globals and constants, loads and stores, arithmetic, shifts,
 * division, compares (all-ones masks) and blends by mask, element
 * access by constant and by variable index, __builtin_shufflevector,
 * vectors reinterpreted as integers and as other vectors, <1 x T>, and
 * vectors by value through calls and returns. Anything that can overflow
 * is unsigned (signed overflow is undefined for vectors too). Expected
 * output: gcc and clang on x86-64 agree (gcc -m32 makes fops()[0] a NaN,
 * SSE math or not). */
int printf(const char *, ...);

typedef int v4si __attribute__((vector_size(16)));
typedef unsigned v4su __attribute__((vector_size(16)));
typedef short v8hi __attribute__((vector_size(16)));
typedef unsigned short v8hu __attribute__((vector_size(16)));
typedef signed char v16qi __attribute__((vector_size(16)));
typedef unsigned char v16qu __attribute__((vector_size(16)));
typedef unsigned char v4qu __attribute__((vector_size(4)));
typedef int v2si __attribute__((vector_size(8)));
typedef long long v2di __attribute__((vector_size(16)));
typedef unsigned long long v2du __attribute__((vector_size(16)));
typedef float v4sf __attribute__((vector_size(16)));
typedef double v2df __attribute__((vector_size(16)));
typedef int v1si __attribute__((vector_size(4)));

v4si g = { 150, -100, 7, 2147483647 };
v8hi gh = { 1, -2, 3, -4, 5, -6, 7, -32768 };
v2si garr[2] = { { 1, 2 }, { 3, 4 } };

static unsigned long long mix;
static void eat(unsigned long long v) { mix = (mix ^ v) * 1099511628211ull; }
#define EAT4(v) do { for (int i_ = 0; i_ < 4; i_++) eat((unsigned)(v)[i_]); } while (0)

__attribute__((noinline)) v4su arith(v4su a, v4su b) {
    return ((a + b) * (a - b) ^ (a & b)) | (a >> 3) << 1;
}
__attribute__((noinline)) v4su udiv(v4su a, v4su b) { return a / b + a % b; }
__attribute__((noinline)) v4si sdiv(v4si a, v4si b) { return a / b - a % b; }
__attribute__((noinline)) v4su shifts(v4si a, v4si n) { return ((v4su)a << (v4su)n) + (v4su)(a >> n) + (v4su)(a >> 31); }
__attribute__((noinline)) v8hu wrap16(v8hu a, v8hu b) { return a * b + a; }
__attribute__((noinline)) v16qu bytes(v16qi a) { return (v16qu)a * (v16qu)a - (v16qu)(a >> 1); }
__attribute__((noinline)) v4si cmp(v4si a, v4si b) { return (a < b) + (a == b) * 2 - (a >= b) * 4; }
__attribute__((noinline)) v4si pick(v4si a, v4si b) { v4si m = a > b; return (a & m) | (b & ~m); }
__attribute__((noinline)) int get(v4si a, int i) { return a[i & 3]; }
__attribute__((noinline)) v4si set(v4si a, int i, int x) { a[i & 3] = x; return a; }
__attribute__((noinline)) v4si shuf(v4si a, v4si b) { return __builtin_shufflevector(a, b, 7, 0, 5, 2); }
__attribute__((noinline)) v4si rev(v4si a) { return __builtin_shufflevector(a, a, 3, 2, 1, 0); }
__attribute__((noinline)) long long as_int(v2si a) { return (long long)a; }
__attribute__((noinline)) v2si from_int(long long x) { return (v2si)x; }
__attribute__((noinline)) unsigned pack(v4qu a) { return (unsigned)(a + 1); }
__attribute__((noinline)) v8hi recast(v4si a) { return (v8hi)a; }
__attribute__((noinline)) v1si one(v1si a) { return a * 3 + 1; }
__attribute__((noinline)) v4sf fops(v4sf a, v4sf b) { return a * b + a / b - (v4sf){ 0.5f, 1, 2, 4 }; }
__attribute__((noinline)) v2df dops(v2df a, v2df b) { return a * a - b; }
__attribute__((noinline)) v4si fcmp(v4sf a, v4sf b) { return a < b; }
__attribute__((noinline)) v2du wide(v2di a, v2di b) { return (v2du)a * (v2du)b + (v2du)(a >> 7); }
__attribute__((noinline)) v4si splat(int x) { return (v4si){ x, x, x, x } + 1; }
__attribute__((noinline)) v4si vload(const v4si *p, int k) { return p[k] + p[k + 1]; }
__attribute__((noinline)) void vstore(v4si *p, v4si v) { *p = v * 2; }

int main(void) {
    v4si a = g, b = { 3, 9, -7, 5 };
    v4si arr[3] = { { 1, 2, 3, 4 }, { 10, 20, 30, 40 }, { 0 } };
    v4sf fa = { 1.5f, -2.25f, 3.0f, 1e10f }, fb = { 0.5f, 4.0f, -3.0f, 3.0f };
    v2df da = { 1.0 / 3, -2.5 }, db = { 0.25, 1e-300 };
    v2di wa = { 0x123456789abcdefLL, -9 }, wb = { 1000003, 1LL << 40 };
    v4qu q = { 255, 1, 2, 3 };
    v1si o = { 41 };

    EAT4(arith((v4su)a, (v4su)b));
    EAT4(udiv((v4su)a, (v4su)b));
    EAT4(sdiv(a, b));
    EAT4(shifts(a, (v4si){ 0, 1, 15, 31 }));
    for (int i = 0; i < 8; i++) eat(wrap16((v8hu)gh, (v8hu)gh + 3)[i]);
    v16qu c = bytes((v16qi){ 1, -1, 127, -128, 64, 3, 5, 9, 11, -13, 17, 19, 23, 29, -31, 37 });
    for (int i = 0; i < 16; i++) eat(c[i]);
    EAT4(cmp(a, b));
    EAT4(pick(a, b));
    for (int i = 0; i < 6; i++) eat(get(a, i));
    EAT4(set(a, 6, 42));
    EAT4(shuf(a, b));
    EAT4(rev(b));
    eat(as_int(garr[1]));
    v2si fi = from_int(0x7fffffff80000001LL);
    eat(fi[0]); eat(fi[1]);
    eat(pack(q));
    v8hi r = recast(a);
    for (int i = 0; i < 8; i++) eat((unsigned short)r[i]);
    eat(one(o)[0]);
    printf("ints %016llx\n", mix);

    v4sf f = fops(fa, fb);
    printf("float %.9g %.9g %.9g %.9g\n", f[0], f[1], f[2], f[3]);
    v2df d = dops(da, db);
    printf("double %.17g %.17g\n", d[0], d[1]);
    v4si m = fcmp(fa, fb);
    printf("fcmp %d %d %d %d\n", m[0], m[1], m[2], m[3]);
    v2du w = wide(wa, wb);
    printf("wide %llu %llu\n", w[0], w[1]);
    v4si s = splat(-6);
    printf("splat %d %d %d %d\n", s[0], s[1], s[2], s[3]);
    v4si l = vload(arr, 0);
    vstore(&arr[2], l);
    printf("memory %d %d %d %d\n", arr[2][0], arr[2][1], arr[2][2], arr[2][3]);
    printf("global %d %d\n", g[3], gh[7]);
    return mix == 0 ? 1 : 42;
}
