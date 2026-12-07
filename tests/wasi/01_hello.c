/* Milestone 6, the real punchline: actual libc. Build with the wasi-sysroot
   (see docs/ROADMAP.md) so <stdio.h> resolves and printf is wasi-libc's own
   printf, compiled through cobolc, bottoming out in a COBOL fd_write. */
#include <stdio.h>
int main(void) {
    printf("Hello from wasi-libc, running on COBOL. %d %s %.2f\n", 42, "STOP RUN", 3.14);
    return 42;
}
