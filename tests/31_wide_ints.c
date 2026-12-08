/* Wide integers (i65..i120), which clang makes for bitfield containers:
 * shifts, and/or/xor, arithmetic and compares on _BitInt(72) and
 * _BitInt(100), against native clang -m32 (gcc has no _BitInt on i386).
 * Plus the Csmith case: an i72 load next to another global must read only
 * its own 9 bytes (it read 16, and T64 * 2^64 overflowed 38 digits). */
int printf(const char *, ...);
#pragma pack(1)
struct S1 { signed f0 : 18; signed f1 : 3; unsigned f7 : 31; unsigned f8 : 14; };
#pragma pack()
static struct S1 zero_s1;                    /* an i72 container, all zero... */
char after[] = "checksum = ";                /* ...with nonzero bytes right after it */
volatile struct S1 vs1 = { -5, 2, 2147483647, 16383 };
typedef unsigned _BitInt(120) u120;
__attribute__((noinline)) void show120(const char *n, u120 v) { printf("%s %08x%08x%08x%08x\n", n, (unsigned)(v >> 96), (unsigned)(v >> 64), (unsigned)(v >> 32), (unsigned)v); }
__attribute__((noinline)) u120 make120(unsigned long long a, unsigned long long b) { return ((u120)a << 64) | b; }
__attribute__((noinline)) u120 twice(u120 v, int k) { return (v << k) + v; }
typedef unsigned _BitInt(72) u72; typedef signed _BitInt(72) s72;
typedef unsigned _BitInt(100) u100;
static unsigned long long s = 88172645463325252ull;
__attribute__((noinline)) unsigned long long rnd(void) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s; }
#define P(name, e) do { u72 _v = (u72)(e); printf("%-6s %016llx%04x\n", name, (unsigned long long)(_v >> 8), (unsigned)(_v & 0xff)); } while (0)
__attribute__((noinline)) void mk(u72 *o) { *o = ((u72)rnd() << 8) ^ (u72)(rnd() & 0xff); }
int main(void) {
    for (int i = 0; i < 6; i++) {
        u72 a, b; mk(&a); mk(&b); unsigned k = rnd() % 72; s72 sa = (s72)a;
        P("a", a); P("and", a & b); P("or", a | b); P("xor", a ^ b); P("not", ~a);
        P("shl", a << k); P("lshr", a >> k); P("ashr", sa >> k);
        P("shl8", a << 8); P("lshr8", a >> 8); P("ashr60", sa >> 60);
        P("add", a + b); P("sub", a - b); P("mul", a * (b & 0xffff));
        u100 c = ((u100)a << 20) | (rnd() & 0xfffff); P("c100", (u72)(c >> 30));
        printf("lt %d slt %d k %u\n", a < b, sa < (s72)b, k);
    }
    printf("zero %d %d %u %u | after %s| vs1 %d %d %u %u\n", zero_s1.f0, zero_s1.f1, zero_s1.f7, zero_s1.f8,
           after, vs1.f0, vs1.f1, vs1.f7, vs1.f8);
    vs1.f8 = 1234; vs1.f0 = -77;
    volatile unsigned long long hi = 0x01e60a64ull << 24, lo = 0x123456789abcdefull;
    u120 x = make120(hi, lo);
    show120("x", x); show120("lshr89", x >> 89); show120("shl20", x << 20); show120("twice", twice(x, 3));
    printf("f5 %u\n", (unsigned)(x >> 89) & 0xffffff);
    printf("vs1 %d %d %u %u\n", vs1.f0, vs1.f1, vs1.f7, vs1.f8);
    return 42;
}
