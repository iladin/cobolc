/* ROADMAP 28: interop with COBOL built under a vendor's settings.
 *
 * 56_vendor_layout.cbl is compiled -fsign=EBCDIC -fnotrunc
 * -fbinary-size=2-4-8 (its first line says so). C writes and reads its
 * record in that layout, not GnuCOBOL's default one:
 *   PIC S9(5)        -12 is "0001K" and +7 is "0000G"; GnuCOBOL's default
 *                    would be "0001r" and "00007"
 *   PIC 99 COMP      2 bytes, big-endian (1 byte by default)
 *   PIC 9(4) COMP    NOTRUNC: 5000 * 3 stays 15000; by default it would be
 *                    cut to the PICTURE's 4 digits, 5000
 * The generated code itself doesn't care: tests/ pass with the same flags
 * (make test-dialects). */
int printf(const char *, ...);

struct post { char qty[5]; char bal[9]; unsigned char count[2]; unsigned char scaled[2]; };
void vendor_post(struct post *);                    /* COBOL */

static const char pos[] = "{ABCDEFGHI", neg[] = "}JKLMNOPQR";

__attribute__((noinline)) static void ebcdic_zoned(char *out, int n, long long v) {
    int is_neg = v < 0;
    if (is_neg) v = -v;
    for (int i = n - 1; i >= 0; i--) { out[i] = '0' + v % 10; v /= 10; }
    out[n - 1] = (is_neg ? neg : pos)[out[n - 1] - '0'];
}

__attribute__((noinline)) static long long ebcdic_unzoned(const char *in, int n) {
    long long v = 0; int is_neg = 0;
    for (int i = 0; i < n; i++) {
        int c = in[i], d = c - '0';
        if (i == n - 1) {
            d = -1;
            for (int k = 0; k < 10; k++) {
                if (c == pos[k]) d = k;
                if (c == neg[k]) { d = k; is_neg = 1; }
            }
            if (d < 0) return 999999999999LL;   /* not an EBCDIC overpunch */
        }
        v = v * 10 + d;
    }
    return is_neg ? -v : v;
}

/* the stand-in printf has no "%.5s" yet: copy out a NUL-terminated field */
static const char *field(const char *p, int n) {
    static char buf[2][16]; static int k;
    k ^= 1;
    for (int i = 0; i < n; i++) buf[k][i] = p[i];
    buf[k][n] = 0;
    return buf[k];
}

static void be16(unsigned char *p, int v) { p[0] = (unsigned char)(v >> 8); p[1] = (unsigned char)v; }
static int unbe16(const unsigned char *p) { return p[0] << 8 | p[1]; }

int main(void) {
    volatile long long qtys[4] = { 7, -12, 0, -99999 };
    struct post r;
    ebcdic_zoned(r.bal, 9, 1000);                   /* 10.00 */
    be16(r.count, 98);
    unsigned ok = 1;
    for (int i = 0; i < 4; i++) {
        ebcdic_zoned(r.qty, 5, qtys[i]);
        be16(r.scaled, 5000 + i);
        printf("qty %s -> ", field(r.qty, 5));
        vendor_post(&r);
        long long bal = ebcdic_unzoned(r.bal, 9);
        printf("bal %s = %lld, count %d, scaled %d\n", field(r.bal, 9), bal, unbe16(r.count), unbe16(r.scaled));
        ok &= unbe16(r.scaled) == 3 * (5000 + i);
    }
    /* bal is cents: 10.00 + 7 - 12 + 0 - 99999 = -99994.00; count 98 -> 102, past 99 (NOTRUNC) */
    return ok && ebcdic_unzoned(r.bal, 9) == -9999400 && unbe16(r.count) == 102 ? 42 : 1;
}
