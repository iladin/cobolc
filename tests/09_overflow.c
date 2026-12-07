/* Wraparound: the reason every add carries a FUNCTION MOD. */
__attribute__((noinline)) unsigned uadd(unsigned a, unsigned b) { return a + b; }
__attribute__((noinline)) unsigned umul(unsigned a, unsigned b) { return a * b; }
__attribute__((noinline)) unsigned long long mul64(unsigned long long a, unsigned long long b) { return a * b; }
__attribute__((noinline)) signed char narrow(int x) { return (signed char)x; }
__attribute__((noinline)) unsigned char unarrow(int x) { return (unsigned char)x; }
int main(void) {
    int ok = 1;
    ok &= uadd(0xFFFFFFFFu, 2u) == 1u;
    ok &= umul(0x10000u, 0x10000u) == 0u;
    ok &= umul(3000000000u, 3u) == 410065408u;
    ok &= mul64(0xFFFFFFFFFFFFFFFFull, 0xFFFFFFFFFFFFFFFFull) == 1ull;
    ok &= mul64(1ull << 32, 1ull << 32) == 0ull;
    ok &= narrow(200) == -56;
    ok &= unarrow(-1) == 255;
    return ok ? 42 : 1;
}
