// c2cob: --wasi
/* Milestone 16: files. The current directory is preopened as fd 3, and
 * path_open / fd_read / fd_write / fd_seek become GnuCOBOL byte-stream
 * file calls. Write, append, read back, seek, rename, delete. */
#include <stdio.h>
#include <string.h>
#include <errno.h>

int main(void) {
    FILE *f = fopen("ledger.txt", "w");
    if (!f) { perror("fopen w"); return 1; }
    for (int i = 1; i <= 5; i++) fprintf(f, "entry %d: %d\n", i, i * i);
    fclose(f);

    f = fopen("ledger.txt", "a");
    fputs("balance: 55\n", f);
    fclose(f);

    f = fopen("ledger.txt", "r");
    char line[64]; int n = 0;
    while (fgets(line, sizeof line, f)) n++;
    long size = ftell(f);
    fseek(f, 9, SEEK_SET);
    int c = fgetc(f);                       /* "entry 1: 1": byte 9 is '1' */
    fclose(f);
    printf("lines=%d size=%ld byte9=%c\n", n, size, c);

    if (rename("ledger.txt", "ledger.old") != 0) { perror("rename"); return 1; }
    if (remove("ledger.old") != 0) { perror("remove"); return 1; }
    f = fopen("ledger.old", "r");
    printf("gone=%d enoent=%d\n", f == NULL, errno == ENOENT);
    return n == 6 && size == 69 && c == '1' && !f ? 42 : 1;
}
