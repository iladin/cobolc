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
