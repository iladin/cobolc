/* A tour of the REAL C library (musl, via wasi-libc), compiled to COBOL:
   printf's float formatting, snprintf, malloc/realloc/free, qsort with a
   comparator callback, strtol/strtod, and the string functions. Expected
   output comes from the same program compiled natively against glibc. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

static int by_len_then_alpha(const void *a, const void *b) {
    const char *x = *(const char *const *)a, *y = *(const char *const *)b;
    size_t lx = strlen(x), ly = strlen(y);
    return lx != ly ? (int)lx - (int)ly : strcmp(x, y);
}

int main(void) {
    printf("[%d] [%5d] [%-5d|] [%05d] [%x] [%#o] [%+d] [%lld]\n",
           42, 42, 42, -42, 3054, 8, 7, -9000000000LL);
    printf("[%f] [%.3f] [%e] [%.2e] [%g] [%g] [%g] [%10.4f]\n",
           3.14159265358979, 2.0 / 3.0, 6.02214076e23, 1.0 / 3.0, 0.0001, 1e20, 100.0, -1.5);
    printf("[%s] [%10s] [%-10s|] [%.3s] [%c] [%%]\n", "COBOL", "right", "left", "truncate", 'Z');

    char buf[64];
    int n = snprintf(buf, sizeof buf, "%s-%04d-%.1f", "PIC", 9, 99.95);
    printf("snprintf: \"%s\" (%d)\n", buf, n);

    const char *words[] = { "PERFORM", "GO", "MOVE", "ALTER", "COMPUTE", "IF", "STOP", "RUN" };
    size_t nw = sizeof words / sizeof *words;
    const char **w = malloc(nw * sizeof *w);
    memcpy(w, words, nw * sizeof *w);
    qsort(w, nw, sizeof *w, by_len_then_alpha);
    for (size_t i = 0; i < nw; i++) printf("%s%c", w[i], i + 1 < nw ? ' ' : '\n');

    int *v = NULL; size_t cap = 0, len = 0;
    for (int i = 1; i <= 100; i++) {
        if (len == cap) { cap = cap ? cap * 2 : 4; v = realloc(v, cap * sizeof *v); }
        v[len++] = i * i;
    }
    long sum = 0; for (size_t i = 0; i < len; i++) sum += v[i];
    printf("sum of squares 1..100 = %ld (cap %zu)\n", sum, cap);
    free(v); free(w);

    char *end;
    long hex = strtol("  0x7FfF tail", &end, 0);
    double d = strtod("-12.5e-1xyz", &end);
    printf("strtol=%ld strtod=%g rest=\"%s\" atoi=%d\n", hex, d, end, atoi("  -77abc"));

    char s[32];
    strcpy(s, "identification");
    for (char *p = s; *p; p++) *p = (char)toupper((unsigned char)*p);
    strcat(s, " DIVISION");
    printf("%s | %zu | %s | %d\n", s, strlen(s), strchr(s, 'D'), memcmp("abc", "abd", 3) < 0);
    return 42;
}
