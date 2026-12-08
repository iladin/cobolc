# COBOLC

[![test](https://github.com/iladin/cobolc/actions/workflows/test.yml/badge.svg)](https://github.com/iladin/cobolc/actions/workflows/test.yml)
[![pages](https://github.com/iladin/cobolc/actions/workflows/pages.yml/badge.svg)](https://iladin.github.io/cobolc/)

**A C compiler that targets COBOL. Written in COBOL.**

**[Play DOOM on COBOL in your browser](https://iladin.github.io/cobolc/#doom)**: DOOM, compiled through 287,694 lines
of COBOL and then to WebAssembly, with a button that checks its pixels against native gcc. The same page runs the
compiler itself, live, on your machine. [iladin.github.io/cobolc](https://iladin.github.io/cobolc/)

```
C ──clang──▶ LLVM IR ──cobolc──▶ COBOL ──cobc──▶ C ──cc──▶ a.out
```

GnuCOBOL compiles COBOL by translating it to C, so the C you started with comes back,
about 850× larger. `make ouroboros T=tests/03_fib.c` turns a 2-line `fib` into 1,715 lines of C.

```c
int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
int main(void) { return fib(9) + 8; }
```

becomes, in part:

```cobol
PROGRAM-ID. CFN-0001 AS "c_fib" RECURSIVE.
...
BB-4.
    COMPUTE TBIG = V(13) + (-1).
    COMPUTE V(14) = FUNCTION MOD(TBIG + 2147483648, 4294967296) - 2147483648.
    MOVE V(14) TO CC-ARG(1).
    CALL "c_fib".
    MOVE CC-RET TO V(15).
```

and exits with 42.

## It runs DOOM

`tests/doom` compiles [doomgeneric](https://github.com/ozkl/doomgeneric) (id's DOOM, 80 C files) plus musl to
**287,346 lines of COBOL** and plays [Freedoom](https://freedoom.github.io/)'s first demo. Frame 60, rendered in COBOL
and printed as ASCII:

```
.............         .        ..       .         ....  ..         . ...........
..............:-...:.:::...:.:::...:.:::...:.:::...:.:::...:.:::.-:.............
..............:..::.:.:::..:.:::.:...:::::.::::...::::.::.:::.:-................
........ ..... .*::.::::.:::::.:::::..:.:::.:::::.:::::..:.::::.*  .............
.......... ... ..::::::=.....:...:......:...:.......:::::..:++ +.  .... ........
.  .....  .... .. :. .: .:...... ..    ..  .:. :...* *.++ ..   * * ...  .....   
......... ...   .:.::  ::: ....  ++ . ..++. :  -.*.-  :*..:.::-.-: .. ........ .
 .... .  .....   .-:.:.--: ......::.  . :  .:  -:. -  :  -=:.. .-: .. .  ....  .
......    ...  ..:::.::.::  ....  ... ..:   -..::::- .:... ... :.- .. .   ......
..............-:. .: . .-:  ...  -:.  .. :..:. -:.:- .: : %. .::-::--...........
.................::.:::--: .....  ..  .....: ..:..:-:.::::::::::.:..............
:....-....... :::::::::..-.  =............. . .:....:::::::.:.-:-::............:
..............:-::-::......  ...............................::-:-::.............
..............-.:.. ... ...-... ... ... ... ... ... ... ...  ...:::.............
.................   . . ....       ....     .......     .....       ............
.....  .. ........       .......    .  .......    .  ........    . ........ ....
. ...::::::.  ........:::::::.......  =:-:::::.  ........::::::........ ...:::::
..:.... ..............:...    .......-.  :.:.... ..................   ..........
......:.:.... ............ ...:.:... --:::........ ....:....   ..............:.:
.........  . ::::::::...............: ...  --::... ............ .. :::::::... ..
..........:::::.::::... ...........---...:---:::::... ................:::::.::::
-::::::::::--::::::::::::::................: ---::::::::::--:::--.-:::::::.:::--
-.:.......:....  ..... ...-:%::=::::- .-:  .......:. ......=..-.:-:.:..%::...%%-
+..::. ........ .  .  .   +:=::=::=:++--+--.:..:..:..  :...*..+--=:.-....:.:...=
:::.----:.::.:-.=:.-:=--::::=:---:-.-.--:-..:=+:=:---:.=:-:-..:.--.::..%.. .%%%-
frame 60 hash 9d926b6d9c032a99 (identical to native)
```

The hash covers all 64,000 pixels, and it matches a native build of the same C bit for bit. 60 frames take 24 seconds:
about 2.5 frames per second, which is the right speed for a fixed-point renderer running on packed decimal.
`make freedoom test-doom` to see it for yourself.

## It runs COBOL, too (the ouroboros)

cobc turns COBOL into C, and cobolc turns C into COBOL, so the loop closes. `make libcob-bc` builds GnuCOBOL's
own runtime (**libcob**) and its bignum library (**GMP**) from Ubuntu's source packages into LLVM bitcode. Then
`make test-ouroboros` takes a COBOL program, has `cobc -C` emit its C, and compiles that C, plus libcob, GMP and musl,
back into COBOL:

```
hello.cob ──cobc -C──▶ hello.c ──cobolc (+ libcob, GMP, musl)──▶ 274,347 lines of COBOL ──cobc──▶ a.out
```

A 16-line COBOL hello world comes out as COBOL again, about 17,000 times longer, and it still prints
`6 * 7 = 000042`. `tests/ouroboros/02_ledger.cob` does packed-decimal compound interest with `ROUNDED MODE NEAREST-EVEN`,
`UNSTRING`, `INSPECT`, `SEARCH` and edited pictures. All of that decimal arithmetic is GMP's C, running as COBOL,
and the output matches native GnuCOBOL byte for byte.

Then the snake eats its tail: `make stage2` compiles **cobolc itself** this way. Its COBOL becomes 22.7k lines of C
through cobc, which cobolc (with libcob, GMP and musl) turns into 12 MB of COBOL, which cobc turns into 2.2 million
lines of C. The resulting translator is a COBOL program, compiled from C, generated from COBOL, by itself. It
translates the C test programs in `tests/` to exactly the same COBOL as the original, about 400 times more slowly.

## It runs real libc

```sh
make wasi-libc                      # builds musl (via wasi-libc) as LLVM bitcode, once
bin/c2cob --wasi hello.c -o hello   # #include <stdio.h> and all
```

`printf`, `malloc`, `qsort`, `strtod` and the rest are musl's own C code, compiled to COBOL along with
your program. stdin works (byte-exact), and so do files in the current directory: `fopen`, `fseek`, `rename`,
`remove`, `mkdir`, through GnuCOBOL's byte-stream file routines. The bottom of the stack is `runtime/wasi.cob`, the "operating system", where `fd_write`
`DISPLAY`s the bytes. Hello world is 31,436 lines of COBOL. Its output is byte-identical to glibc.

## What works

- `int`, `char`, `short`, `long long`, signed and unsigned, with correct wraparound.
- `+ - * / %`, shifts (arithmetic shifts floor correctly), and `& | ^ ~`. Bitwise ops are done with arithmetic, because COBOL has no bitwise operators.
- `if`/loops/`switch` (as `GO TO` and `EVALUATE`), and recursion.
- Pointers, pointer arithmetic, and local and global arrays (multi-dimensional too).
- `float` and `double`, **bit-exact IEEE 754**, implemented in COBOL integer arithmetic because COBOL's own floats
  are decimal approximations. Verified against x86 hardware on thousands of random operations.
- Variadic functions (`stdarg.h`: `va_arg`, `va_copy`, `va_list` forwarding).
- Function pointers, callbacks and vtables (an indirect call is an `EVALUATE` that `CALL`s the right program).
- Computed goto (`goto *ptr`, GCC's labels-as-values) as `GO TO ... DEPENDING ON`, a COBOL feature older than C.
- Structs and unions: nested, packed, arrays of structs, passed and returned by value, and statically initialized.
- Global variables and string literals.
- A libc subset in COBOL: `printf` (`%d %i %u %x %X %c %s %p %f %%`, width, precision, `-`, `0`, with exact `%f`), `puts`, `putchar`,
  `malloc`/`calloc`/`realloc`/`free` (free is a no-op), `memcpy`/`memmove`/`memset`, `strlen`, `strcmp` and `exit`.

## It runs Lua

`tests/wasi/04_lua.c` compiles the entire Lua 5.4.7 interpreter, plus musl, to **353,809 lines of COBOL**.
A Lua script with closures, metatables, coroutines and `pcall`/`error` runs on it, and the output is identical to native.
**18 files of Lua's own test suite pass on it** (`tests/wasi/07_lua_suite`): strings, math, coroutines, errors, `goto`,
UTF-8, the debug library and more, read from disk through COBOL's byte-stream file routines.
`pcall` is built on `setjmp`/`longjmp`, which cobolc implements as a flag and a lot of `GOBACK`s.
It takes 1.2 seconds. Lua's `return 6 * 7` is the process exit code.

## C and COBOL, calling each other

Hand-written COBOL links straight into a C program: `bin/c2cob ledger.c ledger.cob`. In `tests/35_interop`,
C hands COBOL a ledger, COBOL compounds the interest in packed decimal with banker's rounding (the thing COBOL is
actually for), then calls back into a C sort with a C comparator, and prints:

```
COBOL: LEDGER, BY BALANCE
COBOL:   ACCOUNT  103      $1,445,043.91
COBOL:   ACCOUNT  105         $14,450.45
COBOL:   TOTAL               $1,461,118.49
```

## Three languages deep

`tests/wasi/03_forth.c` is a Forth interpreter written in C. Compiled through cobolc, it runs a Forth
program (recursive Fibonacci, FizzBuzz, `DO`/`LOOP`) on COBOL, which runs on C. The exit code, 42,
is computed in Forth.

## What doesn't (yet): see [docs/ROADMAP.md](docs/ROADMAP.md)

`long double`, directories as fds, and speed (one `xor` is 32 divisions).
Phase 2 fixes those, then fuzzes the compiler against native, then aims at DOOM, then at compiling itself.

## Quick start

```sh
sudo apt install gnucobol3 clang llvm
make test
bin/c2cob -k tests/06_printf.c -o /tmp/printf && /tmp/printf
```

Without `--wasi`, a small stand-in libc written in COBOL is linked instead, with no headers.
Declare what you use: `int printf(const char *, ...);`.

## Performance

`fib(25)`: **0.25 s** via COBOL, 0.002 s native. About 120× slower, which is honestly better than expected.
COBOL has no bitwise operators; `xor` is GnuCOBOL's `CBL_XOR` on an 8-byte buffer. Integers wrap by taking the
low bytes of a 64-bit result, which is what two's complement means anyway. The Lua script runs in 1.2 s.
`make bench` and [docs/BENCH.md](docs/BENCH.md) have the numbers.

## Why

There is no reason.
