// c2cob: --wasi
/* Milestone 15: stdin. `wc`, byte-exact: tabs, CRs, and a last line with
 * no newline must all survive (COBOL's ACCEPT is line-oriented and would
 * eat them; fd_read needs a real byte stream). Input: 25_stdin.in. */
#include <stdio.h>
#include <ctype.h>

int main(void) {
    unsigned long lines = 0, words = 0, bytes = 0, hash = 5381;
    int c, inword = 0;
    while ((c = getchar()) != EOF) {
        bytes++;
        hash = hash * 33 + (unsigned char)c;
        if (c == '\n') lines++;
        if (isspace(c)) inword = 0;
        else if (!inword) { inword = 1; words++; }
    }
    printf("%lu %lu %lu %08lx\n", lines, words, bytes, hash & 0xffffffffUL);
    return bytes > 0 && !ferror(stdin) ? 42 : 1;
}
