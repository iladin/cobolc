/* Found by Csmith (milestone 19): a global array of a struct with
 * bitfields (including an unnamed padding bitfield) makes clang emit
 * nested *literal* struct types whose text is longer than 256 bytes, and
 * cobolc's type buffers silently cut them off (128 bytes for a field's
 * type). The struct then had the wrong layout. Reduced with creduce. */
int printf(const char *, ...);
struct S1 {
    signed a : 18;
    signed : 3;
    signed b : 14;
    unsigned c : 23;
    signed d : 17;
} e[5][6][8] = { { { { -5, 1234, 777, -42 }, { 1, -1, 1, -1 } }, { { 0, 0, 8388607, 65535 } } },
                 { { { 131071, -8192, 0, -65536 } } } };

__attribute__((noinline)) int sum(int i, int j, int k) { return e[i][j][k].a + e[i][j][k].b + (int)e[i][j][k].c + e[i][j][k].d; }

int main(void) {
    volatile int z = 0;
    int t = 0;
    for (int i = 0; i < 5; i++) for (int j = 0; j < 6; j++) for (int k = 0; k < 8; k++) t = t * 31 + sum(i + z, j, k);
    printf("%d %d %d %d\n", sum(z, 0, 0), sum(z, 0, 1), sum(z, 1, 0), t);
    return 42;
}
