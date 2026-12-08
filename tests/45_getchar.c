/* getchar() in the stand-in libc (no --wasi): bytes in, EOF at the end.
 * Counts lines, words and bytes of 45_getchar.in, and checksums the bytes
 * (some are not ASCII, one is a NUL). */
int getchar(void);
int printf(const char *, ...);
int putchar(int);

int main(void) {
    int c, lines = 0, words = 0, bytes = 0, inword = 0;
    unsigned sum = 0;
    while ((c = getchar()) != -1) {
        bytes++;
        sum = sum * 31 + (unsigned)c;
        if (c == '\n') lines++;
        if (c == ' ' || c == '\n' || c == '\t') inword = 0;
        else if (!inword) { inword = 1; words++; }
        if (lines == 0) putchar(c >= 'a' && c <= 'z' ? c - 32 : c);
    }
    printf("\n%d %d %d %u\n", lines, words, bytes, sum);
    printf("%d\n", getchar());
    return 42;
}
