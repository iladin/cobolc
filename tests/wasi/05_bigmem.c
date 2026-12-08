// c2cob: --mem=64M
/* musl's malloc (dlmalloc) with 64 MB of memory: it learns the heap's end
 * from __heap_end, which cobolc places from --mem. 40 MB in one block;
 * touch its first and last megabyte (musl's memset runs a byte at a time
 * in COBOL), and qsort 4096 ints at the far end. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int cmp(const void *a, const void *b) {
    unsigned x = *(const unsigned *)a, y = *(const unsigned *)b;
    return (x > y) - (x < y);
}

int main(void) {
    volatile size_t big = 40u << 20;
    unsigned char *p = malloc(big);
    if (!p) { puts("malloc(40 MB) failed"); return 1; }
    memset(p, 0xA5, 1u << 20);
    memset(p + big - (1u << 20), 0xA5, 1u << 20);
    unsigned *v = (unsigned *)(p + big - (1u << 16));
    volatile unsigned n = 1u << 12;
    unsigned x = 12345;
    for (unsigned i = 0; i < n; i++) { x = x * 1103515245u + 12345u; v[i] = x >> 8; }
    qsort(v, n, sizeof *v, cmp);
    int sorted = 1;
    for (unsigned i = 1; i < n; i++) sorted &= v[i - 1] <= v[i];
    printf("sorted=%d last=%02x min=%u\n", sorted, p[big - 1], v[0]);
    free(p);
    return sorted && p != NULL ? 42 : 1;
}
