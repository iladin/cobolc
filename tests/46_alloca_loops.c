/* Stack memory in loops. C says alloca() memory lives until the function
 * returns, so N allocas in a loop must be N distinct, live blocks, all
 * given back at the return. A VLA lives only to the end of its block:
 * clang brackets it with llvm.stacksave/stackrestore, so a loop of 1 KB
 * VLAs 20,000 times (5 MB in all) must not grow the (1 MB) stack. */
#include <stdint.h>
int printf(const char *, ...);

__attribute__((noinline)) static unsigned fill(unsigned char *p, int n, int seed) {
    unsigned s = 0;
    for (int i = 0; i < n; i++) { p[i] = (unsigned char)(seed * 31 + i); s += p[i]; }
    return s;
}

/* 40 allocas of 1 KB, all alive at once, then checked */
__attribute__((noinline)) static int many_allocas(int n, int size) {
    unsigned char *blocks[64];
    unsigned want = 0, got = 0;
    for (int i = 0; i < n; i++) {
        blocks[i] = __builtin_alloca((unsigned)size);
        want += fill(blocks[i], size, i);
    }
    for (int i = 0; i < n; i++)
        for (int j = 0; j < size; j++) got += blocks[i][j];
    int distinct = 1;
    for (int i = 1; i < n; i++)
        if (blocks[i] == blocks[i - 1]) distinct = 0;
    return want == got && distinct;
}

/* 20,000 VLAs of 256 bytes in turn: 5 MB if the stack never came back */
__attribute__((noinline)) static unsigned many_vlas(int rounds, int size) {
    unsigned t = 0;
    uintptr_t first = 0, moved = 0;
    for (int r = 0; r < rounds; r++) {
        unsigned char v[size];
        t += fill(v, size, r);
        if (r == 0) first = (uintptr_t)v;
        else moved |= (uintptr_t)v ^ first;
    }
    return moved ? 0 : t;
}

static volatile uintptr_t where;
__attribute__((noinline)) static uintptr_t here(void) { volatile char c; where = (uintptr_t)&c; return where; }

int main(void) {
    volatile int n = 40, size = 1024, rounds = 20000, vsize = 256;
    uintptr_t before = here();
    int ok = 1;
    /* 200 calls x 40 KB: only fits if each return gives the allocas back */
    for (int k = 0; k < 200; k++) ok &= many_allocas(n, size);
    unsigned t = many_vlas(rounds, vsize);
    uintptr_t after = here();
    printf("allocas %d vlas %u stack %s\n", ok, t, before == after ? "back" : "moved");
    return 42;
}
