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
| 5 | **Function pointers** | ⬜ next | `pending/22_funcptr` |
| 7 | Floats | ⬜ | `pending/23_float` |
| 8 | Defining variadic functions | ⬜ | `pending/24_varargs` |
| 6 | **Real libc via wasi-libc** (the punchline) | ⬜ | `pending/30_wasi_hello` |
| 9 | Stretch: Lua or a tiny Forth running on COBOL | ⬜ | — |

(Numbers follow the original plan. Order of work: 5 → 7 → 8 → 6 → 9, because wasi-libc needs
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

## 5. Function pointers

**What fails:** `@add` used as a value, and `call i32 %5(i32 6, i32 4)`.

**Plan:** give every defined function an integer ID. Use IDs well above any real address, or tag them, so
that `(void*)f != (void*)&global`.
- `@f` as an operand → its ID literal. That requires knowing all functions up front, because a global
  initializer can reference a function defined later. Options: a pre-pass that reads the file twice
  (`CLOSE`/`OPEN` again, which is very COBOL), or resolve symbols lazily by emitting a placeholder and patching in
  `COBOLC-INIT` at the end.
- Indirect call → `MOVE id TO CC-FN` then `CALL "cobolc_dispatch"`. The translator emits a dispatch program at
  the end: `EVALUATE CC-FN WHEN 1 CALL "c_add" WHEN 2 CALL "c_mul" ...`.
- Alternative: GnuCOBOL `PROGRAM-POINTER` and `SET ... TO ENTRY "c_add"`. That's more native but harder to
  store in `CC-MEM` (it's a real machine pointer, 64-bit), so the EVALUATE table is the recommended route.

## 7. Floats

**What fails:** `fadd`, `fmul`, `sitofp`, double constants like `0x400921FB54442D11`.

**Plan:**
- Values: keep `V(n)` integer-only, and add a parallel `F(n)` table of `FLOAT-LONG` (COMP-2) in
  LOCAL-STORAGE for float/double SSA values. Alternatively, store raw bits in `V(n)` and
  pun through REDEFINES each time, which is simpler to plumb and slower. **Recommended: store IEEE bits in `V(n)`.**
  Memory, arguments and returns then work unchanged, and punning happens at each float op.
- Punning: `01 TF64 USAGE FLOAT-LONG. 01 TF64B REDEFINES TF64 PIC X(8).` plus the same for `FLOAT-SHORT`.
  Bits ↔ float: move the integer into `T64`, `T64B` into `TF64B`, and read `TF64`.
- Constants: LLVM prints doubles as hex bit patterns. Convert the hex to an integer and you have the bits for free.
- `fptosi` truncates toward zero (`FUNCTION INTEGER-PART`). NaN, infinity and -0.0 behavior in GnuCOBOL is
  "compiler-dependent". Test it and document what breaks.
- printf `%f`: add it to `libcobolc` (or wait for wasi-libc's printf).

## 8. Defining variadic functions

On wasm32, clang lowers `va_arg` itself: the **caller** packs the varargs into a buffer in memory and
passes its pointer as a hidden final argument. Clang does this when it generates IR for the call
site, so check the IR for calls to variadic functions *defined in the same file*. `va_start` becomes
`llvm.va_start`, and `va_arg` becomes plain loads from the buffer.

**Plan:** look at the IR for `pending/24_varargs.c`. Probably: accept `...` in `define`, map
`llvm.va_start(ptr %ap)` to "store the hidden last arg into %ap", and make `llvm.va_end` a no-op. Note:
our *calls* into `libcobolc`'s `c_printf` pass varargs as extra `CC-ARG`s instead. That mismatch is fine
until wasi-libc's real printf replaces ours (milestone 6), and then the call-site convention must match
what clang emitted.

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
- Forward global references (`@a = global ptr @b` with `@b` defined later) → FATAL. Fix with lazy
  patching in `COBOLC-INIT`.
- Tokens over 2048 chars (huge string literals) get truncated. Lines over 4096 chars too.
- Constant GEPs *nested* in constant GEPs, and other constant expressions (`ptrtoint (ptr @x to i32)`,
  `add (...)`) → FATAL. Single-level constant GEPs work.
- `i128` and odd widths (`i24`, `i48`) → FATAL.
- Wrapping is emitted even when `nsw`/`nuw` makes it provably unnecessary. That's a peephole opportunity.
