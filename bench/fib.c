/* calls, add, compare: the classic */
int printf(const char *, ...);
__attribute__((noinline)) int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
int main(void) { volatile int n = 25; printf("%d\n", fib(n)); return 42; }
