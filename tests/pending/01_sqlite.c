// c2cob: --wasi --mem=64M
/* Milestone 25: SQLite, on COBOL.
 *
 * The whole SQLite amalgamation (tools/get-sqlite.sh, make sqlite) in one
 * translation unit with a small driver: it reads SQL from stdin, runs it
 * against an in-memory database and prints every row the way the sqlite3
 * shell does in list mode (a|b|c). 01_sqlite.out comes from this same file
 * compiled natively by gcc. 280,000 lines of C, through COBOL, byte for byte.
 *
 * There is no file system to speak of, so SQLITE_OS_OTHER and the VFS below:
 * it opens no files, its randomness is a fixed sequence (random() must agree
 * with native), and its clock is stopped at 2026-12-09 12:00:00 UTC. */
#define SQLITE_OS_OTHER 1
#define SQLITE_THREADSAFE 0
#define SQLITE_TEMP_STORE 3
#define SQLITE_OMIT_LOAD_EXTENSION 1
#define SQLITE_OMIT_WAL 1
#define SQLITE_DEFAULT_MEMSTATUS 0
#include "../../build/sqlite/sqlite3.c"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- a VFS for a computer with no disk, no clock and no dice ---- */
static unsigned int rng = 42;
static int vOpen(sqlite3_vfs *v, const char *z, sqlite3_file *f, int fl, int *o) {
    (void)v; (void)z; (void)f; (void)fl; (void)o; return SQLITE_CANTOPEN;
}
static int vDelete(sqlite3_vfs *v, const char *z, int d) { (void)v; (void)z; (void)d; return SQLITE_OK; }
static int vAccess(sqlite3_vfs *v, const char *z, int fl, int *out) {
    (void)v; (void)z; (void)fl; *out = 0; return SQLITE_OK;
}
static int vFullPath(sqlite3_vfs *v, const char *z, int n, char *out) {
    (void)v; sqlite3_snprintf(n, out, "%s", z); return SQLITE_OK;
}
static int vRandomness(sqlite3_vfs *v, int n, char *out) {
    (void)v;
    for (int i = 0; i < n; i++) { rng = rng * 1103515245u + 12345u; out[i] = (char)(rng >> 16); }
    return n;
}
static int vSleep(sqlite3_vfs *v, int us) { (void)v; return us; }
static int vTime(sqlite3_vfs *v, double *t) { (void)v; *t = 2461384.0; return SQLITE_OK; }
static int vTime64(sqlite3_vfs *v, sqlite3_int64 *t) { (void)v; *t = 212663606400000LL; return SQLITE_OK; }
static int vLastError(sqlite3_vfs *v, int n, char *z) { (void)v; (void)n; (void)z; return 0; }
static sqlite3_vfs cobol_vfs = {
    2, sizeof(sqlite3_file), 512, 0, "cobol", 0,
    vOpen, vDelete, vAccess, vFullPath, 0, 0, 0, 0,
    vRandomness, vSleep, vTime, vLastError, vTime64, 0, 0, 0
};
int sqlite3_os_init(void) { return sqlite3_vfs_register(&cobol_vfs, 1); }
int sqlite3_os_end(void) { return SQLITE_OK; }

/* ---- the driver ---- */
static int rows;

__attribute__((noinline)) static char *read_all(FILE *in) {
    size_t cap = 4096, len = 0;
    char *buf = malloc(cap);
    int c;
    while ((c = getc(in)) != EOF) {
        if (len + 1 >= cap) buf = realloc(buf, cap *= 2);
        buf[len++] = (char)c;
    }
    buf[len] = 0;
    return buf;
}

int main(void) {
    sqlite3 *db;
    char *sql = read_all(stdin);
    if (sqlite3_open(":memory:", &db) != SQLITE_OK) {
        printf("open failed: %s\n", sqlite3_errmsg(db));
        return 1;
    }
    /* statement by statement, so an error names its statement and the rest still run */
    int errors = 0;
    const char *p = sql;
    while (*p) {
        const char *tail;
        sqlite3_stmt *st;
        if (sqlite3_prepare_v2(db, p, -1, &st, &tail) != SQLITE_OK) {
            printf("Error: %s\n", sqlite3_errmsg(db));
            errors++;
            break;
        }
        if (!st) { p = tail; continue; }   /* whitespace or a comment */
        int rc, n = sqlite3_column_count(st);
        while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
            for (int i = 0; i < n; i++) {
                if (i) putchar('|');
                const unsigned char *t = sqlite3_column_text(st, i);
                fputs(t ? (const char *)t : "", stdout);
            }
            putchar('\n');
            rows++;
        }
        if (rc != SQLITE_DONE) { printf("Error: %s\n", sqlite3_errmsg(db)); errors++; }
        sqlite3_finalize(st);
        p = tail;
    }
    printf("-- %d rows, %d errors, sqlite %s\n", rows, errors, sqlite3_libversion());
    sqlite3_close(db);
    free(sql);
    return errors == 1 ? 42 : 1;   /* the script ends with one deliberate error */
}
