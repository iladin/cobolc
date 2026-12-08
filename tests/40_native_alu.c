/* The native ALU (EMIT-NATIVE-ARITH): GnuCOBOL compiles SET index, ADD int TO
 * and reference-modification offsets to plain C, and cobolc builds i8/i16/i32
 * add, sub, mul, div, rem and shifts out of those, plus i64 mul and sdiv for
 * small operands. Every operation here, at every width, against edge values.
 * The expected output is gcc -m32's. */
#include <stdint.h>
int printf(const char *, ...);

#define NI __attribute__((noinline))
NI uint32_t add32(uint32_t a, uint32_t b) { return a + b; }
NI uint32_t sub32(uint32_t a, uint32_t b) { return a - b; }
NI int32_t addnsw(int32_t a, int32_t b) { return a + b; }
NI uint32_t sublit(uint32_t b) { return 7u - b; }
NI uint32_t mulv32(uint32_t a, uint32_t b) { return a * b; }
NI int32_t mulnsw(int32_t a, int32_t b) { return a * b; }
NI uint32_t mul12(uint32_t a) { return a * 12u; }
NI uint32_t mulm7(uint32_t a) { return a * (uint32_t)-7; }
NI uint32_t mulbig(uint32_t a) { return a * 2654435761u; }
NI uint32_t shl3(uint32_t a) { return a << 3; }
NI uint32_t shl13(uint32_t a) { return a << 13; }
NI uint32_t shl29(uint32_t a) { return a << 29; }
NI uint32_t shlv(uint32_t a, int s) { return a << s; }
NI uint32_t onel(int s) { return 1u << s; }
NI uint32_t lshr1(uint32_t a) { return a >> 1; }
NI uint32_t lshr19(uint32_t a) { return a >> 19; }
NI uint32_t lshr31(uint32_t a) { return a >> 31; }
NI int32_t ashr5(int32_t a) { return a >> 5; }
NI int32_t ashr31(int32_t a) { return a >> 31; }
NI uint32_t lshrv(uint32_t a, int s) { return a >> s; }
NI int32_t ashrv(int32_t a, int s) { return a >> s; }
NI int32_t sdiv32(int32_t a, int32_t b) { return a / b; }
NI int32_t srem32(int32_t a, int32_t b) { return a % b; }
NI uint32_t udiv32(uint32_t a, uint32_t b) { return a / b; }
NI uint32_t urem32(uint32_t a, uint32_t b) { return a % b; }
NI int32_t sdiv7(int32_t a) { return a / 7; }
NI int32_t sdivm3(int32_t a) { return a / -3; }
NI uint32_t udivk(uint32_t a) { return 0xFFFFFFFFu / a; }
NI int16_t add16(int16_t a, int16_t b) { return (int16_t)(a + b); }
NI uint16_t mul16(uint16_t a, uint16_t b) { return (uint16_t)(a * b); }
NI int16_t ashr16(int16_t a, int s) { return (int16_t)(a >> s); }
NI uint16_t div16(uint16_t a, uint16_t b) { return (uint16_t)(a / b); }
NI int8_t mul8(int8_t a, int8_t b) { return (int8_t)(a * b); }
NI int8_t sdiv8(int8_t a, int8_t b) { return (int8_t)(a / b); }
NI uint8_t shl8(uint8_t a, int s) { return (uint8_t)(a << s); }
NI int64_t add64(int64_t a) { return a + 123456; }
NI int64_t sub64(int64_t a) { return a - 2147483647; }
NI int64_t mul64(int64_t a, int64_t b) { return a * b; }
NI uint64_t umul64(uint64_t a, uint64_t b) { return a * b; }
NI int64_t sdiv64(int64_t a, int64_t b) { return a / b; }
NI uint64_t addw64(uint64_t a, uint64_t b) { return a + b; }
NI uint64_t subw64(uint64_t a, uint64_t b) { return a - b; }
NI uint64_t subl64(uint64_t b) { return 0x123456789abcdefull - b; }
NI int64_t addbig(int64_t a) { return a + 0x7000000000ll; }
NI uint64_t fnv64(uint64_t h, uint8_t c) { return (h ^ c) * 1099511628211ull; }
NI int32_t fixedmul(int32_t a, int32_t b) { return (int32_t)(((int64_t)a * b) >> 16); }
NI int32_t fixeddiv(int32_t a, int32_t b) { return (int32_t)(((int64_t)a << 16) / b); }

NI uint32_t rotl5(uint32_t a) { return (a << 5) | (a >> 27); }
NI uint32_t rotr8(uint32_t a) { return (a >> 8) | (a << 24); }
NI uint32_t rotl30(uint32_t a) { return (a << 30) | (a >> 2); }
NI uint32_t funnel(uint32_t a, uint32_t b) { return (a << 11) | (b >> 21); }
/* variable rotates are llvm.fshr / fshl: fshr was once computed as fshl */
NI uint32_t rotrv(uint32_t a, uint32_t s) { return (a >> (s & 31)) | (a << ((32 - s) & 31)); }
NI uint32_t rotlv(uint32_t a, uint32_t s) { return (a << (s & 31)) | (a >> ((32 - s) & 31)); }
NI uint32_t umin(uint32_t a, uint32_t b) { return a < b ? a : b; }
NI uint32_t umax(uint32_t a, uint32_t b) { return a > b ? a : b; }
NI uint32_t uclamp(uint32_t a) { return a > 2048u ? 2048u : a; }
NI int32_t sel(int32_t a) { return a < 0 ? 1234567 : -7654321; }

struct rec { int32_t a; int16_t b[5]; int64_t c; };
NI int32_t gep(struct rec *r, int32_t i, int32_t j) { return r[i].b[j] + (int32_t)r[j - 1].c; }
NI int32_t gep64(int32_t *p, int64_t i) { return p[i]; }

static uint32_t h = 2166136261u;
static void mix(uint32_t v) { h = (h ^ v) * 16777619u; }
static void mix64(uint64_t v) { mix((uint32_t)v); mix((uint32_t)(v >> 32)); }

int main(void) {
    static volatile uint32_t vals[] = { 0, 1, 2, 3, 7, 255, 256, 65535, 65536, 0x7fffffffu,
        0x80000000u, 0x80000001u, 0xfffffffeu, 0xffffffffu, 0x12345678u, 0xdeadbeefu, 1000000007u };
    const int n = sizeof vals / sizeof vals[0];
    for (int i = 0; i < n; i++) {
        uint32_t x = vals[i];
        int32_t sx = (int32_t)x;
        mix(lshr1(x)); mix(lshr19(x)); mix(lshr31(x)); mix((uint32_t)ashr5(sx)); mix((uint32_t)ashr31(sx));
        mix(shl3(x)); mix(shl13(x)); mix(shl29(x)); mix(mul12(x)); mix(mulm7(x)); mix(mulbig(x));
        mix(rotl5(x)); mix(rotr8(x)); mix(rotl30(x)); mix(uclamp(x)); mix((uint32_t)sel(sx));
        mix(sublit(x)); mix(udivk(x | 1u)); mix((uint32_t)sdiv7(sx)); mix((uint32_t)sdivm3(sx));
        for (int s = 0; s < 32; s += 3) {
            mix(rotrv(x, (uint32_t)s)); mix(rotlv(x, (uint32_t)s));
            mix(shlv(x, s)); mix(onel(s)); mix(lshrv(x, s)); mix((uint32_t)ashrv(sx, s));
        }
        mix((uint32_t)ashr16((int16_t)x, i % 16)); mix(shl8((uint8_t)x, i % 8));
        for (int j = 0; j < n; j++) {
            uint32_t y = vals[j];
            int32_t sy = (int32_t)y;
            mix(add32(x, y)); mix(sub32(x, y)); mix(mulv32(x, y));
            mix(funnel(x, y)); mix(umin(x, y)); mix(umax(x, y));
            if ((sx > 0 && sy > 0 && sx <= 0x7fffffff - sy) || (sx < 0 && sy < 0 && sx >= -0x7fffffff - 1 - sy)
                || (sx >= 0) != (sy >= 0))
                mix((uint32_t)addnsw(sx, sy));
            if (sx > -46341 && sx < 46341 && sy > -46341 && sy < 46341)
                mix((uint32_t)mulnsw(sx, sy));
            if (y != 0) {
                mix(udiv32(x, y)); mix(urem32(x, y));
                if (!(sx == (int32_t)0x80000000u && sy == -1)) { mix((uint32_t)sdiv32(sx, sy)); mix((uint32_t)srem32(sx, sy)); }
            }
            mix((uint32_t)add16((int16_t)x, (int16_t)y)); mix(mul16((uint16_t)x, (uint16_t)y));
            if ((uint16_t)y != 0) mix(div16((uint16_t)x, (uint16_t)y));
            mix((uint32_t)mul8((int8_t)x, (int8_t)y));
            if ((int8_t)y != 0 && !((int8_t)x == -128 && (int8_t)y == -1)) mix((uint32_t)sdiv8((int8_t)x, (int8_t)y));
            mix64((uint64_t)mul64(sx, sy)); mix64(umul64((uint64_t)x << 20, (uint64_t)y << 20));
            uint64_t X = ((uint64_t)x << 32) | y, Y = ((uint64_t)y << 32) | (x ^ 0x5a5a5a5au);
            mix64(addw64(X, Y)); mix64(subw64(X, Y)); mix64(umul64(X, Y)); mix64(subl64(X)); mix64((uint64_t)addbig((int64_t)X));
            mix64(fnv64(X, (uint8_t)y));
            if (sy != 0) mix64((uint64_t)sdiv64((int64_t)sx << 16, sy));
            mix((uint32_t)fixedmul(sx, sy));
            if (sy != 0 && (sx < 0 ? -(int64_t)sx : sx) >> 14 < (sy < 0 ? -(int64_t)sy : sy)) mix((uint32_t)fixeddiv(sx, sy));
        }
        mix64((uint64_t)add64((int64_t)sx * 3)); mix64((uint64_t)sub64((int64_t)sx * 5));
        mix64((uint64_t)mul64((int64_t)sx << 33, 3));
        mix64((uint64_t)sdiv64(-((int64_t)x << 31), 7)); mix64((uint64_t)sdiv64((int64_t)0x7fffffffffffffffll, sx | 1));
        if (i % 4 == 0) printf("%u %d %u %d %u\n", lshr19(x), ashr5(sx), mulv32(x, x), sdiv7(sx), h);
    }
    struct rec r[6];
    for (int i = 0; i < 6; i++) { r[i].a = i; r[i].c = 1000 + i; for (int j = 0; j < 5; j++) r[i].b[j] = (int16_t)(i * 10 - j); }
    static int32_t arr[8] = { 10, 11, 12, 13, 14, 15, 16, 17 };
    int32_t g = gep(r, 2, 3) + gep(r + 4, -1, 1) + gep64(arr + 6, -3) + gep64(arr, 5);
    printf("gep %d\nhash %u\n", g, h);
    return h == 0 ? 1 : 42;
}
