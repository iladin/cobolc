// c2cob: --mem=32M
/* Milestone 14: more than 4 MB of memory.
 * 24 MB is six times the old CC-MEM, and it reaches past 16 MB (16777216),
 * which is where function-pointer IDs used to start. A heap address must
 * never be mistaken for a function. */
void *malloc(unsigned long);
int printf(const char *, ...);

__attribute__((noinline)) int add(int a, int b) { return a + b; }
int (*volatile fp)(int, int) = add;

int main(void) {
    volatile unsigned n = 24u << 20;
    unsigned char *p = malloc(n);
    if (!p) { printf("malloc failed\n"); return 1; }
    for (unsigned i = 0; i < n; i += 4096) p[i] = (unsigned char)(i >> 12);
    p[n - 1] = 7;                                   /* the very last byte */
    unsigned sum = 0;
    for (unsigned i = 0; i < n; i += 4096) sum += p[i];
    printf("pages=%u sum=%u last=%d\n", n >> 12, sum, p[n - 1]);
    for (unsigned i = 0; i < n; i += 4096)          /* no heap byte is a function */
        if ((void *)(p + i) == (void *)fp) { printf("collision at %u\n", i); return 1; }
    return sum == 783360 && p[n - 1] == 7 ? fp(40, 2) : 1;
}
