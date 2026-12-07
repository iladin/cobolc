# COBOLC

**A C compiler that targets COBOL. Written in COBOL.**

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

## What works

- `int`, `char`, `short`, `long long`, signed and unsigned, with correct wraparound.
- `+ - * / %`, shifts (arithmetic shifts floor correctly), and `& | ^ ~`. Bitwise ops are done with arithmetic, because COBOL has no bitwise operators.
- `if`/loops/`switch` (as `GO TO` and `EVALUATE`), and recursion.
- Pointers, pointer arithmetic, and local and global arrays (multi-dimensional too).
- `float` and `double`, **bit-exact IEEE 754**, implemented in COBOL integer arithmetic because COBOL's own floats
  are decimal approximations. Verified against x86 hardware on thousands of random operations.
- Variadic functions (`stdarg.h`: `va_arg`, `va_copy`, `va_list` forwarding).
- Function pointers, callbacks and vtables (an indirect call is an `EVALUATE` that `CALL`s the right program).
- Structs and unions: nested, packed, arrays of structs, passed and returned by value, and statically initialized.
- Global variables and string literals.
- A libc subset in COBOL: `printf` (`%d %i %u %x %X %c %s %p %f %%`, width, precision, `-`, `0`, with exact `%f`), `puts`, `putchar`,
  `malloc`/`calloc`/`realloc`/`free` (free is a no-op), `memcpy`/`memmove`/`memset`, `strlen`, `strcmp` and `exit`.

## What doesn't (yet): see [docs/ROADMAP.md](docs/ROADMAP.md)

Real libc via wasi-libc,
and the stretch goal: running Lua on COBOL.

## Quick start

```sh
sudo apt install gnucobol3 clang llvm
make test
bin/c2cob -k tests/06_printf.c -o /tmp/printf && /tmp/printf
```

There are no system headers on the wasm32 target (yet), so declare what you use:
`int printf(const char *, ...);`.

## Performance

`fib(25)`: **0.58 s** via COBOL, 0.002 s native. About 300× slower, which is honestly better than expected.

## Why

There is no reason.
