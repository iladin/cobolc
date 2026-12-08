/* the FNV loop with + instead of ^: what the loop costs without bitwise ops */
int printf(const char *, ...);
__attribute__((noinline)) unsigned mix(unsigned n) {
    unsigned h = 2166136261u;
    for (unsigned i = 0; i < n; i++) h = (h + i) * 16777619u;
    return h;
}
int main(void) { volatile unsigned n = 200000; printf("%u\n", mix(n)); return 42; }
