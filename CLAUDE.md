# COBOLC — project instructions

A C compiler whose back end emits COBOL, **written in GnuCOBOL**. It exists because it is funny,
and it is only funny because it actually works. Every feature must run, be tested, and exit 42.

```
C --clang--> LLVM IR --cobolc (COBOL)--> COBOL --cobc--> C --cc--> a.out
```

Yes, C comes back out the far end. That is the joke, and it is also how the build works.

## Ground rules

1. **The translator stays in COBOL.** `src/cobolc.cob` is the product, and Python/C helpers for
   translation logic defeat the bit. Shell glue (`bin/c2cob`, `tests/run.sh`) and Makefiles are fine.
2. **Humor in names and comments, rigor in semantics.** Jokes go in comments, error messages and docs.
   The generated code must be *correct*: wraparound, signedness and floor vs. truncation all matter.
   If a joke and correctness conflict, correctness wins and the joke moves to a comment.
3. **Every feature lands with a test.** Tests are C programs in `tests/` that must exit **42**. An
   optional `NAME.out` file is the exact expected stdout, and an optional `NAME.in` is fed to stdin
   (each test runs in its own empty scratch directory). Write tests with `__attribute__((noinline))`
   and runtime inputs, or clang will constant-fold the whole thing at -O1 and you'll test nothing.
4. **The roadmap is `tests/pending/`.** A milestone is done when its pending test passes and is
   moved into `tests/`. Add a pending test *before* starting a milestone.
5. **Fail loudly.** Anything unsupported calls `FATAL` with a message naming the ROADMAP item.
   Never emit silently-wrong COBOL.
6. `make test` must be green before any change is called done.

## Commands

```
make            # build build/cobolc (translator) and build/libcobolc.o (runtime)
make test       # all tests in tests/ — must pass
make pending    # tests for unbuilt milestones — expected to fail
make wasi-libc  # build the real C library (wasi-libc/musl) as bitcode, once (~30 s)
make test-wasi  # tests/wasi: programs using #include <stdio.h> and the real libc
                # (a test anywhere can opt in with a first line of: // c2cob: --wasi)
bin/c2cob -k foo.c -o foo    # compile one file, keep foo.ll + foo.cob for inspection
bin/c2cob foo.c bar.cob -o foo   # link hand-written COBOL in (C <-> COBOL interop, DESIGN.md §10)
make ouroboros T=tests/03_fib.c   # show the C that cobc generates from our COBOL
make bench      # timings vs native (bench/*.c); make bench-lua adds Lua. History: docs/BENCH.md
make libcob-bc test-ouroboros   # libcob+GMP as bitcode; COBOL -> cobc C -> cobolc -> COBOL (tests/ouroboros)
make test-dialects    # tests/ again, generated code built -fsign=EBCDIC -fnotrunc..., -std=mf, -std=ibm (~5 min)
make emitted-features # which audited COBOL features cobolc emits (docs/AUDIT.md, issue #1)
make stage2     # cobolc compiles cobolc: stage 1 and stage 2 must translate tests/03_fib.c identically (~4 min)
tools/get-torture.sh && tools/torture.sh   # gcc's 1,656 C torture execute tests vs native (~15 min, JOBS=2)
make freedoom test-doom   # DOOM on COBOL: 60 frames of Freedoom's demo, framebuffer hash vs native
make sqlite test-sqlite    # SQLite 3.55 on COBOL: a SQL script, output byte for byte vs native gcc (~6 min)
tools/web/get-wasi-sdk.sh             # wasi-sdk 25 (clang, wasm-ld) for the browser builds, once
tools/web/build-site.sh               # the GitHub Pages site -> build/site (SKIP_DOOM=1: skip DOOM)
tools/web/check-site.sh doom|translator|browser   # what CI checks before publishing the site
```

Toolchain: GnuCOBOL **3.x** (`cobc`), clang + `opt` (LLVM 18 tested). Ubuntu: `apt install gnucobol3 clang llvm`.
Avoid the `gnucobol4` package, which is an early-dev snapshot. `cobc` prints a harmless
`_FORTIFY_SOURCE redefined` warning that the scripts filter out.

## Layout

| Path | What |
|---|---|
| `src/cobolc.cob` | The translator: reads `.ll`, writes `.cob`. One big program, paragraphs grouped by concern. |
| `runtime/cobolc-abi.cpy` | **The ABI.** EXTERNAL memory and "registers" shared by every program. Change it and rebuild everything. |
| `runtime/softfloat.cob` | IEEE 754 binary32/64 in COBOL integers (`cobolc_fop`), plus exact `%f %e %g` (a decimal bignum). |
| `runtime/core.cob` | Always linked: `cobolc_bitcount`, `cobolc_memmove/memset`, longjmp. |
| `runtime/wasi.cob` | WASI preview1 syscalls in COBOL, under the real libc (`--wasi`). Files and stdio are `W-FS` (one program, an `ENTRY` per call, the fd table in its working storage). |
| `tools/build-wasi-libc.sh` | Builds wasi-libc (pinned) as LLVM bitcode → `build/wasi/`. |
| `runtime/libcobolc.cob` | Stand-in libc in COBOL (non-`--wasi` builds): `printf`, `puts`, `putchar`, `getchar`, `malloc`, `mem*`, `str*`, `exit`. |
| `bin/c2cob` | Driver script for the whole pipeline. Takes several `.c` files, and `.cob` files to link in. |
| `third_party/` | Lua 5.4.7, doomgeneric (DOOM), compiler-rt's binary128 soft-float (`long double`). `tools/get-freedoom.sh` fetches the game data. |
| `tests/`, `tests/pending/` | Passing tests (`NAME.cob`/`NAME.cbl`: COBOL linked in), and future milestones. `tests/wasi` (real libc, nightly), `tests/doom`, `tests/sqlite`. |
| `web/site/` | The GitHub Pages site (static; `tools/web/build-site.sh` adds `data/site.json` and the WebAssembly). |
| `web/doom/` | DOOM's browser platform (`doom_web.c`, compiled to COBOL) and the JavaScript bridge, **in COBOL** (`bridge.cob`). |
| `web/content/content.json` | The site's hand-written facts: benchmark table and incident reports. Each must be true and cite a test. |
| `tools/web/` | Browser builds: cobc's C -> wasi-sdk clang -> WebAssembly (`build-wasm.sh`), DOOM, the translator, checks. |
| `docs/AUDIT.md` | What cobolc emits, by the COBOL feature audit's IDs; interop and vendor-layout decisions (issue #1). |
| `docs/DESIGN.md` | How C semantics are mapped onto COBOL. Read it before changing lowering. |
| `docs/ROADMAP.md` | Phase 2 milestones (11–23) and Phase 3 (24–), in dependency order, each with a measurable "done when". |
| `docs/BENCH.md` | Benchmark history, and how to profile (callgrind, not gprof). |
| `docs/HISTORY.md` | Phase 1 (milestones 1–10): how each was built and what it taught. |
| `docs/LLVM-IR-PRIMER.md` | Just enough LLVM IR and C-toolchain background to work on this. |

## Architecture in one screen

- **Memory:** `CC-MEM`, a `PIC X` EXTERNAL item, 4 MB by default (`c2cob --mem=64M`, max 256 MB). A C pointer is a byte offset (0 = NULL).
  Globals start at 1024 and grow up, `malloc` bumps up from `CC-BRK`, and the stack grows down
  from the top (the stack is the top quarter, at most 1 MB). Access goes through reference modification, `CC-MEM(addr + 1:len)`, which is 1-based, hence the `+ 1`.
- **Values:** each SSA value is `V(n)` in the function's LOCAL-STORAGE, kept in **canonical signed form** for its
  LLVM type. `V` is `BINARY-DOUBLE` (with a byte view `VX(n)`) unless the function touches an integer wider than 64
  bits (`FN-WIDE`), then `PIC S9(38) COMP-3`. Narrow functions use byte moves and native C (next bullet); the general
  form is `TBIG` (`COMP-3`) and `FUNCTION MOD(TBIG + 2**(w-1), 2**w) - 2**(w-1)`.
- **Native arithmetic (DESIGN.md §3):** loads/stores/casts move bytes and sign-fill; add/sub/GEP use `SET CC-XI` (an
  `INDEX`: a C int) and `ADD CC-XI TO V(n)` (C `+=`); `mul` by a constant doubles and adds; shifts, `div`, `rem` and
  general `mul` write each result byte with `MOVE CC-ID(<C expression> + 1:1)`, because a reference modification's
  offset is the one place GnuCOBOL evaluates `*` and `/` in C. FN-WIDE can turn "Y" mid-function, so these are emitted
  as `!N` lines next to `!W` (general) lines, and END-FUNCTION keeps one set (`NARROW-START/ELSE/END`).
- **Functions:** one `RECURSIVE` program per C function, `PROGRAM-ID. CFN-nnnn AS "c_<name>"`.
  Args arrive in `CC-ARG(i)` and the result goes in `CC-RET`. The frame saves `CC-SP` on entry and restores it on `ret`.
  Linking uses `-fstatic-call`, so `CALL "c_fib"` is a direct C call.
- **Two passes:** pass 1 (`SCAN-FUNCTIONS`) collects function names, struct types and global addresses,
  and pass 2 generates code. Anything can reference anything, in any order.
- **Function pointers:** ID = `1879048192 + index` (0x70000000, above any memory size). An indirect call sets `CC-FN` and calls the generated
  `cobolc_dispatch` (an `EVALUATE`, `RECURSIVE`).
- **Control flow:** basic blocks become paragraphs `BB-<label>`, and `br` becomes `GO TO`. `switch` becomes `EVALUATE`.
  Computed goto: `blockaddress` is `2130706432 + n`, and `indirectbr` is `GO TO ... DEPENDING ON` (COBOL's own computed goto).
  A phi is a slot: END-FUNCTION adds each edge's moves before a lone `GO TO`, or in a stub paragraph `PHE-n` that a
  conditional branch, switch case or computed goto is pointed at (`EXPAND-PHIS`, DESIGN.md §6j).
- **Floats:** raw IEEE bits in `V()`. All arithmetic is in `runtime/softfloat.cob` (exact integer softfloat,
  round-to-nearest-even), called as `CALL "cobolc_fop" USING FOP-BLOCK`. `FCTX` tells `RESOLVE-OPERAND`
  whether a float literal is `float` or `double`. Set it before resolving any operand that might be a float.
- **Varargs:** module-defined variadic functions get a hidden buffer pointer (wasm32 layout). libcobolc's
  variadic functions (`printf`) take extras in `CC-ARG`. `DETECT-VARARGS` decides which applies, per call.
- Wide functions' `COMP-3` slots hold any `iN` ≤ i120. First-class `{T, i1}` aggregates use companion slots `%v#1`.
  Wider (whole bytes, ≤ i256: bitfield containers) live in `VH(n)`, 32 bytes, handled by `HUGE-*` before the normal
  dispatch (arithmetic: `CALL "cobolc_hop"`, 32-bit limbs in `runtime/core.cob`; arguments in `CC-HARG`/`CC-HRET`);
  `TYPE-WIDTH` FATALs on them everywhere else.
- **Aggregate values** (DESIGN.md §6g) are one slot per scalar leaf, `%v`, `%v#1`, ... (`FLATTEN`, `LEAF-RANGE`); by value
  through a call they go through memory (`CC-ARG`/`CC-RET` hold an address). `c2cob` and `tests/` take `.ll` files.
- **long double** is `fp128` in VH slots; arithmetic is compiler-rt's soft-float, compiled to COBOL (`build/tf.bc`,
  linked when the IR mentions `fp128`); `fadd fp128` → `CALL "c___addtf3"` (DESIGN.md §6h).
- **Pass 2 folds constant expressions** (`FOLD-CONST-EXPRS`) by rewriting the line text, innermost `( )` first.
- **Names:** a C function `foo` is COBOL program `c_foo`, the same name on both sides, via `MANGLE`.
- **setjmp/longjmp:** longjmp raises `CC-LJ-ACTIVE`, every CALL is followed by a check → `LJ-CHECK` catches it
  (frame ID + site match, then `GO TO SJ-RESUME-k`) or `GOBACK`s. Only in modules that use setjmp.
- **Symbols are hashed** (`HASH-NAME`): locals stamped with `FN-COUNT`, globals indexed lazily.
- **Bitwise ops:** COBOL has none on numbers, so `and`/`or`/`xor` pun both values into `BOP-A`/`BOP-B` (8 bytes) and
  `CALL "CBL_AND"`/`"CBL_OR"`/`"CBL_XOR"`, GnuCOBOL's byte-buffer routines. i1 logic and `xor x, -1` are inlined.

## COBOL gotchas already paid for (add to this list)

- Free format everywhere (`>>SOURCE FORMAT IS FREE`, `cobc -free`). Comments are `*>`.
- **Reserved words bite:** `CH` is reserved (it was renamed `CHR`). Others to avoid include `DATA`,
  `RESULT`, `VALUE`, `LENGTH`, `POINTER`, `ADDRESS` and `FUNCTION`. If `cobc` says
  "unexpected <name>", suspect a reserved word.
- `ED-NUM` writes `NUM-TXT`, and `RESOLVE-OPERAND` calls `ED-NUM`. **Resolve operands first, then format
  numbers**, or your number text gets clobbered (this bit the GEP lowering once).
- Every emitted statement ends with `.` **except** inside `EVALUATE` (`WHEN` lines), where a period
  would end the sentence early.
- A negative literal is fine in `MOVE -1 TO X` but is wrapped in parentheses inside expressions. That's why
  `RESOLVE-OPERAND` returns both `OPX` (for MOVE) and `OPE` (for expressions).
- Reference modification with length 0 is invalid, so guard `n > 0` before `CC-MEM(x:n)`.
- `FUNCTION INTEGER` is floor (good for `ashr`), and `FUNCTION INTEGER-PART` truncates toward 0 (good for `sdiv`).
  `FUNCTION REM` takes the sign of the dividend, like C's `%`.
- clang on wasm32 emits `@__main_void = alias ...` for `main(void)`, which is skipped.
- clang turns dense `switch`es into lookup tables (`@switch.table.*`). To test `EVALUATE`, give cases side effects.
- Labels such as `._crit_edge` become paragraph `BB--_crit_edge`. That's legal and it's staying.
- **Shared scratch is the #1 bug source.** COBOL paragraphs have no locals and can't recurse, so
  every helper writes globals. Known chains: `RESOLVE-OPERAND` → `CONST-GEP` → `TYPE-SIZE` → `REGISTER-STRUCT`.
  These clobber `NUM-TXT`, `TS-SIZE`, `TS-TY`, `SA-*`, `FS-IDX`, `S2-*` and `LK-*`. Rules:
  resolve operands *before* computing sizes you still need, or fix the width first (`SET-PUN-REGS`);
  compute every size *before* `SPLIT-ARGS` when you will iterate its results; and helpers that can
  run mid-iteration use `SPLIT2`, never `SPLIT-ARGS`.
- LLVM defines struct types in *use* order, not dependency order (`%struct.rect` before `%struct.point`).
  Struct layout is therefore lazy, with a fixpoint over the table.
- **Never trust GnuCOBOL with big powers or floats.** cobc constant-folds `2 ** <literal>` in a signed 64-bit
  integer: `2 ** 63` is -2^63, `2 ** 64` is 0 (with a *variable* exponent it's exact). That made every `x >> 63`
  wrong until `27_bits_exact` caught it. Shift lowering emits exact literals (`SHIFT-POWER`); elsewhere use the `POW2`/`TP2` doubling tables. `FLOAT-LONG` arithmetic is decimal-backed and not IEEE: 0.1+0.2 is off
  by 2 ULP. That's why softfloat exists. Exact integer `COMP-3` (38 digits) with DIVIDE…REMAINDER is solid.
- LLVM prints `float` constants as **double** hex bits (`0x4049800000000000` is 59.0f). Convert them exactly.
- Differential testing beats reasoning: `18_float_exact`'s expected output comes from compiling the same C
  natively (`gcc -ffp-contract=off`). Do the same for any new numeric feature.
- `PERFORM VARYING X FROM <expression>` is a syntax error. Compute the start into a variable first.
- **Program names: 31 characters with `cobc -x`, 63 with `-c -frelax-syntax-checks`** (see `cobc_check_valid_name`
  in GnuCOBOL's cobc.c; `-fword-length` does *not* affect it). So generated code and the runtime are compiled `-c`, and
  the executable's `main` is the separate `runtime/cobolc-main.cob`. Libc's longest name is 57 characters. Always
  go through `MANGLE` (it FATALs past 61).
- More reserved words that bit: `FD` (renamed `FDN`). Also, `PERFORM (expr) TIMES` is invalid, so use a variable.
- **LLVM's decimal float constants are not exact.** `9.995000e+01` means "the double nearest to that", and
  GnuCOBOL's `NUMVAL-F` → `FLOAT-LONG` gets it 1 ULP wrong. `FLOAT-DEC` converts with integers (and a bignum
  for extreme exponents). Found because musl printed `printf("%.1f", 99.95)` as `99.9`.
- Lines in libc IR exceed 2 KB (the `strerror` table), so lines are 16 KB and tokens 8 KB. Keep any new
  text buffers at least that big.
- When adding a libc-level feature, run `bin/c2cob -k --wasi` on a test and grep the `.ll` for every
  opcode and `@llvm.*` intrinsic up front. That beats one FATAL per run.
- **GnuCOBOL's default `COB_CFLAGS` (`-ggdb3 -finline-functions`, LTO) make GCC OOM on big programs.** `c2cob`
  exports `-O0 -pipe`. Lua's 30k-line `luaV_execute` compiles in ~2 min that way.
- LLVM spells a backslash in `c"..."` as `\\`, every other escape as `\XX`.
- **Global initializers are walked in place** (`INIT-GLOBAL`: frames of positions into `G-INIT`), never copied per
  level: DOOM's tables are 10,000+ elements on 100+ KB lines. Lines are up to 1 MB; `RECORD-TO-LN` avoids
  `READ INTO`, which would space-fill 1 MB per line. Constant-GEP type text is 1 KB (Csmith's packed
  bitfield structs give literal struct types of 400 bytes: `42_long_lines`).
- **Never scan a big buffer per line.** `TRIM-LN` once walked 16 KB backwards for every IR line, and 2-KB `MOVE`s per
  operand add up too. Lines come from `RECORD VARYING ... DEPENDING ON IR-LEN`. Hot buffers stay 8 KB, and
  only initializer buffers are 32 KB (taken from `LN` via `TOK-POS`/`TOK-LEN`).
- An `EVALUATE` whose only branch is `WHEN OTHER` is a syntax error in GnuCOBOL. The dispatcher
  always emits `WHEN 0` (NULL) for this reason. (Every test broke the moment that went missing.)
- **Profile with callgrind, not gprof:** the time is in libcob and GMP (shared libraries). For the WebAssembly builds,
  `node --cpu-prof tools/web/doom-verify.mjs ...` names every COBOL program (`c_R_DrawSpan_`) and libcob function.
- **GnuCOBOL 3.1 does every `COMPUTE`, `ADD ... GIVING`, `MULTIPLY` and `DIVIDE` in GMP decimals**, even on
  `BINARY-DOUBLE` (no flag changes that: not `-O`, not `-fnotrunc`), and a decimal division trims trailing zeros one digit
  at a time. Binary fields only make it cheaper (`set_llint`, not packed-decimal conversion). Native: `MOVE` between
  same-sized binary or alphanumeric items (`memcpy`), comparisons, `SET` of an `INDEX` item, `ADD`/`SUBTRACT` of
  anything that fits an int TO/FROM a binary field, subscripts by literals or `INDEX` items, and reference-modification
  offsets (any `+ - * /`). **Not** native: `MOVE` between binaries of different sizes or of a literal into one
  (`cob_move`: 22% of DOOM until byte moves; `MOVE ZERO` is a store, `MOVE CC-ONE` a memcpy), and a subscript that is an
  expression (`P2(n + 1)` is `cob_intr_binop`). Any `FUNCTION` call (`MOD`, `INTEGER`) is a GMP division. A literal in
  a reference modification must fit in 31 bits (cobc rejects 2147483648), hence `CC-P2(33)` for 2^32. docs/BENCH.md has
  the profiles.
- **This repo is SHA-256:** `actions/checkout` needs `@v6` (6.0.3+) or `@v7`; older versions init a SHA-1 repo and fail
  with "mismatched algorithms". A test in `tests/` that
  uses `--wasi` needs wasi-libc, so CI's `make test` job builds it (cached).
- **Memory is the expensive part here.** `opt -passes=reg2mem` used to turn every phi and every value used outside its
  block into a store and a load; now phis are slots (ROADMAP 26). `COBOLC_PASSES=reg2mem` still gives the old way.
- **`nsw`/`nuw` arithmetic isn't wrapped** (overflow is undefined). A test whose `int` overflows reads garbage; reg2mem's
  stores used to truncate it back, which hid that in `43_int128` until ROADMAP 26. Checksums in tests are `unsigned`.
- **A block's phis are one parallel copy.** `a, b = b, a + b` makes phis that read each other; sources that are phis of
  the same block go through a temporary (`%d~p`), the rest move directly (`EDGE-COPIES`).
- **Vectors are aggregates** (DESIGN.md §6k): `c2cob` runs opt's `scalarizer`, so the translator sees only vector values,
  constant-index `extractelement`/`insertelement`, vector constants and bitcasts. A check for "is this an aggregate"
  must include `<N x T>` (`X(1:1) = "<" AND X(2:1) IS NUMERIC`; `<{` is a packed struct).
- **Calling conventions are words to skip.** A `static` function is `fastcc`, and `call fastcc <16 x i8> @f` read the
  return type as `fastcc`: a vector or struct result was taken for a scalar (torture pr94524-2, pr70903).
- **The entry block has no label line** but phis name it: it is numbered after the unnamed parameters (`f(i32 %0)`
  starts in `%1`), which `START-FUNCTION` works out.
- **The memory size is in the ABI copybook.** `runtime/cobolc-abi.cpy` says `PIC X(4194304)`; the Makefile seds it into
  `build/rt-<bytes>/` and builds the runtime there, per size. The translator reads the size from `$COBOLC_MEM`.
  GnuCOBOL's largest data item is 256 MB, and it `calloc`s EXTERNAL storage, so never zero `CC-MEM` by hand.
- **A CALL overwrites RETURN-CODE** with the callee's return code. Set RETURN-CODE after your last CALL.
- **Byte-exact input:** `ACCEPT` and `ASSIGN TO KEYBOARD` are line-oriented. Use a record-sequential file of
  1-byte records on `/dev/stdin`. `CBL_READ_FILE` seeks first, so it fails on pipes. `OFF` is reserved, too.
- **libcob's `CBL_` file routines fail on one-character names** (`a`, `d`); `./a` works. `W-FS` prefixes every path
  with `./`. Also: `CBL_OPEN_FILE` access 2 truncates; a read that crosses EOF gives no count (clamp to the size).
- **cobc folds *any* literal-only arithmetic in 64-bit ints**, not just `**`: `4722366482869645213696 / (256)` overflows.
  Never emit two big literals in one operation; compute the result in the translator (`SHIFT-COPOWER`).
- **Odd-width integers load and store their *store size*, ceil(N/8) bytes**, not their allocation size (an `i40` is 5
  bytes, an `i72` 9). Reading more mixes in a neighbour; for wide types it also overflows `TBIG`'s 38 digits *silently*
  (`COMPUTE` without `ON SIZE ERROR` truncates). clang makes these for bitfield containers.
- **Fuzz:** `tools/fuzz.sh` (Csmith). Reduce a failure with creduce, and make the interestingness test run the native
  build under `gcc -m32 -fsanitize=address,undefined`, or creduce "fixes" it with out-of-bounds reads.
- **clang computes shifts speculatively**: a `shl` by >= the width can be poison that a `select` throws away. Never
  compute it (`x * 2^y` overflows, `2^huge` takes forever); `DO-BINOP` guards variable amounts.
- **Past 200,000 lines of COBOL, `c2cob` compiles in parts** (cut at `END PROGRAM`, `COBOLC_PART_LINES`, `COBOLC_JOBS`):
  SQLite's 6.4 million lines of cobc C in one file got gcc OOM-killed in 7 GB.
- **Deep C recursion needs more than 8 MB** here (cobc's frames are big). `cobolc-main.cob` raises the stack limit.
- **Tests with data files:** `tests/NAME.files/` is copied into the scratch dir (`wasi/07_lua_suite`), and
  `tests/NAME.cob` is linked in as hand-written COBOL (`35_interop`).
- **cobc owns some C names:** every program defines `X_` and `X_module_init`. `MANGLE` appends `_x` to C names
  ending in `_` or `_module_init`, so libcob's `cob_init_` and friends can't collide with them.
- `bin/c2cob -k foo.c` writes `foo.cob` next to it, which **overwrites a hand-written `foo.cob`**. Compile COBOL sources'
  C from a scratch directory (`tests/ouroboros/run.sh` does).
- `bin/c2cob` also takes `.bc` and `.a` (bitcode archives) inputs; they are llvm-linked in on the `--wasi` path.
- **The IR is read as text, so string constants can look like IR.** cobolc's own IR has `c"blockaddress(\00"`. Text
  scanners must skip `"..."` (LLVM writes a quote inside a string as `\22`, so raw quotes toggle). `37_ir_in_strings`.
- **Names are longer than you think.** Clang's phi splitting makes `%.ph.ph.ph…` 2,700 characters deep and labels like
  `.splitsplitsplit…_crit_edge`. SSA names over 121 characters become 100 characters + `~` + two hashes (`SHORTEN-SN`),
  and paragraph names over 56 the same way (`MAKE-PARA`): `SYM-NAME` holds 128 and COBOL words stop at 63. Cut
  instead, they collided *silently* (`38_many_labels`).
- **Tokens are 8 KB and 64 per line; anything longer FATALs** (an `indirectbr` reads its list from `LN` by `TOK-POS`).
  cobc's C has one `goto *` target per `PERFORM` return point: over 1,024 of them in the translator itself (limit 8,192).
- **Cross-compiling libcob:** configure can't run test programs, so it *assumed* `long` is 64-bit and left
  `#define COB_LI_IS_LL $COB_LI_IS_LL` in `config.h` (defined, so `#ifdef` is true). On wasm32 every decimal → 64-bit
  binary move then kept 32 bits. `build-libcob-bc.sh` fixes it and fails on any leftover `$placeholder`.
  `tests/ouroboros/03_wide` checks it.
- **libcob reads `errno` after a successful `fopen`**, and wasi-libc leaves `ENOTTY` there (its isatty probe). libcob is
  built with `-Dfopen=cobolc_shim_fopen` (`shim.c`). WASI has no file locks, so `ac_cv_func_fcntl=no`.
- **Under `--wasi`, `main(argc, argv)` gets real arguments** (`cobolc_start` calls libc's `__main_void`, which calls
  `args_get` in `W-ARGV`). The environment holds only the variables named in `$COBOLC_ENV`. Paths are relative to the
  preopened `.`, so absolute paths fail. Tests can have `NAME.args` and `NAME.env` (`wasi/08_argv`).
- **The browser builds skip gcc:** cobc's C goes to wasi-sdk's clang (`tools/web/build-wasm.sh`), linked by wasm-ld with
  libcob and GMP bitcode (LTO). A static `CALL "js_x"` in COBOL is a plain C call, and wasm-ld makes it an import from
  `env` if it's listed in `--imports`; that is how `web/doom/bridge.cob` calls JavaScript. `cobolc_start` ends in
  `STOP RUN`, which would end the instance, so the bridge does its job without it and exports a per-frame tick.
- **V8 rejects a function with more than 50,000 locals**, and clang -O2 is superlinear on giant functions. DOOM's global
  initializers were one 64,000-line program; `WRITE-INIT-PROGRAM` now writes ~2,000-line parts called in order, never
  splitting a `MOVE n TO T32` from its `MOVE T32B ...` (`39_big_init`). DOOM's COBOL is compiled in parallel parts.
- `c2cob -S` stops after writing COBOL; `COBOLC_EXPORTS=f,g` keeps functions only a host calls (internalize drops them).
- **The site's numbers are measured, not typed:** `build-site.sh` writes `data/site.json` from the build it just did.
  The only hand-written facts are in `web/content/content.json`, and each names its source.
- `byval` means the callee owns a copy. Pass the original pointer and a callee that writes to its param
  corrupts the caller. (`14_structs_edge` checks this.)
- **A PIC X(n) flag truncates a longer value silently:** `MOVE "MUL64" TO NA-KIND` with NA-KIND `PIC X(4)` stores
  "MUL6", no `WHEN` matched, and every i64 `mul` vanished from the output. Emitter dispatch ends in `WHEN OTHER FATAL`.
- `CALLEE` has no `@`: `llvm.fshl.i32`'s l/r is `CALLEE(9:1)`. It was `(10:1)`, a ".", so every `fshr` (a variable
  rotate right) was computed as `fshl` until `40_native_alu` compared rotates with gcc.
- `TEST-NUMVAL` (so `IS-LITERAL`) gives up on 40-digit numbers, and `RESOLVE-OPERAND` refuses constants past 64 bits:
  `HUGE-RESOLVE` takes a decimal constant as text, `HUGE-LIT` turns it into 32 bytes by long division.
- `BIT` is reserved too (`USAGE BIT`). And gcc -m32 has no `__int128`: `43_int128`'s expected output is x86-64 clang.
- **glibc is a reference, not an oracle.** glibc 2.39 prints `printf("%#g", 999999.5)` as `1.e+06` (the round-to-even
  carry drops `#`'s zeros) but `9999995.0` as `1.00000e+07`. For a disputed output, build the test `--wasi`: that is
  musl, run through cobolc, a second opinion for free (`44_printf_float`).
- **`SPLIT-TY` was the first word**, so `[3 x i32] %a` had type `[3` (and `{ i32, i16 }` had `{`): now the first
  bracket-balanced token. And a call's callee is the first `@`/`%` token **with a `(`**: `call %struct.Pt @f(...)`
  once called through a "function pointer" named `%struct.Pt` (`48_aggregates`).
- `c2cob -k tests/48_aggregates.c tests/48_aggregates.ll` would have written the linked IR over the hand-written `.ll`;
  `-k` writes `NAME.linked.ll` when `NAME.ll` was an input.
- **`__float128` references:** gcc's `__builtin_fabsl`/`copysignl` round a `__float128` through x87's 80 bits (use
  `__builtin_fabsq`), `quadmath_snprintf` takes one conversion and no other text, and libgcc's default NaN is
  negative where compiler-rt's is positive: never print NaN signs or bits in a long double test.
- **`COMPUTE` keeps the fraction of a quotient** until the final store: `(n + 7) / 8 * 8` is `n + 7`, not n rounded up
  to 8. That made every i129-i256 bitfield container 31 bytes, rounded to 32, and an array of such structs read every
  element after the first at the wrong offset, silently (Csmith seeds 4100, 5026; `50_wide_bitfield_arrays`). Divide in
  its own statement, or use `FUNCTION MOD`.
- **`-m32` computes doubles in x87's 80 bits.** A float reference built with plain `gcc -m32` can differ from IEEE in
  the last bit; build it `-m32 -msse2 -mfpmath=sse`. And libgcc's complex division isn't compiler-rt's: compare
  against the routines cobolc runs (`51_torture_shapes` links compiler-rt's `divdc3.c` into the native build).
- **wasm32's `va_arg` steps at least 4 bytes.** C's promotions hide it, but clang coerces a small struct through `...`
  to an `i16`/`i8`, which still takes a 4-byte slot (`VA-STEP`; gcc torture 931004-4).
- **Torture tests that lean on undefined behaviour** (`(int)2147483648.0f`) pass with gcc and fail with clang; the
  harness builds each natively with both, and only what both pass counts.
- **CC-SP is 16-byte aligned between any two instructions** (prologue allocas, dynamic allocas, byval copies and the
  varargs buffer all round to 16), so nothing re-aligns it at run time.

- **Legacy COBOL links as `tests/NAME.cbl`**, next to an adapter `NAME.cob` (`55_legacy_call`). A first line naming
  `c2cob-cobc: FLAGS` compiles that file with those flags (`-fixed`, `-fsign=EBCDIC`...); `$COBOLC_COBFLAGS` does
  the same for the generated code. GnuCOBOL 3.1 has **no `PROCEDURE DIVISION ... RETURNING`** ("not implemented"):
  a callee answers in RETURN-CODE, and `CALL ... RETURNING` reads it. `PIC 99 COMP` is **1 byte** by default
  (binary-size 1-2-4-8), and `COMP` truncates to the PICTURE unless `-fnotrunc`. A signed DISPLAY number's
  negative last digit is 0x70 + digit (`p`-`y`), or `}`/`J`-`R` with `-fsign=EBCDIC`. DESIGN.md §10 has the table.
- **The stand-in printf's `%.Ns`** read up to the next NUL, ignoring N, until `06_printf` checked it.

## Style

- COBOL keywords in UPPERCASE, and paragraph names that read like verbs (`DO-LOAD`, `EMIT-WRAP-TBIG`).
- Keep emitted lines under about 200 chars (`E-LINE` is 256).
- Error messages begin with `cobolc:` and say what to do next.
- Write commit messages in a straight voice. The comedy lives in the code.
