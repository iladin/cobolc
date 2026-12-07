/* Local arrays, pointers, pointer arithmetic: all on the emulated stack in CC-MEM. */
__attribute__((noinline)) void fill(int *a, int n) {
    for (int i = 0; i < n; i++) a[i] = i * i;
}
__attribute__((noinline)) int sum(const int *p, const int *end) {
    int s = 0;
    while (p != end) s += *p++;
    return s;
}
int main(void) {
    int a[7];
    fill(a, 7);                 /* 0 1 4 9 16 25 36 = 91 */
    int grid[3][4];
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 4; c++)
            grid[r][c] = r * 10 + c;
    return sum(a, a + 7) - 91 + grid[2][3] + grid[1][1] + 8;  /* 0 + 23 + 11 + 8 */
}
