/* Found by Csmith (milestone 19): a packed struct whose bitfield straddles
 * bytes makes clang load and store odd-width integers (i40 here, i72 when
 * wider). LLVM reads and writes only the store size, ceil(N/8) bytes;
 * cobolc read 8 (or 16) and so mixed in the next array element, and
 * forgot to sign-extend. Writes must not touch the neighbours either. */
int printf(const char *, ...);
#pragma pack(1)
struct S0 { unsigned : 29; signed f2 : 11; };
struct S1 { unsigned char tag; signed long long w : 60; unsigned v : 12; };   /* i72 container */
#pragma pack()
struct S0 g[2][4] = { { {-3}, {1023}, {-1024}, {5} }, { {-1}, {0}, {700}, {-700} } };
struct S1 h[3] = { { 1, -5, 4095 }, { 2, 576460752303423487LL, 1 }, { 3, -576460752303423488LL, 2048 } };

__attribute__((noinline)) void poke(int i, int j, int v) { g[i][j].f2 = v; }
__attribute__((noinline)) void pokew(int i, long long w) { h[i].w = w; }

int main(void) {
    volatile int z = 0;
    poke(z + 1, 1, -77);                       /* neighbours [1][0] and [1][2] must survive */
    pokew(z + 1, -123456789012LL);
    for (int i = 0; i < 2; i++) for (int j = 0; j < 4; j++) printf("%d ", g[i + z][j].f2);
    for (int i = 0; i < 3; i++) printf("| %d %lld %u ", h[i + z].tag, (long long)h[i + z].w, h[i + z].v);
    printf("| %d %d\n", (int)sizeof(struct S0), (int)sizeof(struct S1));
    return 42;
}
