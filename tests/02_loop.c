/* Loops and arithmetic. noinline keeps clang from solving it at compile time. */
__attribute__((noinline)) int sum_odds(int n) {
    int s = 0;
    for (int i = 0; i < n; i++) s += 2 * i + 1;
    return s;
}
int main(void) { return sum_odds(10) - 58; }   /* 100 - 58 */
