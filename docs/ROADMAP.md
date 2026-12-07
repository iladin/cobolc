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
| 6 | **Real libc via wasi-libc** (the punchline) | ⬜ next | `pending/30_wasi_hello` |
| 9 | Stretch: Lua or a tiny Forth running on COBOL | ⬜ | — |

(Numbers follow the original plan. Order of work: 6 → 9, because wasi-libc needs
structs, function pointers, floats in printf, and va_arg.)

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

## 6. Real libc via wasi-libc

The punchline: `#include <stdio.h>`, a real `printf`, and the whole libc compiled through cobolc into COBOL.

1. Get a wasi-sysroot (the `wasi-sdk` release tarball contains `share/wasi-sysroot`, or build
   `github.com/WebAssembly/wasi-libc`). `bin/c2cob` grows a `--sysroot` flag:
   `clang --target=wasm32-wasi --sysroot=$SYSROOT ...`.
2. Compile the libc *sources* to `.ll`, not the prebuilt `.a`, which is wasm bytecode. Building wasi-libc with
   `-emit-llvm` / `-flto` keeps LLVM bitcode. `llvm-link` merges the bitcode, and `llvm-dis` turns it into `.ll`.
   Then run `opt -passes=internalize,globaldce` with only `main` exported, so dead libc code disappears.
3. Implement the **WASI imports** in COBOL (`libcobolc` gets a `wasi` section). Minimal set:
   - `fd_write(fd, iovs, iovs_len, nwritten)`: walk the iovec array in `CC-MEM` and emit the bytes.
   - `proc_exit(code)`: `STOP RUN`.
   - `fd_close`, `fd_seek`, `fd_fdstat_get`: return success or EBADF.
   - Later: `args_sizes_get`/`args_get`, `environ_*`, `clock_time_get`, `fd_read`.
   Imports appear in IR as `declare ... @__imported_wasi_snapshot_preview1_fd_write(...)` with
   `wasm-import-name` attributes. Map those names to `c_...` programs.
4. Expect wasi-libc to need everything above: structs (FILE), function pointers (stdio vtables),
   floats (printf `%f`) and va_arg. That's why this milestone is scheduled last.
5. Output: switch the byte emitter from `DISPLAY ... WITH NO ADVANCING` to a LINE SEQUENTIAL or byte-stream
   file on `/dev/stdout` if buffering or newlines misbehave.

## 9. Stretch: something absurd

- **A tiny Forth** (e.g. a jonesforth-style C port): small, all integer, and uses function pointers. A good first.
- **Lua 5.4:** needs floats, setjmp/longjmp (for `lua_error`), and a lot of libc.
  `setjmp`/`longjmp` might be doable as a COBOL "exception" by unwinding with `GOBACK` chains and a
  flag. That's research.
- Benchmark: the time to run `fib(30)` natively vs. through COBOL. Put it in the README. Be proud.

## Known paper cuts (small, good first tasks)

- `alloca` inside loops leaks stack until return (clang puts static allocas in the entry block, so this is rare).
- Tokens over 2048 chars (huge string literals) get truncated. Lines over 4096 chars too.
- Constant GEPs *nested* in constant GEPs, and other constant expressions (`ptrtoint (ptr @x to i32)`,
  `add (...)`) → FATAL. Single-level constant GEPs work.
- `i128` and odd widths (`i24`, `i48`) → FATAL.
- Wrapping is emitted even when `nsw`/`nuw` makes it provably unnecessary. That's a peephole opportunity.
