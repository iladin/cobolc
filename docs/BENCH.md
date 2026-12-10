# COBOLC benchmarks

`make bench` runs `bench/*.c` (about 30 s); `make bench-lua` adds the Lua build and run (a few minutes).
Each benchmark is timed through COBOL and natively (`gcc -O0`, which flatters us), takes the best of 3, and checks that both
print the same thing. Native runs take about a millisecond, so ratios are shown only when native is measurable.
Only compare numbers taken on the same machine. Append a table here when a milestone changes them.

| benchmark | stresses |
|---|---|
| `fib` | `fib(25)`: calls, `add`, compare |
| `fnv` | FNV-1a over 200k ints: `xor` and `mul` |
| `arith` | the `fnv` loop with `+` for `^`: the loop without bitwise ops |
| `harmonic` | 20k steps of `s += 1.0 / i`: softfloat |
| `lua` | `tests/wasi/04_lua.c`: Lua 5.4 + musl, everything |

## Profiling

**gprof is misleading here.** `COBOLC_CFLAGS='-O0 -pg' COBOLC_LDFLAGS='-pg'` builds fine, but the time is in libcob
and GMP (shared libraries gprof can't see), so it accounts for 0.12 s of a 6.6 s run.

Use callgrind on a smaller input (it runs ~50× slower):

```sh
sed 's/200000/5000/' bench/fnv.c > /tmp/fnv_small.c && bin/c2cob /tmp/fnv_small.c -o /tmp/fnvs
valgrind --tool=callgrind --callgrind-out-file=/tmp/cg.out /tmp/fnvs
callgrind_annotate --inclusive=no /tmp/cg.out | head -40
```

First profile (`fnv`, n = 5000; 2.46 G instructions):

| self | function | what it is |
|---|---|---|
| 18.5% | `cob_decimal_set_field` | loading a COBOL field into a GMP number |
| 8.0% | `__gmpz_n_pow_ui` | powers of ten, for decimal scaling |
| 6.3% | `cob_decimal_get_field` | storing a GMP number back into a field |
| 6.3% | `__gmpz_add_ui` | |
| 4.7% | `__gmpz_get_str` | number → decimal digits (into `COMP-3`) |
| 4.3% | `__gmpz_mul_ui` | |

The arithmetic is not the cost: **moving values in and out of GnuCOBOL's decimal machinery is.** Every
`COMPUTE` on a `COMP-3` field converts each operand to a GMP integer and the result back to packed decimal.
That points milestone 18 at binary slots, and milestone 17 at fewer operations per bit (or none).

## 2026-12-08: phase 2 baseline (commit f1abecc)

2 CPU: Intel(R) Xeon(R) Processor @ 2.30GHz; cobc 3.1.2.0; best of 3

| benchmark | COBOL | native -O0 |
|---|---|---|
| arith | 0.480 s | 0.002 s |
| fib | 0.676 s | 0.002 s |
| fnv | 6.621 s | 0.002 s |
| harmonic | 0.445 s | 0.001 s |
| lua (wasi/04_lua) | 9.714 s | 0.002 s |
| lua build (c2cob, all stages) | 101.4 s | |

## 2026-12-08: milestone 17, bitwise ops via CBL_AND/OR/XOR

Same machine. `and`/`or`/`xor` pun into 8-byte buffers and call GnuCOBOL's byte routines instead of a MOD-2 loop.

| benchmark | before | after | |
|---|---|---|---|
| arith | 0.480 s | 0.472 s | |
| fib | 0.676 s | 0.657 s | |
| fnv | 6.621 s | **0.441 s** | 15× |
| harmonic | 0.445 s | 0.460 s | |
| lua (wasi/04_lua) | 9.714 s | **3.083 s** | 3.2× |
| lua build | 101.4 s | 90.2 s | |

An `xor` is now cheaper than an `add` (`fnv` < `arith`): the add's wrap goes through packed decimal.

## 2026-12-08: milestone 18, binary slots

Same machine. SSA slots are `BINARY-DOUBLE` (native int64) instead of `COMP-3` unless a function touches an integer
wider than 64 bits; i8/i16/i32 results wrap by taking the low bytes of a 64-bit result; `nsw` ops don't wrap.

| benchmark | M17 | M18 | |
|---|---|---|---|
| arith | 0.472 s | **0.049 s** | 9.6× |
| fib | 0.657 s | **0.247 s** | 2.7× |
| fnv | 0.441 s | **0.044 s** | 10× |
| harmonic | 0.460 s | 0.389 s | (softfloat is still `COMP-3` inside) |
| lua (wasi/04_lua) | 3.083 s | **1.198 s** | 2.6× |
| lua build | 90.2 s | 75.3 s | |

From the phase 2 baseline: `fnv` 150×, Lua 8×, `fib` 2.7×. The microbenchmark that chose the design (20M i32 increments):
`COMP-3` + `FUNCTION MOD` 8.9 s; binary + `MOD` 6.9 s; binary + low-byte wrap 0.8 s; binary `nsw` (no wrap) 0.49 s.
Loads: `CC-MEM(V(n) + 1:4)` with a `COMP-3` address 2.0 s, with a binary one 0.31 s (`cob_get_int` was 14.5% of `fib`).

(The ROADMAP's first numbers, 1.0–1.2 s for `fib` and 10.7 s for `fnv`, were taken while the machine was busy.
That's why this table records the machine and why it's best of 3.)

## 2026-12-08: decimal-free hot paths (after milestone 23)

Same machine. A callgrind-style profile of DOOM in WebAssembly (`node --cpu-prof`) put 70% of the time in GMP. GnuCOBOL 3.1
does *every* `COMPUTE`, `ADD ... GIVING`, `MULTIPLY` and `DIVIDE` in decimal, even on `BINARY-DOUBLE` fields, and a
decimal division then trims trailing zeros one digit at a time (`__gmpn_divrem_1`, `__gmpz_divisible_ui_p`). What it
does natively: `MOVE` between same-sized binary or alphanumeric items (`memcpy`), comparisons (`cob_cmp_s64`), and
`ADD`/`SUBTRACT` of a literal to a field. So:

- the `alloca`s at the top of a function are laid out at compile time; `CC-SP` stays 16-byte aligned at every call.
  Before, each one aligned with a `FUNCTION MOD`: 10,213 of DOOM's 13,307.
- shifts by a whole number of bytes, `zext` and `trunc` are byte `MOVE`s; unsigned compares are sign tests; variable
  shift amounts index a table of powers of two instead of computing `2 ** n`.

| | before | after | |
|---|---|---|---|
| fib | 0.247 s | **0.124 s** | 2.0× (the prologue) |
| arith, fnv, harmonic | 0.049, 0.044, 0.389 s | 0.050, 0.046, 0.436 s | unchanged (none of it is in their loops) |
| DOOM in WebAssembly, `doom_init` | 32.0 s | **8.6 s** | 3.7× |
| DOOM in WebAssembly, demo frames | 0.80 fps | **1.81 fps** | 2.3× |
| `FUNCTION MOD`s in DOOM's COBOL | 13,307 | 2,069 | |

DOOM's numbers are from `tools/web/doom-verify.mjs` (node 22): frames after `doom_init`, which itself draws ~41 cheap ones
(title screens, the wipe). The frame 60 hash stayed `9d926b6d9c032a99`, the native one. What's left on top:
`cob_move` between 4- and 8-byte binaries (24%), on every load and store.

## 2026-12-08: byte moves and native arithmetic

Same machine. After the decimal-free hot paths, DOOM's profile was `cob_move` (22%: every i32 load went `T32` → `V(n)`,
a move between binary items of different sizes, which GnuCOBOL does with its general conversion routine) and GMP
divisions: `R_DrawSpan`'s `>> 4` and `>> 26` cost three each, per pixel. So the generated code stopped asking GnuCOBOL
to compute (DESIGN.md §3 has the forms, `tests/40_native_alu.c` checks them against `gcc -m32`):

- **Byte moves.** Each slot has a byte view `VX(n)`. Loads, stores, `zext`, `trunc`, byte shifts, byte masks
  (`x & 255`) and constants (`X"..."`) are `memcpy`; sign-extension is a one-byte compare and a `memset`.
- **Native arithmetic.** GnuCOBOL compiles `SET` of an `INDEX` item, `ADD`/`SUBTRACT` of an int to a field, and
  reference-modification offsets to plain C. Adds, subtracts and address arithmetic go through `CC-XI`;
  multiplication by a constant doubles and adds; shifts, divisions, remainders, rotates and general multiplication
  write each result byte with `MOVE CC-ID(<C expression> + 1:1)`. i64 add/sub work in 32-bit halves, i64 mul on 16-bit
  limbs.
- **norecurse functions** (LLVM's attribute) keep their slots in `WORKING-STORAGE`: no allocation per call.

| | before | after | |
|---|---|---|---|
| fib | 0.124 s | **0.037 s** | 3.4× |
| arith | 0.050 s | **0.021 s** | 2.4× |
| fnv | 0.046 s | **0.021 s** | 2.2× |
| harmonic | 0.436 s | 0.431 s | unchanged: softfloat's own arithmetic is still `COMP-3` |
| lua (wasi/04_lua) | 1.198 s | **0.154 s** | 7.8× |
| lua build (c2cob, all stages) | 101.4 s | 81.1 s | |
| DOOM in WebAssembly, `doom_init` | 8.6 s | **0.9 s** | 9.5× |
| DOOM in WebAssembly, demo frames | 1.81 fps | **36-44 fps** | ~22× (three runs) |
| DOOM's COBOL / its C (cobc's) | 279,790 / 2,524,115 lines | 341,775 / 1,818,287 lines | more COBOL, less C |

DOOM, step by step (`node --cpu-prof` of `tools/web/doom-verify.mjs` after each; frame 60 hashed `9d926b6d9c032a99` every
time):

| step | `doom_init` | frames |
|---|---|---|
| decimal-free hot paths (above) | 8.8 s | 2.1 fps |
| byte moves for loads, stores, casts, constants | 3.9 s | 3.2 fps |
| native add/sub, address arithmetic, constant multiplies and shifts | 2.4 s | 21.8 fps |
| division, variable shifts, rotates, `mul` of two variables | 1.1 s | 28.9 fps |
| byte masks, byte shifts straight into slots, `norecurse` slots in WORKING-STORAGE | 1.0 s | ~29 fps |
| i64 add/sub/mul (the verify hash: FNV-1a 64 over 64,000 pixels) | 0.9 s | 36-44 fps |

The jump at the third step is `R_DrawSpan`: its `position >> 4` and `>> 26` per pixel were three GMP divisions each.
What's left on top: `cmap_to_fb` (palette to RGBA, three variable shifts and two `CBL_OR`s per pixel) is a third of a
frame, and `LOCAL-STORAGE` allocation for the functions that may recurse is ~8%.

The translator gains too, where it runs as generated COBOL: stage 2 (`make stage2`, cobolc compiled by cobolc)
translates `18_float_exact` in 8 s instead of 72, `20_varargs_mixed` in 6 s instead of 64, and the whole `make stage2`
takes under two minutes.

## 2026-12-10: ROADMAP 26, phis in slots (commit 69d7800)

`reg2mem` turned every phi, and every value used outside its block, into a store and a load through `CC-MEM`; now they
stay in their slots (DESIGN.md §6j). Same machine (2 CPU Xeon @ 2.30GHz, cobc 3.1.2), `COBOLC_PASSES=reg2mem` for the
old translation, best of 3 (DOOM: best of 2, natively compiled, not WebAssembly):

| | reg2mem | phis in slots | |
|---|---|---|---|
| fib | 0.035 s | 0.029 s | 1.2× |
| arith | 0.020 s | 0.012 s | 1.7× |
| fnv | 0.020 s | 0.013 s | 1.5× |
| harmonic | 0.373 s | 0.373 s | unchanged (softfloat) |
| lua (wasi/04_lua) | 0.145 s | **0.076 s** | 1.9× |
| lua build (c2cob, all stages) | 71.3 s | 45.9 s | |
| DOOM, 60 demo frames (tests/doom) | 2.16 s | **1.46 s** | 1.48×, frame 60 `9d926b6d9c032a99` both |
| SQLite's IR (tests/sqlite) | 31 MB | 15 MB | |
