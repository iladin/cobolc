// c2cob: --wasi --mem=32M
/* Milestone 20: Lua's own test suite, on COBOL. The files listed on stdin
 * (07_lua_suite.in) are Lua 5.4.7's testes/, copied into the scratch dir
 * from 07_lua_suite.files/ and run with dofile, which reads them through
 * fopen -> path_open -> CBL_OPEN_FILE. _soft and _port are the suite's own
 * switches for "keep it light" and "skip non-portable tests". */
#define MAKE_LIB
#define _WASI_EMULATED_SIGNAL
#define LUA_USE_JUMPTABLE 0
#define LUA_TMPNAMBUFSIZE 32
#define lua_tmpnam(b, e) { b[0] = 0; e = 1; }
#define l_system(cmd) ((cmd) == NULL ? 0 : -1)
#include "../../third_party/lua/onelua.c"
#include <stdio.h>
#include <string.h>
#include <errno.h>

/* wasi-libc declares tmpfile() but has none: WASI has no temp directory */
FILE *tmpfile(void) { errno = ENOTSUP; return NULL; }

int main(void) {
    lua_State *L = luaL_newstate();
    luaL_openlibs(L);
    lua_pushboolean(L, 1); lua_setglobal(L, "_soft");
    lua_pushboolean(L, 1); lua_setglobal(L, "_port");
    /* musl's setlocale accepts ANY name ("pt_BR") but changes nothing, so
     * literals.lua would test a decimal comma that isn't there. glibc says
     * no to locales it lacks; say no here too: this platform has "C". */
    luaL_dostring(L, "local sl = os.setlocale\n"
                     "os.setlocale = function (l, c)\n"
                     "  if l and l ~= '' and l ~= 'C' and l ~= 'POSIX' then return nil end\n"
                     "  return sl(l, c)\n"
                     "end");
    char name[128];
    int ran = 0, bad = 0;
    while (fgets(name, sizeof name, stdin)) {
        name[strcspn(name, "\r\n")] = 0;
        if (!name[0] || name[0] == '#') continue;
        ran++;
        if (luaL_dofile(L, name) != LUA_OK) {
            printf("FAIL %s: %s\n", name, lua_tostring(L, -1));
            lua_pop(L, 1);
            bad++;
        } else {
            printf("PASS %s\n", name);
        }
        fflush(stdout);
    }
    lua_close(L);
    printf("%d files, %d failed\n", ran, bad);
    return ran > 0 && bad == 0 ? 42 : 1;
}
