int printf(const char *, ...);
__attribute__((noinline)) int fact(int n) { return n <= 1 ? 1 : n * fact(n - 1); }
int main(void) {
    printf("%s, %d!\n", "Hello", 1959);
    for (int i = 1; i <= 5; i++) printf("%d! = %d\n", i, fact(i));
    printf("[%5d] [%-5d] [%05d] [%x] [%X] [%c] [%u] [%%]\n", 42, 42, -42, 255, 48879, 'Z', -1);
    char raw[3] = { 'C', 'O', 'B' };                    /* no NUL: %.3s must stop */
    printf("[%.2s] [%5.3s] [%-4s] [%.3s] [%.0s]\n", "hello", "hello", "x", raw, "gone");
    return 42;
}
