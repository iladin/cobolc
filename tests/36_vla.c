/* Dynamic alloca: C99 variable-length arrays, and VLAs inside a loop
 * (clang brackets those with llvm.stacksave / llvm.stackrestore, so the
 * stack doesn't grow per iteration). Found compiling libcob (ROADMAP 23). */
int printf(const char *, ...);

__attribute__((noinline)) long long vla_sum(int n) {
    long long a[n];                          /* alloca i64, i32 %n */
    for (int i = 0; i < n; i++) a[i] = (long long)i * i;
    long long s = 0;
    for (int i = n - 1; i >= 0; i--) s += a[i];
    return s;
}

__attribute__((noinline)) int loop_vlas(int rounds, int len) {
    int total = 0;
    for (int r = 0; r < rounds; r++) {
        char buf[len + r];                   /* a fresh VLA every iteration */
        for (int i = 0; i < len + r; i++) buf[i] = (char)(i + r);
        total += buf[len + r - 1];
    }
    return total;
}

int main(void) {
    volatile int n = 100, rounds = 20000, len = 50;
    long long s = vla_sum(n);
    int t = loop_vlas(rounds, len);          /* 20000 rounds x ~10 KB: needs stackrestore */
    printf("%lld %d\n", s, t);
    return s == 328350 ? 42 : 1;
}
