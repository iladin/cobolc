# COBOLC roadmap

A milestone is **done** when its test in `tests/pending/` passes and is moved to `tests/`.

| # | Milestone | Status | Test |
|---|---|---|---|
| 1 | `return 42` | ✅ | `01_ret42` |
| 2 | Arithmetic, loops, wraparound, bitwise | ✅ | `02_loop`, `08_bits`, `09_overflow` |
| 3 | Recursion (stack in `CC-MEM`) | ✅ | `03_fib` |
| 4a | Arrays, pointers, strings, globals | ✅ | `04_arrays`, `07_globals`, `11_strings` |
| — | Fake libc: `printf`/`puts`/`malloc` in COBOL | ✅ | `05_hello`, `06_printf` |
| — | `switch` → `EVALUATE` | ✅ | `10_switch` |
| 4b | Structs (packed, unions, nested, arrays of, by value) | ✅ | `12_structs_malloc`, `13_structs_local`, `14_structs_edge` |
| 5 | Function pointers, callbacks, vtables | ✅ | `15_funcptr`, `16_callbacks` |
| 7 | Floats: IEEE 754 softfloat in COBOL, bit-exact vs x86 | ✅ | `17_float`, `18_float_exact` |
| 8 | Defining variadic functions (`va_arg`, `va_copy`, `va_list` forwarding) | ✅ | `19_varargs`, `20_varargs_mixed` |
| 6 | **Real libc via wasi-libc**: musl's printf/malloc/qsort, compiled to COBOL | ✅ | `wasi/01_hello`, `wasi/02_libc_tour` |
| 9 | Stretch: a Forth interpreter (in C) running on COBOL | ✅ | `wasi/03_forth` |
| 10 | Stretch²: **Lua 5.4 on COBOL** (plus setjmp/longjmp) | ✅ | `22_setjmp`, `wasi/04_lua` |
| 11 | Next absurdity: pick one (see below) | ⬜ | — |

(Numbers follow the original plan. Everything through 10 is done.)

---

## 4b. Structs ✅ (done, notes for posterity)

- `%name = type { ... }` / `<{ ... }>` (packed) / `opaque` go into a struct table. Anonymous literal
  types (`{ i32, ptr }`) met inside instructions register themselves under their own text.
- **LLVM defines `%struct.rect` before the `%struct.point` it contains.** So layout is lazy:
  `SIZE-ALIGN` never recurses and reports "unknown yet", and `RESOLVE-STRUCTS` iterates over the table until
  nothing changes. A struct that contains itself by value never resolves → FATAL.
- wasm32 natural alignment: offset aligned to the field's alignment, size rounded to the max alignment, packed = align 1.
- GEP: array steps add `idx * elemsize`, and struct steps add the field offset (the index must be a constant).
- Global initializers of any nesting are walked with an explicit work stack (`WK-STACK`).
- **Constant-expression GEPs** (`load i32, ptr getelementptr inbounds (%s, ptr @g, i32 0, i32 1)`)
  are normalized to one token and folded to an address at translate time (`CONST-GEP`).
- `byval` struct arguments are copied to a fresh stack slot before the call (the callee owns its copy),
  and `CC-SP` is restored after it. `sret` needs nothing: it's just a pointer.
- Still FATAL: whole-aggregate SSA values (`load %struct.P`, `extractvalue`, `insertvalue`).
  Clang -O1 uses memcpy instead, so these are rare. Add them if a real program needs them.

## 5. Function pointers ✅ (done, notes for posterity)

- **Two passes over the `.ll` file.** Pass 1 records every `define`/`declare` name, registers struct
  types, and assigns every global its address. Pass 2 generates code. That makes forward references
  (a global table pointing at functions or strings defined later) just work.
- A function pointer is `16777216 + index`. That's above all of `CC-MEM`, so it never equals a data address, and
  NULL is still 0.
- `call %5(args)` → args into `CC-ARG`, `MOVE V(5) TO CC-FN`, `CALL "cobolc_dispatch"`.
- `cobolc_dispatch` is generated last: one `WHEN id CALL "c_name"` per function whose address was
  taken (including libcobolc functions like `putchar`), `WHEN 0` → "NULL function pointer", and
  `WHEN OTHER` → "bad function pointer". Both exit 139, segfault-style. It's `RECURSIVE`, because a callback
  can call through a pointer while the dispatcher is still active.
- `GnuCOBOL PROGRAM-POINTER` was rejected: those are real 64-bit machine addresses and can't live in `CC-MEM`.

## 7. Floats ✅ (done, notes for posterity)

The plan was FLOAT-LONG and REDEFINES. Measurement killed it: GnuCOBOL does float arithmetic through
decimals, so `0.1 + 0.2` is 2 ULP away from IEEE, `π * 4` is 1 ULP off, and `1e300 * 1e300` is a SIZE
ERROR instead of infinity. So it became **softfloat in COBOL** (`runtime/softfloat.cob`):

- Floats are carried as raw IEEE bits in ordinary `V()` slots. Loads, stores, args and returns needed no changes.
- Each op unpacks to an exact integer significand and a power-of-two exponent, does exact 38-digit `COMP-3`
  arithmetic, and repacks with round-to-nearest-even (guard/sticky handling, subnormals, overflow
  to infinity). Covered: add, sub, mul, div, rem (fmod, via modular exponentiation), sqrt (integer
  Newton), all 16 `fcmp` predicates, si/ui ↔ fp, fpext/fptrunc, fneg/fabs/copysign (sign-bit
  arithmetic, inline), and `fmuladd` (unfused).
- Constants: LLVM prints them as *double* hex bits (even for `float`), or as exact decimals. The
  translator converts both to bits at compile time, exactly (`FCTX` says which width an operand is read as).
- `printf("%.Nf")` is exact too (`FIX`): `round(|x| * 10^N)` in integers. Past 38 digits it prints a
  marker instead of a wrong number. `%e`/`%g` aren't implemented in libcobolc (wasi-libc will bring them).
- **Verified** by `18_float_exact`: about 2,400 random double/float operations, including NaN/inf/subnormal/±0, hashed
  bit for bit and **identical to native x86-64 SSE**.
- Gotcha found on the way: `COMPUTE X = 2 ** 125` gives **0** in GnuCOBOL. Big powers of two come
  from a doubling table (`POW2`). `**` is exact only up to about 2^70.
- Not done: NaN payload propagation (we return the canonical quiet NaN; C doesn't specify it),
  `fma` (fused), rounding modes other than nearest, `half`/`fp128`/`x86_fp80`, floor/ceil/round
  intrinsics, `%e`/`%g`.

## 8. Defining variadic functions ✅ (done, notes for posterity)

clang on wasm32 lowers `va_arg` itself (pointer bumps, plus `llvm.ptrmask` to align for doubles), but leaves
the *caller's* half to the backend. That's us. So:
- **Callee:** `define ... (T %0, ...)` reads one extra hidden argument, the buffer pointer, into `%__va`.
  `llvm.va_start(ap)` stores it into `*ap`, `va_copy` copies the 4-byte `va_list`, and `va_end` is a no-op.
- **Caller:** if the call's function type has `...` and the callee is defined in this module (or called
  through a pointer), the variadic args are laid out on the stack at natural wasm32 alignment
  (an `int` then a `double` leaves 4 bytes of padding), and the buffer address is passed after the fixed args.
  `CC-SP` is restored after the call (shared with the byval machinery).
- Calls to libcobolc's own variadic functions (`printf`) still pass extras in `CC-ARG`, since that's that
  runtime's ABI. When wasi-libc's `printf` is compiled in, it's "defined in this module" and gets the
  buffer ABI automatically.
- `20_varargs_mixed` is differential against native gcc: mixed types, `va_copy`, `va_list` forwarding,
  a variadic call through a pointer, and a hand-written printf.

## 6. Real libc via wasi-libc ✅ (done, notes for posterity)

`#include <stdio.h>`, and musl's own `printf` formats your floats, in C compiled to COBOL, then calls
`fd_write`, which is COBOL. `make wasi-libc` builds it once, then `bin/c2cob --wasi` or `make test-wasi`.

**Pipeline:** `tools/build-wasi-libc.sh` builds wasi-libc (pinned commit) with full LTO, so every object is
LLVM bitcode, and `llvm-link`s it into `build/wasi/libc.bc`. Per program: `llvm-link` program + libc, then
`opt internalize,globaldce` (keep `main`, `exit`), then `reg2mem`, then cobolc. Hello world pulls in 72 libc
functions: 17,934 lines of IR → 31,436 lines of COBOL. It runs in 11 ms.

**What libc-scale IR needed** (each found by running it, then fixing):
- **Constant expressions everywhere**: `icmp ult (ptr @__heap_end, ptr @__heap_base)`,
  `sub (i32 ptrtoint (...), ...)`. COBOL can't recurse, so `FOLD-CONST-EXPRS` rewrites the line text:
  find the innermost foldable `( )`, evaluate it, splice in the number, repeat.
- **Linker duties**: `external`/`extern_weak` globals get zeroed storage. Linker symbols get addresses from
  our memory map (`__heap_base` = after globals, `__heap_end` = 3 MB, `__stack_high` = 4 MB).
  `alias` (musl's `weak_alias`, everywhere) resolves to the target function or address.
  `llvm.global_ctors` run in `COBOLC-INIT`, before `main`. The driver calls `exit()` so stdio flushes.
- **Names**: GnuCOBOL caps program names at 31 characters under `cobc -x`, but at 63 with
  `-c -frelax-syntax-checks`. So generated code is compiled `-c` and linked through a stub `main`, and every C
  function keeps its name (`c_` + name, e.g. `c___imported_wasi_snapshot_preview1_fd_write`). Libc's longest is 57.
- **Wider integers**: clang emits `i65` for 64-bit multiply-overflow checks. SSA slots are now
  `PIC S9(38) COMP-3`, so any `iN` up to `i120` works (wrap, compare, 16-byte loads/stores).
  Bitwise ops and shifts above 64 bits → FATAL, and a TBIG overflow is a runtime error, never silent.
- **First-class `{T, i1}` aggregates** (overflow intrinsics, `cmpxchg`) live in companion slots
  `%v`, `%v#1`. `extractvalue` reads them, and spilled loads/stores go field by field.
- **Atomics** (`load atomic`, `cmpxchg`, `fence`): one thread, so they're ordinary memory ops.
- **Intrinsics**: `*.with.overflow`, `*.sat`, `fshl/fshr`, `bswap` (`FUNCTION REVERSE` on the bytes),
  `ctlz/cttz/ctpop`, `ptrmask`, `threadlocal.address`, `wasm.memory.size/grow`, and `trap`.
- **Inline asm**: exactly one idiom, `global.get __stack_pointer`, is `CC-SP`. Anything else → FATAL.
- **WASI imports** in COBOL (`runtime/wasi.cob`): `fd_write` (stdout/stderr via `DISPLAY`), `fd_read` (EOF),
  `fd_fdstat_get` (fds 0-2 are ttys), `fd_seek/close`, `prestat` (no filesystem), `environ_*`, `args_*`,
  `random_get`, `clock_time_get`, `poll_oneoff` (ENOSYS), and `proc_exit` (`STOP RUN`).
- **A real float bug, found by libc**: LLVM prints a double in decimal (`9.995000e+01`) whenever that
  *round-trips*, and that does not make it exact. GnuCOBOL's decimal→float conversion was 1 ULP off,
  musl's `frexp(99.95)` inherited it, and `printf("%.1f", 99.95)` printed `99.9`. Decimal constants
  are now converted with integers (and a small bignum for extreme exponents), correctly rounded.
  `21_float_consts` checks them bit for bit.

**Still not done:** reading stdin (always EOF), files (no preopens), the `long double` printf variant
(`%Lf`, needs 128-bit floats beyond 38 digits), `setjmp/longjmp`, and threads.

## 9. Stretch: a Forth on COBOL ✅

`tests/wasi/03_forth.c` is a ~250-line Forth interpreter in C: a dictionary, threaded code, colon
definitions, `IF/ELSE/THEN`, `DO/LOOP/+LOOP`, `BEGIN/UNTIL`, `RECURSE`, `VARIABLE`, `CONSTANT`, `."`. Primitives
are C function pointers, so every Forth primitive call goes through `cobolc_dispatch`'s `EVALUATE`. The Forth
program computes factorials, Fibonacci (recursively) and FizzBuzz, and the exit code (`42 CONSTANT ANSWER`).
It passed on the first run. 45,780 lines of COBOL (120 programs, including musl); it runs in about 1 s.
Three languages deep: Forth, interpreted by C, compiled to COBOL, compiled to C.

## 10. Stretch²: Lua 5.4 on COBOL ✅

`tests/wasi/04_lua.c` compiles **the whole Lua 5.4.7 interpreter** (vendored in `third_party/lua`, via
`onelua.c`) plus musl to COBOL and runs a Lua script: closures, metatables, coroutines, `pcall`/`error`,
string patterns, `string.format('%q')`, `table.sort` with a Lua comparator, UTF-8 and `goto`. The output
is identical to native, and the exit code (42) is Lua's `return 6 * 7`.

| | |
|---|---|
| LLVM IR | 195,361 lines, 506 functions |
| COBOL | 353,809 lines (`luaV_execute` alone is 30,470) |
| translate | 12 s |
| cobc + gcc | ~2 min, 96 MB object |
| run | ~15 s (native: milliseconds) |

What it took:
- **setjmp/longjmp** (Lua's error handling). longjmp raises `CC-LJ-ACTIVE`. Every `CALL` in a module that
  uses setjmp is followed by a check that goes to the function's `LJ-CHECK`, which either catches the jump
  (frame ID and setjmp site match, so it restores `CC-SP`, sets the result and `GO TO SJ-RESUME-k`) or
  `GOBACK`s. That's exception unwinding, by hand, one COBOL frame at a time. setjmp itself is inlined and
  writes frame ID, site and stack pointer into the `jmp_buf`. (`22_setjmp`.)
- clang's wasm setjmp lowering lives in the backend, which we don't use, so the IR has plain `@setjmp`
  calls and cobolc does it all. `--wasi` defines `__wasm_exception_handling__` so libc's `setjmp.h` compiles.
- `-fmath-errno`, so `sin`/`pow`/`exp` are calls into musl's libm (compiled to COBOL) instead of
  intrinsics. softfloat gained exact `floor`/`ceil`/`trunc`/`round`/`rint`.
- `LUA_USE_JUMPTABLE 0`: Lua's GCC computed-goto table needs `indirectbr`/`blockaddress`. Supporting
  those would be possible (a block ID plus an `EVALUATE` of `GO TO`s) but isn't needed.
- Scale: hashed symbol tables (stamped per function, so they're never cleared), a 150,000-line body
  buffer, 1024-item lists, 64 KB lines read with `RECORD VARYING ... DEPENDING ON` (the old `TRIM-LN`
  scanned 16 KB backwards for every line, which made pass 1 alone take 10 s), and token positions, so a huge
  initializer is sliced straight from the line.
- **GCC ran out of memory** on the generated C with GnuCOBOL's default `COB_CFLAGS` (`-ggdb3
  -finline-functions`, LTO at link). `c2cob` now uses `-O0 -pipe` (override: `COBOLC_CFLAGS`).
- A string-constant bug: LLVM spells a backslash `\\`, not `\5C`. Fixed, and now tested in `11_strings`.

## 11. Next absurdities (pick one)

- **Run the Lua test suite** (`lua-5.4.7-tests`), or at least `bisect.lua`, `sort.lua`, `strings.lua`.
- **Performance**: 15 s for that script. Profile the generated C, then consider skipping the `MOD` wrap after
  `nsw`/`nuw` ops, keeping i32 values in `BINARY-LONG` instead of `COMP-3`, and inlining small runtime calls.
- **`indirectbr`/`blockaddress`** (computed goto), so Lua's jump table and other GCC-isms work.
- **Self-hosting, sort of**: compile GnuCOBOL's runtime `libcob` (C) to COBOL with cobolc. Then COBOL runs
  on COBOL, via C.
- stdin (`fd_read` via `ACCEPT`), and files via preopens mapped to COBOL `SELECT ... ASSIGN`.

## Known paper cuts (small, good first tasks)

- `alloca` inside loops leaks stack until return (clang puts static allocas in the entry block, so this is rare).
- Tokens over 2048 chars (huge string literals) get truncated. Lines over 4096 chars too.
- `i128` and odd widths (`i24`, `i48`) → FATAL.
- Wrapping is emitted even when `nsw`/`nuw` makes it provably unnecessary. That's a peephole opportunity.
