/* Lua 5.4.7, the whole interpreter, compiled to COBOL. The C below is the
   host; the Lua below is the test. pcall/error run on setjmp/longjmp,
   which in COBOL is a flag and a lot of GOBACKs. */
#define MAKE_LIB
/* WASI has no signals (Lua only wants the sig_atomic_t type), no tmpnam and
   no system(); Lua's own configuration hooks cover the last two. */
#define _WASI_EMULATED_SIGNAL
/* Lua's GCC computed-goto jump table (ljumptab.h) works: cobolc turns the
   indirectbr into GO TO ... DEPENDING ON, and the output is identical. But
   it is ~20% SLOWER here (12.2 s vs 9.9 s): clang tail-merges all 83
   `goto *disptab[op]` sites into one block, and reg2mem demotes every value
   flowing through it to memory, where each access is a CC-MEM slice and a
   decimal conversion. The portable switch keeps those values local. */
#define LUA_USE_JUMPTABLE 0
#define LUA_TMPNAMBUFSIZE 32
#define lua_tmpnam(b, e) { b[0] = 0; e = 1; }
#define l_system(cmd) ((cmd) == NULL ? 0 : -1)
#include "../../third_party/lua/onelua.c"
#include <stdio.h>

static const char *script =
"local out = {}\n"
"local function say(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end\n"
"  out[#out + 1] = table.concat(t, ' ') end\n"
"-- closures and recursion\n"
"local function counter() local n = 0 return function() n = n + 1 return n end end\n"
"local c = counter(); c(); c()\n"
"local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end\n"
"say('closure', c(), 'fib(20)', fib(20))\n"
"-- integers, floats, division\n"
"say(7 // 2, 7 / 2, 7 % -3, 2^10, math.maxinteger, 1e100, 0.1 + 0.2)\n"
"say(string.format('%5.2f|%-6s|%x|%g|%q', math.pi, 'ab', 255, 1/3, 'hi\\n'))\n"
"-- tables, sort with a comparator, metatables\n"
"local words = {'PERFORM', 'GO', 'MOVE', 'ALTER', 'COMPUTE', 'IF'}\n"
"table.sort(words, function(a, b) if #a ~= #b then return #a < #b end return a < b end)\n"
"say(table.concat(words, ','))\n"
"local V = {}; V.__index = V\n"
"V.__add = function(a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y}, V) end\n"
"V.__tostring = function(v) return '(' .. v.x .. ',' .. v.y .. ')' end\n"
"local function vec(x, y) return setmetatable({x = x, y = y}, V) end\n"
"say('vec', vec(1, 2) + vec(30, 40))\n"
"-- string patterns\n"
"say(('IDENTIFICATION DIVISION'):lower():gsub('%a+', function(w) return w:sub(1,1):upper() .. w:sub(2) end))\n"
"say(('x=1, y=22, z=333'):match('y=(%d+)'), select('#', ('a,b,,c'):gsub(',', ';')))\n"
"-- coroutines\n"
"local gen = coroutine.wrap(function() for i = 1, 3 do coroutine.yield(i * i) end return 'done' end)\n"
"say('co', gen(), gen(), gen(), gen())\n"
"-- errors: setjmp/longjmp underneath\n"
"local ok, err = pcall(function() error({code = 7}) end)\n"
"say('pcall', ok, type(err), err.code)\n"
"local ok2, msg = pcall(function() local t = nil; return t.field end)\n"
"say('pcall2', ok2, (msg:gsub('^.-:%d+: ', '')))\n"
"say(select(2, xpcall(function() return 1 + {} end, function(m) return 'handled' end)))\n"
"-- utf8 and goto\n"
"say(utf8.char(67, 79, 66, 79, 76), utf8.len('héllo'))\n"
"do local i = 1 ::top:: if i < 4 then i = i + 1 goto top end say('goto', i) end\n"
"print(table.concat(out, '\\n'))\n"
"return 6 * 7\n";

int main(void) {
    lua_State *L = luaL_newstate();
    luaL_requiref(L, LUA_GNAME, luaopen_base, 1);
    luaL_requiref(L, LUA_TABLIBNAME, luaopen_table, 1);
    luaL_requiref(L, LUA_STRLIBNAME, luaopen_string, 1);
    luaL_requiref(L, LUA_MATHLIBNAME, luaopen_math, 1);
    luaL_requiref(L, LUA_COLIBNAME, luaopen_coroutine, 1);
    luaL_requiref(L, LUA_UTF8LIBNAME, luaopen_utf8, 1);
    lua_settop(L, 0);
    if (luaL_dostring(L, script) != LUA_OK) {
        printf("lua error: %s\n", lua_tostring(L, -1));
        return 1;
    }
    int answer = (int)lua_tointeger(L, -1);
    lua_close(L);
    return answer;
}
