/* Milestone 5: function pointers -> function index + EVALUATE dispatch. */
int printf(const char *, ...);
static int add(int a, int b) { return a + b; }
static int mul(int a, int b) { return a * b; }
static int sub(int a, int b) { return a - b; }
int (*ops[])(int, int) = { add, mul, sub };
__attribute__((noinline)) int apply(int (*f)(int, int), int a, int b) { return f(a, b); }
int main(void) {
    int r = 0;
    for (int i = 0; i < 3; i++) r += apply(ops[i], 6, 4);   /* 10 + 24 + 2 */
    printf("%d\n", r);
    return r + 6;
}
