/* Arrays of packed bitfield structs whose storage clang declares as one
 * wide integer: { i192 } for a 24-byte struct. Such an integer is 24 bytes
 * in wasm32's data layout (multiples of 8 past i64); cobolc computed
 * "(n + 7) / 8 * 8", which COBOL evaluates without truncating, and made
 * it 31, then 32: g[1] was read 8 bytes too far. Found by Csmith (seed
 * 4100). Expected output: gcc -m32. */
#include <stdint.h>
int printf(const char *, ...);

#pragma pack(1)
struct A {   /* 185 bits: 24 bytes, i192 */
    unsigned f0 : 16; signed f1 : 5; signed f2 : 19; signed f3 : 19; unsigned f4 : 22;
    unsigned f5 : 21; signed f6 : 31; unsigned f7 : 24; signed f8 : 28;
};
struct B {   /* 136 bits: 17 bytes */
    unsigned f0 : 31; signed f1 : 31; unsigned f2 : 31; signed f3 : 31; unsigned f4 : 12;
};
struct C {   /* 160 bits: 20 bytes */
    signed f0 : 30; unsigned f1 : 30; signed f2 : 30; unsigned f3 : 30; signed f4 : 30; unsigned f5 : 10;
};
#pragma pack()

static struct A ga[5] = { {230, -1, -211, -717, 776, 458, 7098, 2716, 4160},
                          {231, -2, -212, -718, 777, 459, 7099, 2717, 4161} };
static struct B gb[4] = { {1, -2, 3, -4, 5}, {100000, -200000, 300000, -400000, 4000} };
static struct C gc[4] = { {-1, 2, -3, 4, -5, 6}, {-100000, 200000, -300000, 400000, -500000, 600} };

int main(void) {
    volatile int n = 5;
    uint32_t sum = 0;
    for (int i = 0; i < n; i++) {
        ga[i].f8 += i * 3;
        printf("a%d %u %d %d %d %u %u %d %u %d\n", i, ga[i].f0, ga[i].f1, ga[i].f2, ga[i].f3, ga[i].f4,
               ga[i].f5, ga[i].f6, ga[i].f7, ga[i].f8);
    }
    for (int i = 0; i < n - 1; i++) {
        gb[i].f3 -= i;
        gc[i].f4 += i;
        printf("b%d %u %d %u %d %u\n", i, gb[i].f0, gb[i].f1, gb[i].f2, gb[i].f3, gb[i].f4);
        printf("c%d %d %u %d %u %d %u\n", i, gc[i].f0, gc[i].f1, gc[i].f2, gc[i].f3, gc[i].f4, gc[i].f5);
        sum += (uint32_t)(uintptr_t)&gb[i] - (uint32_t)(uintptr_t)&gb[0];
        sum += (uint32_t)(uintptr_t)&gc[i] - (uint32_t)(uintptr_t)&gc[0];
    }
    printf("sizes %d %d %d %u\n", (int)sizeof(struct A), (int)sizeof(struct B), (int)sizeof(struct C), sum);
    return 42;
}
