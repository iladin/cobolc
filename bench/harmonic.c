/* softfloat: fdiv + fadd + sitofp per step */
int printf(const char *, ...);
__attribute__((noinline)) double harmonic(int n) { double s = 0; for (int i = 1; i <= n; i++) s += 1.0 / i; return s; }
int main(void) { volatile int n = 20000; printf("%.6f\n", harmonic(n)); return 42; }
