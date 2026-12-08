/* argv and environ under the real libc: W-ARGV in runtime/wasi.cob.
   08_argv.args and 08_argv.env supply them. Only variables named in
   $COBOLC_ENV are visible; COBOLC_HIDDEN is set but not listed. */
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    printf("argc=%d\n", argc);
    for (int i = 1; i < argc; i++) printf("argv[%d]=[%s]\n", i, argv[i]);
    const char *v = getenv("COBOLC_TEST_VAR"), *h = getenv("COBOLC_HIDDEN");
    printf("COBOLC_TEST_VAR=%s\n", v ? v : "(unset)");
    printf("COBOLC_HIDDEN=%s\n", h ? h : "(unset)");
    printf("argv[0] set: %d, argv[argc] NULL: %d\n", argv[0][0] != 0, argv[argc] == NULL);
    return argc == 4 && v && !h ? 42 : 1;
}
