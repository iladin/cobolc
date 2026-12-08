/* File-system edge cases, differential against native: O_EXCL, "r+"
 * updates in place, stat(), mkdir/rmdir, opening a directory, O_APPEND
 * ignoring seeks, reading past the end, and a 100 KB round trip. */
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>

#define CHECK(c) printf("%-34s %s\n", #c, (c) ? "ok" : "FAIL")

int main(void) {
    int fails = 0;
#undef CHECK
#define CHECK(c) do { int ok_ = (c); fails += !ok_; printf("%-44s %s\n", #c, ok_ ? "ok" : "FAIL"); } while (0)

    int fd = open("x.dat", O_WRONLY | O_CREAT | O_EXCL, 0644);
    CHECK(fd >= 0);
    CHECK(write(fd, "hello world", 11) == 11);
    close(fd);
    CHECK(open("x.dat", O_WRONLY | O_CREAT | O_EXCL, 0644) < 0 && errno == EEXIST);

    FILE *f = fopen("x.dat", "r+");                 /* update in place */
    fseek(f, 6, SEEK_SET); fputs("COBOL", f); fclose(f);
    char buf[64] = {0};
    f = fopen("x.dat", "r"); size_t n = fread(buf, 1, sizeof buf, f); fclose(f);
    CHECK(n == 11 && strcmp(buf, "hello COBOL") == 0);

    struct stat st;
    CHECK(stat("x.dat", &st) == 0 && st.st_size == 11 && S_ISREG(st.st_mode));
    CHECK(stat("nope", &st) < 0 && errno == ENOENT);

    CHECK(mkdir("d", 0755) == 0);
    CHECK(stat("d", &st) == 0 && S_ISDIR(st.st_mode));
    CHECK(mkdir("d", 0755) < 0 && errno == EEXIST);
    CHECK(fopen("d", "w") == NULL);
    CHECK(rmdir("d") == 0 && stat("d", &st) < 0);

    fd = open("x.dat", O_WRONLY | O_APPEND);        /* appends ignore seeks */
    lseek(fd, 0, SEEK_SET);
    CHECK(write(fd, "!", 1) == 1);
    CHECK(lseek(fd, 0, SEEK_END) == 12);
    close(fd);

    fd = open("x.dat", O_RDONLY);
    CHECK(lseek(fd, 100, SEEK_SET) == 100 && read(fd, buf, 10) == 0);   /* past the end */
    CHECK(lseek(fd, -3, SEEK_END) == 9 && read(fd, buf, 10) == 3 && memcmp(buf, "OL!", 3) == 0);
    CHECK(write(fd, "x", 1) < 0 && errno == EBADF);   /* read-only fd */
    close(fd);

    static char big[100000], back[100000];
    for (int i = 0; i < (int)sizeof big; i++) big[i] = (char)(i * 7 + i / 251);
    f = fopen("big.bin", "wb"); CHECK(fwrite(big, 1, sizeof big, f) == sizeof big); fclose(f);
    f = fopen("big.bin", "rb"); CHECK(fread(back, 1, sizeof back, f) == sizeof back && fgetc(f) == EOF); fclose(f);
    CHECK(memcmp(big, back, sizeof big) == 0);

    CHECK(remove("x.dat") == 0 && remove("big.bin") == 0);
    printf("%d failed\n", fails);
    return fails == 0 ? 42 : 1;
}
