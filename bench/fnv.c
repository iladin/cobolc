/* FNV-1a: one xor and one multiply per step. The xor is the expensive part. */
int printf(const char *, ...);
__attribute__((noinline)) unsigned fnv(unsigned n) {
    unsigned h = 2166136261u;
    for (unsigned i = 0; i < n; i++) h = (h ^ i) * 16777619u;
    return h;
}
int main(void) { volatile unsigned n = 200000; printf("%u\n", fnv(n)); return 42; }
