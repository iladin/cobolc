/* setjmp/longjmp, done the COBOL way: longjmp raises a flag, every frame
   checks it after each CALL and GOBACKs until the frame that called setjmp
   sees its own jump, restores the stack pointer and GO TOs the resume point. */
typedef long long jmp_buf[32];          /* cobolc needs 24 bytes; glibc (native) 200 */
int setjmp(jmp_buf) __attribute__((returns_twice));
void longjmp(jmp_buf, int) __attribute__((noreturn));
int printf(const char *, ...);

static jmp_buf top, inner;
static int depth_seen;

__attribute__((noinline)) void dive(int n, int code) {
    volatile char pad[64];               /* stack the longjmp has to discard */
    pad[0] = (char)n;
    depth_seen = n + pad[0] - n;
    if (n == 0) longjmp(top, code);
    dive(n - 1, code);
}
__attribute__((noinline)) void via_pointer(void (*f)(int, int)) { f(5, 0); }

/* a protected call, the way Lua does error handling */
__attribute__((noinline)) int pcall(void (*f)(int), int arg) {
    jmp_buf *saved = &inner;
    if (setjmp(*saved) == 0) { f(arg); return 0; }
    return -1;
}
__attribute__((noinline)) void may_fail(int x) { if (x > 2) longjmp(inner, 1); printf("ok(%d) ", x); }

int main(void) {
    int r = setjmp(top);
    if (r == 0) { dive(10, 33); printf("not reached\n"); return 1; }
    printf("caught %d at depth %d\n", r, depth_seen);

    volatile int rounds = 0;
    if ((r = setjmp(top)) < 3) { rounds++; dive(4, r + 1); }
    printf("re-armed: r=%d rounds=%d\n", r, rounds);

    if ((r = setjmp(top)) == 0) via_pointer(dive);
    printf("longjmp(..., 0) arrives as %d\n", r);

    int fails = 0;
    for (int i = 0; i < 5; i++) fails += pcall(may_fail, i) != 0;
    printf("\npcall failures: %d\n", fails);

    char probe;                           /* the stack pointer came back intact */
    volatile char *p = &probe; *p = 9;
    return r + fails + rounds + *p + 28 - 1;   /* 1 + 2 + 3 + 9 + 27 */
}
