/* Bitwise ops, done by cobolc_bitop with MOD 2 and division. */
__attribute__((noinline)) unsigned popcount(unsigned x) {
    unsigned n = 0;
    while (x) { n += x & 1; x >>= 1; }
    return n;
}
__attribute__((noinline)) int mix(int a, int b) { return (a & b) | (a ^ b); }  /* == a | b */
int main(void) {
    int ok = 1;
    ok &= popcount(0xFFFFFFFFu) == 32;
    ok &= popcount(0x80000001u) == 2;
    ok &= mix(12, 10) == 14;
    ok &= (~5) == -6;
    ok &= (-16 >> 2) == -4;                     /* arithmetic shift floors */
    ok &= ((unsigned)-16 >> 28) == 15;          /* logical shift */
    ok &= (1u << 31) == 0x80000000u;
    ok &= (-7 / 2) == -3 && (-7 % 2) == -1;     /* C truncates toward zero */
    ok &= (7u / 2u) == 3 && (0xFFFFFFFFu % 10u) == 5;
    return ok ? 42 : 1;
}
