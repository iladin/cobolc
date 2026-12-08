/* Packed bitfield structs wider than 128 bits. clang loads and stores the
 * whole container as one integer (i136, i168, ...) and gets each field out
 * with shl/ashr/lshr/trunc, and writes one back with and/or. Csmith makes
 * these all the time; COMP-3 stops at 38 digits (~i126), so cobolc keeps
 * such values as raw bytes. Expected output: gcc -m32. */
#include <stdint.h>
int printf(const char *, ...);

#pragma pack(push)
#pragma pack(1)
struct S1 {            /* 162 bits: an i168 container */
    unsigned f0 : 9;
    unsigned f1 : 12;
    unsigned f2 : 28;
    signed f3 : 24;
    unsigned f4 : 22;
    signed f5 : 20;
    unsigned f6 : 21;
    signed f7 : 15;
    unsigned f8 : 11;
};
struct S2 {            /* 132 bits: an i136 container */
    signed a : 31;
    signed b : 31;
    unsigned c : 30;
    signed d : 25;
    unsigned e : 15;
};
#pragma pack(pop)

static volatile struct S1 g1 = {17, 37, 5698, -2754, 1615, -451, 884, -85, 13};
static volatile struct S2 g2 = {-123456789, 987654321, 0x2abcdef1, -1234567, 32767};
static volatile struct S2 g3 = {1, -1, 0, -16777216, 1};

static uint32_t h = 2166136261u;
static void mix(uint32_t v) { h = (h ^ v) * 16777619u; printf("%u ", v); }

__attribute__((noinline)) static void dump(void) {
    mix(g1.f0); mix(g1.f1); mix(g1.f2); mix((uint32_t)g1.f3); mix(g1.f4);
    mix((uint32_t)g1.f5); mix(g1.f6); mix((uint32_t)g1.f7); mix(g1.f8); printf("\n");
    mix((uint32_t)g2.a); mix((uint32_t)g2.b); mix(g2.c); mix((uint32_t)g2.d); mix(g2.e); printf("\n");
}

__attribute__((noinline)) static int same(void) {
    return g2.a == g3.a && g2.b == g3.b && g2.c == g3.c && g2.d == g3.d && g2.e == g3.e;
}

int main(void) {
    dump();
    for (int i = 0; i < 5; i++) {
        g1.f3 = g1.f3 * 3 - i;          /* read-modify-write of one field */
        g1.f7 += 1000;
        g1.f2 ^= 0x5555555u;
        g1.f8 = g1.f0 + g1.f6;
        g2.d = -g2.d >> 1;
        g2.a = g2.b + i;
        g2.e--;
        dump();
    }
    g3 = g2;
    printf("same %d\n", same());
    g3.c ^= 1;
    printf("same %d\nhash %u\n", same(), h);
    return 42;
}
