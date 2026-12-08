/* POSIX pieces WASI doesn't have, for libcob and GMP compiled to COBOL.
 * Each one does the least surprising thing on a platform with one
 * process, no signals and no dynamic loading. */
#include <stdlib.h>
#include <errno.h>

/* SIGFPE from GMP (division by zero, sqrt of a negative): the default
 * action, which is to die */
int raise(int sig) { (void)sig; abort(); }

/* No dynamic loading: cobolc links every program statically (and libcob
 * only asks when a CALL isn't resolved at link time). */
#include <dlfcn.h>
void *dlopen(const char *file, int mode) { (void)file; (void)mode; return NULL; }
void *dlsym(void *restrict handle, const char *restrict name) { (void)handle; (void)name; return NULL; }
int dlclose(void *handle) { (void)handle; return 0; }
char *dlerror(void) { return "cobolc: no dynamic loading (every CALL is static)"; }

/* Signals: there are none to catch, so installing a handler succeeds and
 * nothing ever calls it. (WASI's emulated signal.h spells SIG_IGN and
 * SIG_DFL as functions.) */
#include <signal.h>
void __SIG_IGN(int sig) { (void)sig; }
void __SIG_DFL(int sig) { (void)sig; }
void __SIG_ERR(int sig) { (void)sig; }
void (*signal(int sig, void (*handler)(int)))(int) { (void)sig; (void)handler; return SIG_DFL; }

/* One process, and no users */
#include <unistd.h>
pid_t getpid(void) { return 1; }
char *getlogin(void) { return NULL; }

/* libcob does `fp = fopen(...); switch (errno) { case 0: ...` and calls any
 * other errno a failure, even when fp is fine. wasi-libc's fopen probes
 * isatty for line buffering and leaves ENOTTY behind on success (which C
 * allows). libcob is compiled with -Dfopen=cobolc_shim_fopen. */
#include <errno.h>
#include <stdio.h>
FILE *cobolc_shim_fopen(const char *path, const char *mode) {
    int saved = errno;
    FILE *f = fopen(path, mode);
    if (f) errno = saved;
    return f;
}
