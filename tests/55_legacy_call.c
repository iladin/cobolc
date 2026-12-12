/* ROADMAP 28: C calls a legacy COBOL program through its own interface.
 *
 * 55_legacy_call.cbl is written the way stored mainframe-era COBOL is:
 * fixed format, LINKAGE groups, a table of records, BY VALUE, RETURNING,
 * ten USING parameters, display and packed numbers. It knows nothing of
 * cobolc. 55_legacy_call.cob adapts: C pointers become BY REFERENCE slices
 * of CC-MEM. So C has to lay out COBOL's data itself, byte for byte:
 *   PIC 9(6)          "004217"          zoned, unsigned: just digits
 *   PIC S9(5)         "0001r"           zoned, signed: the sign overpunches
 *                                       the last digit (GnuCOBOL's ASCII
 *                                       default: negative is 0x70 + digit)
 *   PIC S9(7)V99 COMP-3  00 01 99 99 5C   packed: two digits a byte, sign
 *                                       nibble C (+) or D (-)
 *   PIC 9(4) COMP     00 07             binary, big-endian (COMP). The size follows
 *                                       the digits: PIC 99 COMP is 1 byte under
 *                                       GnuCOBOL's default binary-size (1-2-4-8),
 *                                       2 under IBM's 2-4-8. This test once read 0.
 *   PIC S9(4) COMP-5  07 00             binary, native: little-endian here
 * Expected totals: Python's decimal, ROUND_HALF_UP (COBOL's ROUNDED). */
int printf(const char *, ...);

struct order { char id[6]; char qty[5]; unsigned char price[5]; char code[4]; char filler; };
struct rate  { char code[4]; char pct[4]; };
struct rates { char count[2]; struct rate entry[4]; };

int price_order(struct order *, struct rates *, int tax_bp, char *disc, unsigned char *region,
                char *total, unsigned char *tax, char *msg, short *lines, long long *check);   /* COBOL */

__attribute__((noinline)) static void zoned(char *out, int n, long long v, int is_signed) {
    int neg = v < 0;
    if (neg) v = -v;
    for (int i = n - 1; i >= 0; i--) { out[i] = '0' + v % 10; v /= 10; }
    if (is_signed && neg) out[n - 1] = 0x70 + (out[n - 1] - '0');
}

__attribute__((noinline)) static long long unzoned(const char *in, int n) {
    long long v = 0; int neg = 0;
    for (int i = 0; i < n; i++) {
        int c = (unsigned char)in[i];
        if (c >= 0x70 && c <= 0x79) { neg = 1; c -= 0x40; }   /* 'p'..'y' */
        v = v * 10 + (c - '0');
    }
    return neg ? -v : v;
}

__attribute__((noinline)) static void packed(unsigned char *out, int bytes, long long v) {
    int neg = v < 0;
    if (neg) v = -v;
    out[bytes - 1] = (unsigned char)((v % 10) << 4 | (neg ? 0xD : 0xC)); v /= 10;
    for (int i = bytes - 2; i >= 0; i--) { out[i] = (unsigned char)(v % 10 | (v / 10 % 10) << 4); v /= 100; }
}

__attribute__((noinline)) static long long unpacked(const unsigned char *in, int bytes) {
    long long v = 0;
    for (int i = 0; i < bytes - 1; i++) v = v * 100 + (in[i] >> 4) * 10 + (in[i] & 15);
    v = v * 10 + (in[bytes - 1] >> 4);
    return (in[bytes - 1] & 15) == 0xD ? -v : v;
}

static void text(char *out, const char *s, int n) { for (int i = 0; i < n; i++) out[i] = *s ? *s++ : ' '; }

static struct rates table;
static const char *codes[4] = { "STD ", "BULK", "VIP ", "STAF" };
static const int pcts[4] = { 0, 125, 75, 400 };          /* PIC 9V999: 0.125 is "0125" */

int main(void) {
    volatile int tax_bp = 825;                             /* 8.25% */
    zoned(table.count, 2, 4, 0);
    for (int i = 0; i < 4; i++) { text(table.entry[i].code, codes[i], 4); zoned(table.entry[i].pct, 4, pcts[i], 0); }

    struct { long long id, qty, price_cents; const char *code; char disc; } in[5] = {
        { 4217, 12, 199995, "BULK", 'Y' },
        { 4218, -3, 4999, "STD ", 'N' },                   /* a return: negative quantity */
        { 4219, 1, 1000001, "VIP ", 'Y' },
        { 4220, 7, 333, "STAF", 'Y' },
        { 4221, 2, 100, "GOLD", 'Y' },                     /* no such rate: RC 4 */
    };
    short lines = 0; long long check = 0; unsigned sum = 0;
    for (int i = 0; i < 5; i++) {
        struct order o;
        zoned(o.id, 6, in[i].id, 0);
        zoned(o.qty, 5, in[i].qty, 1);
        packed(o.price, 5, in[i].price_cents);
        text(o.code, in[i].code, 4);
        o.filler = ' ';
        char disc = in[i].disc, total[11], msg[25];
        unsigned char region[2] = { 0, (unsigned char)(i + 7) }, tax[5];   /* COMP is big-endian */
        int rc = price_order(&o, &table, tax_bp, &disc, region, total, tax, msg, &lines, &check);
        msg[24] = 0;
        long long t = unzoned(total, 11), x = unpacked(tax, 5);
        printf("order %lld rc %d total %lld tax %lld [%s] last byte %c\n",
               in[i].id, rc, t, x, msg, total[10]);
        sum = sum * 31 + (unsigned)t + (unsigned)x + (unsigned)rc;
    }
    printf("lines %d check %lld sum %u\n", lines, check, sum);
    return lines == 5 && check == 129817154 ? 42 : 1;
}
