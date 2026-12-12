# COBOLC roadmap, phase 2

Phase 1 proved the joke works: C through COBOL runs musl, a Forth, and the whole Lua 5.4 interpreter,
with bit-exact floats ([HISTORY.md](HISTORY.md) has the notes). Phase 2 makes it **fast enough to be
dangerous, honest about real programs, and then absurd on purpose**: real I/O, real memory, a fuzzer
grading our semantics, COBOL and C calling each other, then DOOM, then the translator compiling itself.

A milestone is **done** when its test in `tests/pending/` passes and is moved to `tests/`. Speed milestones
are done when `make bench` hits the target on the reference machine. Milestones are in dependency order;
the later ones lean on the earlier ones.

## Where we are (baseline, 2026-12-07)

Reference machine: the 2-vCPU dev container. Native is `gcc -O0`, so this is generous to us.

| Benchmark | What it stresses | COBOL | Native | Ratio |
|---|---|---|---|---|
| `fib(25)` | calls, `add`, compare | 1.0–1.2 s | 0.002 s | ~550× |
| FNV-1a over 200k ints | `xor`, `mul` | **10.7 s** | 0.002 s | ~5,000× |
| the same loop with `+` instead of `^` | `add`, `mul` | 1.1 s | 0.002 s | ~550× |
| harmonic sum, 20k doubles | softfloat `fdiv`/`fadd` | 0.6 s | 0.002 s | ~300× |
| Lua script (`wasi/04_lua`) | everything | ~15 s | ms | |
| Lua build: translate / cobc+gcc | the toolchain | 12 s / ~2 min | | |

The headline: **one `xor` costs ten times what the rest of the loop costs.** `cobolc_bitop` peels 32 bits
off with `MOD 2`, one at a time, and that is 90% of the FNV loop. (`fib(25)` was 0.58 s on a quieter machine;
benchmarks are only comparable on one machine, which is why milestone 12 records the machine.)

## Phase 2 at a glance

| # | Milestone | Needs | Done when | Test |
|---|---|---|---|---|
| 11 | CI on GitHub Actions ✅ | — | `make test` green on every push; wasi tests nightly | the badge |
| 12 | `make bench` ✅ | — | the table above is one command, recorded in `docs/BENCH.md` | — |
| 13 | Computed goto (`indirectbr`, `blockaddress`) ✅ | — | `23_computed_goto` passes; Lua builds with `LUA_USE_JUMPTABLE 1` | `23_computed_goto` |
| 14 | Memory beyond 4 MB ✅ | — | `24_bigmem` passes; `c2cob --mem=N` | `24_bigmem` |
| 15 | stdin, byte-exact ✅ | — | `25_stdin` passes | `25_stdin` (+ `.in`) |
| 16 | Files ✅ | 15 | `26_files` passes | `26_files` |
| 17 | Speed I: bitwise ops without `MOD 2` ✅ | 12 | `fnv` ≤ 1.0 s (from 6.6), `08_bits` still exact | `27_bits_exact` |
| 18 | Speed II: arithmetic and calls ✅ | 12, 17 | `fib` ≤ 0.25 s (from 0.66), Lua ≤ 1.5 s (from 3.1) | bench |
| 19 | Csmith differential fuzzing ✅ (see notes) | 11 | 1,000 consecutive seeds agree with native | regression tests per bug |
| 20 | The Lua test suite ✅ | 13, 15, 16, 18 | a chosen subset of `lua-5.4.7-tests` passes | `wasi/05_lua_suite` |
| 21 | COBOL ⇄ C interop ✅ | — | C calls a COBOL money routine; COBOL calls C's `qsort` | `27_interop` |
| 22 | Capstone: DOOM ✅ | 14, 16, 18 | a Freedoom demo plays to the end in ASCII; exit 42 | `wasi/06_doom` |
| 23 | Ouroboros²: cobolc compiles cobolc ✅ | 14, 18, 19 | the translator, via cobc's C, via cobolc, translates `03_fib` identically | `make stage2` |

Milestones 11–23 are done. The rest add their pending tests when they start (CLAUDE.md, rule 4).

---

## 11. CI on GitHub Actions

Nothing has guarded `main` but discipline. A runner on `ubuntu-24.04`: `apt install gnucobol3 clang llvm`,
`make test` on every push and PR. `make test-wasi` is slow (Lua: ~2 min of gcc, 96 MB object), so it runs
nightly and on demand, with `build/wasi/` cached by the pinned wasi-libc commit
(`tools/build-wasi-libc.sh`). Check the runner's apt `gnucobol3` is 3.x and its LLVM major version, and pin
both in the workflow. If GCC runs out of memory on the Lua build, that is the `COB_CFLAGS` story again.

**Done when:** a green badge in the README, and a PR that breaks `08_bits` goes red.

**Done** (`.github/workflows/test.yml`). One surprise: `actions/checkout` before 6.0.3 can't fetch SHA-256 repositories
(it initializes a SHA-1 repo first). The workflow uses `@v6`. A commit message containing
`[wasi]` also runs the real-libc suite.

## 12. `make bench`

Measure first, then optimize (DESIGN.md §9 has said so all along). `bench/*.c` holds the programs above, plus
the Lua script. `make bench` builds each through cobolc and natively, runs each 3 times, and prints a
table of best-of-3 times and ratios, with the machine (`nproc`, CPU model) in the header. The Lua build time
is a row too, because the toolchain's speed is a feature. Results are appended to `docs/BENCH.md` by hand
when a milestone lands, so the history of speedups is in the repo.

**Done.** `make bench` / `make bench-lua`; baseline and the profiling recipe are in `docs/BENCH.md`.
gprof turned out to be useless (the time is in libcob and GMP, shared libraries it can't see); callgrind
works. First profile: the cost is converting between `COMP-3` fields and GMP numbers, not the arithmetic.

## 13. Computed goto: `indirectbr` and `blockaddress`

GCC's labels-as-values, the trick behind every threaded interpreter, including Lua's `LUA_USE_JUMPTABLE`
(turned off in milestone 10 for this reason). Today `blockaddress(@run, %12)` is an "unsupported operand".

Plan:
- `blockaddress(@f, %bb)` is a number: `f`'s function ID times 65536, plus the block's index in `f`. Pass 1
  numbers every block, so the address is known before the global initializer that holds it is emitted.
- `indirectbr ptr %p, [label %a, label %b, ...]` becomes `EVALUATE V(p) WHEN id-a GO TO BB-a ...`. LLVM lists
  every possible target, so the EVALUATE is complete. `WHEN OTHER` is a loud crash (a jump into another
  function's block is undefined behavior anyway).
- Then flip `LUA_USE_JUMPTABLE` back to 1 in `tests/wasi/04_lua.c` and check that Lua still runs. It may even be faster.

Also, while here: unsupported operands should `FATAL` with the roadmap item they belong to (CLAUDE.md, rule 5).
This one said only "unsupported operand".

**Done** (`23_computed_goto`). As built:
- `blockaddress(@f, %bb)` is rewritten in the line text to `2130706432 + n` (0x7F000000, above any possible
  data address and clear of function IDs). `n` comes from a (function, label) table filled on first sight from
  either end, so no pass-1 work is needed.
- `indirectbr` becomes **`GO TO p1 p2 ... DEPENDING ON T32`**, COBOL's own computed goto (1960), which GnuCOBOL
  compiles to a C `switch`. Gaps and out-of-range values go to an `IB-BAD-n` paragraph that exits 139. A sparse
  target set falls back to an `EVALUATE`.
- **Lua's jump table works, and it's slower:** 12.2 s vs 9.9 s with the `switch`. clang tail-merges all 83
  `goto *disptab[op]` sites into one block, and `reg2mem` demotes every value flowing through it to memory,
  where each access costs a `CC-MEM` slice and a decimal conversion. So `04_lua` keeps `LUA_USE_JUMPTABLE 0`.
  The lesson for milestone 18: in this compiler, **memory traffic from phi demotion is a cost worth measuring**.

## 14. Memory beyond 4 MB

`CC-MEM` is 4 MB, which is a 1990s amount of RAM. DOOM wants about 8 MB, and the self-host wants more.

Measured limits: GnuCOBOL refuses any field over **268,435,456 bytes (256 MB)**, and a 64 MB `EXTERNAL`
item starts instantly (the OS zeroes pages lazily). Plan:
- `c2cob --mem=64M` (default stays 4 MB, so the tests stay fast). The size reaches `cobolc-abi.cpy` as a
  compile-time constant (`>>DEFINE` or a level-78 in the `PIC`; check which one GnuCOBOL 3 accepts), and
  the translator places the stack top, `__heap_end` and `__stack_high` from it. Every runtime object is
  compiled per size (`build/mem-64M/*.o`), because the copybook is the ABI.
- **Function-pointer IDs start at 16,777,216 (16 MB).** With more than 16 MB of memory, a heap address
  could equal a function's ID. Move IDs above the largest memory, to `0xF0000000 + index` (still a valid
  i32 when unsigned, and never a data address under the 256 MB cap). `24_bigmem` checks this explicitly.
- `COBOLC-START` must not zero memory by hand (`CC-MEM` starts as LOW-VALUES), or every program pays for 64 MB.
- libcobolc's `malloc` and wasi's `memory.grow` follow the new top. `memory.grow` could actually grow,
  up to the configured size, so dlmalloc can stop pretending.

**Done** (`24_bigmem`: 24 MB through the stand-in libc; `wasi/05_bigmem`: 40 MB through musl's dlmalloc with
`--mem=64M`). As built:
- `c2cob --mem=SIZE` (2M–256M, multiple of 64K) sets `$COBOLC_MEM` for the translator and makes
  `build/rt-<bytes>/`: a copy of the ABI copybook with the size `sed`ded in (neither `>>DEFINE` nor a level-78
  was needed), and the runtime compiled against it. A test asks for it with a first line `// c2cob: --mem=32M`.
- Stack = top quarter of memory, at most 1 MB, so 4 MB keeps its old map exactly. Globals that don't fit are a FATAL
  that says to use `--mem`.
- Function IDs moved to `0x70000000 + n`.
- No more `MOVE LOW-VALUES TO CC-MEM` at startup: libcob `calloc`s EXTERNAL storage (measured: 256 MB is zero
  and costs 5 ms; zeroing it by hand cost 137 ms).
- `memory.grow` still fails: the heap already spans all of memory, so there is nothing to grow into.

## 15. stdin, byte-exact

`fd_read` on fd 0 is always EOF today. COBOL's `ACCEPT` is line-oriented: it eats newlines, CRs and the final
partial line, and `25_stdin.in` is built to catch exactly that. Use GnuCOBOL's byte-stream routines
instead: `CBL_OPEN_FILE` on `/dev/stdin` (access 1, read) and `CBL_READ_FILE` with explicit offsets,
which hand back raw bytes. A short read at EOF returns the bytes it got, and the next read returns 0.
`fd_fdstat_get` should report fd 0 as a regular file or a character device, to match reality, so musl
buffers correctly. In the stand-in libc, add `getchar` on the same plumbing.

The test runner already feeds `tests/NAME.in` to stdin and runs each test in its own scratch directory.

**Done** (`25_stdin`). As built, the plan changed twice on measurement:
- `CBL_READ_FILE` seeks before every read, which fails on a pipe. And `ASSIGN TO KEYBOARD` is
  line-sequential even with `ORGANIZATION SEQUENTIAL` (it read 4 "records" out of 14 bytes).
- What works: a record-sequential file of **one-byte records** on `ASSIGN TO DYNAMIC "/dev/stdin"`. Every byte
  is a whole record, nothing is translated, and sequential reads never seek. Redirects, pipes and empty input all work.
- A read returns after a newline (a legal short read), so interactive programs don't wait for 1024 bytes.
- `proc_exit` closes stdin first (`ENTRY "cobolc_stdin_close"`), or libcob warns about an "implicit CLOSE".
  That CALL has to come *before* `MOVE ... TO RETURN-CODE`: a CALL overwrites RETURN-CODE.
- Not done: `getchar` in the stand-in libc (non-`--wasi`). It's a paper cut now.

## 16. Files

`26_files` writes, appends, reads back, seeks, renames and deletes a file. Today it doesn't even link:
`path_rename`, `path_unlink_file` and `path_remove_directory` are missing from `runtime/wasi.cob`. Missing
imports should be stubs returning `ENOSYS` with a message, never a link error. Plan:
- **Preopens:** fd 3 is a directory named `.` (`fd_prestat_get` / `fd_prestat_dir_name`), which is how
  wasi-libc resolves relative paths. Absolute paths stay unsupported (WASI's sandbox, and ours).
- **An fd table** in the ABI: per fd, the GnuCOBOL file handle, current offset, and flags (append, read, write).
- `path_open` → `CBL_OPEN_FILE` / `CBL_CREATE_FILE` (+ `O_TRUNC`, `O_EXCL` via `CBL_CHECK_FILE_EXIST`);
  `fd_read` / `fd_write` → `CBL_READ_FILE` / `CBL_WRITE_FILE` at the tracked offset; `fd_seek` is just
  arithmetic on that offset (the file size, for `SEEK_END`, comes from `CBL_CHECK_FILE_EXIST`);
  `fd_close` → `CBL_CLOSE_FILE`; `path_rename` → `CBL_RENAME_FILE`; `path_unlink_file` → `CBL_DELETE_FILE`;
  `path_create_directory` → `CBL_CREATE_DIR`; `fd_filestat_get` → `CBL_CHECK_FILE_EXIST`.
- Errors map to WASI errno values (`ENOENT` is checked by the test).
- `fd_readdir` can wait for the Lua suite or DOOM to need it.

**Done** (`26_files`, and `wasi/06_fs_edge`, which is differential against native: `O_EXCL`, `r+` in place,
`stat`, `mkdir`/`rmdir`, `O_APPEND` vs seeks, reads past the end, a 100 KB round trip). As built:
- One COBOL program, `W-FS`, owns the fd table and stdin. Every file WASI call is an `ENTRY` into it, so they
  share its working storage with no new EXTERNAL ABI.
- `CBL_OPEN_FILE` access 2 creates *and truncates*, so writable opens use access 3 (read/write, neither). `O_CREAT`
  of a new file and `O_TRUNC` go through `CBL_CREATE_FILE`.
- Reads are clamped to the file size (`CBL_READ_FILE` flag 128): a read crossing the end returns the partial
  bytes with no count.
- `stat` tells a directory from a file by asking whether `path/.` exists.
- **libcob's `CBL_` file routines fail on one-character names.** `CBL_CHECK_FILE_EXIST` says "not found" for an
  existing file `a` and finds `./a`. It surfaced as `mkdir("d")` failing. Every path gets a `./` prefix now.
- All the other WASI preview1 imports exist as `ENOSYS` stubs (`W-ENOSYS`), so a libc feature we don't support
  is an error code at run time, not a link failure.
- Not done: directories as fds (`opendir` fails cleanly with `ENOTSUP`), `fd_readdir`, absolute paths
  (only `.` is preopened, as WASI intends), timestamps in `stat`.

## 17. Speed I: bitwise ops without `MOD 2`

`and`/`or`/`xor` are 32 iterations of division each. Two candidates, to be benchmarked against each other:
1. **`CBL_AND` / `CBL_OR` / `CBL_XOR`** (measured to work): pun both operands into 4- or 8-byte
   `BINARY-LONG`/`BINARY-DOUBLE` buffers (`T32B` already exists), call the routine, read the result back.
   That's a few `MOVE`s and one C call instead of a loop. It's endian-agnostic, because bytes are combined bytewise.
2. A 256×256 byte table (64 KB, built once) indexed by byte pairs: 4 lookups per i32.

Also: `shl`/`lshr`/`ashr` by a *constant* use a literal power of two instead of the `POW2` table lookup,
`and x, 2^k-1` becomes `MOD`, and `ctpop`/`bswap` get the same treatment. `08_bits` and `09_overflow` must
stay exact. Add a differential bitwise test (random operands, hash, native `.out`) like `18_float_exact` before changing anything.

**Target:** `fnv` ≤ 1.0 s (from 6.6 s in `docs/BENCH.md`'s baseline).

**Done:** `fnv` 6.6 s → **0.44 s**, and Lua 9.7 s → **3.1 s**, with option 1. `and`/`or`/`xor` (and `ptrmask`)
`MOVE` both values into `BOP-A`/`BOP-B` and `CALL "CBL_AND"`/`"CBL_OR"`/`"CBL_XOR"` inline. Canonical values
are sign-extended to 64 bits, so the result needs no wrap. `cobolc_bitop` is gone. The byte table wasn't needed.

**And a real bug, found by the safety net first.** `27_bits_exact` (every op and shift at 8/16/32/64 bits, signed and
unsigned, against native) failed *before* any change: cobc constant-folds `2 ** <literal>` in a signed 64-bit
integer, so `2 ** 63` is -2^63 and every `x >> 63` on an i64 was wrong. Literal shift amounts now become
exact numbers (`SHIFT-POWER`). That one fix is the whole "constant shifts" item above.

## 18. Speed II: arithmetic and calls

Profile first (milestone 12's recipe). Candidates, cheapest first:
- **Skip the wrap when LLVM promises no overflow.** `add nsw` overflowing is undefined behavior, so its
  result needs no `MOD`. That's one `COMPUTE` instead of two, on most arithmetic. Keep the wrap for
  plain `add` (unsigned wraparound is defined, and `09_overflow` checks it).
- **Binary slots for narrow values.** `V(n)` is `PIC S9(38) COMP-3` (packed decimal, GMP-backed arithmetic). Values
  known to be ≤ i64 could live in a parallel `BINARY-DOUBLE` array, with `cobc -fbinary-size`/
  `-fnotrunc` so GnuCOBOL emits plain C arithmetic. This is the big one, and the risky one: canonical form, the
  `{T, i1}` companions and the wide-integer paths all touch slots.
- **Cheaper calls.** Each call `MOVE`s args through `CC-ARG`, and `LOCAL-STORAGE` is allocated per call.
  Measure what libcob does per `CALL` of a `RECURSIVE` program before deciding anything.
- **`cobc -O`** for small programs (with `-O0` kept for Lua-sized ones, which made GCC run out of memory).

**Targets:** `fib` ≤ 0.25 s (from 0.66 s); Lua ≤ 1.5 s (from 3.1 s after milestone 17; the original target, 4 s, fell
to milestone 17 alone), on the BENCH.md baseline machine.

**Done:** `fib` 0.66 s → **0.25 s**, Lua 3.1 s → **1.2 s** (and `arith`/`fnv` ~10×). Profile first: in `fib`, libcob's
packed-decimal ↔ GMP conversions and `cob_get_int` (a `COMP-3` address in `CC-MEM(V(n) + 1:4)`) were ~60% of the
time; `fib`'s own code was 1.9%. A COBOL microbenchmark then picked the design (numbers in BENCH.md):
- **Binary slots.** `V` is `BINARY-DOUBLE SIGNED` unless the function touches an integer wider than 64 bits
  (`FN-WIDE`, set by `TYPE-WIDTH`/`SIZE-ALIGN`; the declaration is written after the body, so it can know).
- **Wrap by punning.** For i8/i16/i32 `add`/`sub`/`mul`/`shl`, the exact result fits in 64 bits, so
  `COMPUTE T64 = ...`, then `MOVE T64B(1:4) TO T32B`: the low bytes *are* the wrapped value.
- **No wrap for `nsw`.** Signed overflow is undefined behavior, so there's nothing to wrap.
- `28_arith_exact` (differential, UBSan-clean) guards all three, next to `27_bits_exact`.
- Not done, for later: softfloat's internals are still `COMP-3` (`harmonic` barely moved), `alloca` aligns with
  `FUNCTION MOD`, and call overhead (`LOCAL-STORAGE` per call) is untouched. Correctness first: every change runs the full suite,
and `18_float_exact` must stay bit-exact.
- Since (BENCH.md, after milestone 23): the `alloca`s are laid out at compile time, loads and stores are byte moves,
  most integer arithmetic is native C smuggled through `SET`, `ADD` and reference modification (DESIGN.md §3), and
  `norecurse` functions skip `LOCAL-STORAGE`. `fib` 0.037 s, Lua 0.154 s. Still open: softfloat's `COMP-3` internals,
  `LOCAL-STORAGE` for everything else, i64 division and non-byte i64 shifts.

## 19. Csmith differential fuzzing

Hand-written tests find the bugs we thought of. [Csmith](https://github.com/csmith-project/csmith)
generates random, UB-free C programs that print a checksum of their globals: compile each through cobolc
(`--wasi`) and natively, and compare. Native must match wasm32's data model: `clang --target=i386` or `gcc -m32`
(32-bit `long` and pointers), not x86-64. `tools/fuzz.sh N` runs N seeds and saves failing
programs. Each bug found gets a reduced test (`creduce`, if it installs) in `tests/`.

Probably needs `--no-bitfields` and `--no-volatiles` at first. Bitfields are just `and`/`or`/shift, so
they should work, but turn them on deliberately. Fuzz after milestone 17, so it checks the fast bitwise path.

**Done when:** 1,000 consecutive seeds agree, and CI runs 20 seeds per push.

**Done, with one honest asterisk.** `tools/fuzz.sh` (Csmith minimal mode against `gcc -m32 -malign-double`, i.e.
wasm32's ILP32 data model) over seeds 1–1000: **808 agree, 0 miscompile, 0 crash**; 60 stop with a loud,
documented limit; 1 times out; 131 are skipped (Csmith's program ran > 1 s natively). CI runs seeds 1–20.

What it found (every one a silent wrong answer before; regression tests in brackets):
- Big global initializers were cut off at 32 KB by a token buffer that stopped *silently*, and nested literal
  struct types at 256 bytes (128 for a field's type). [`29_bitfield_globals`]
- Odd-width integers (clang's bitfield containers: `i40`, `i72`) loaded and stored their allocation size, not
  their store size: reads mixed in the next element, writes clobbered it. [`30_odd_width`]
- Wide (`i65`–`i120`) shifts and bitwise ops were FATAL; making them work exposed 41 more miscompiles: cobc folds
  *literal* arithmetic in 64-bit ints, the wrap moduli (`2^w`) were stored in 32-character fields, wide loads
  overflowed 38 digits, and wide values were truncated by 64-bit argument registers. [`31_wide_ints`]
- `main(int argc, char **argv)` didn't link.

How: reduce with creduce, and make the interestingness test run the native build under
`gcc -m32 -fsanitize=address,undefined` with gcc and clang agreeing, or creduce "fixes" the bug with
out-of-bounds reads (it did, twice).

Still open (19b): integers wider than 120 bits (`i128`, `i152` bitfield containers: need more than COMP-3's 38
digits), IR lines of 64 KB or more (huge initializers), and seed 464 (3 ms natively, over 60 s in COBOL: a hang or a
pathological slowdown, not yet diagnosed).

19b, first part (after milestone 23): integers of 121 to 256 bits, in whole bytes, live in 32-byte slots `VH(n)`
(DESIGN.md §3), and the instructions clang uses on bitfield containers work on them: load, store, shifts by a
constant, and/or/xor, zext/sext/trunc, eq/ne, freeze [`41_huge_bitfields`]. Still FATAL: arithmetic, ordered
compares and variable shifts on them (`__int128` math), and widths that aren't whole bytes.

19b, second part: `__int128` arithmetic. add, sub, mul, udiv/sdiv/urem/srem, every ordered compare, shifts by a
variable, select, `smax`/`umin`/`abs`, and `i128` arguments, results and varargs, through `cobolc_hop` in
`runtime/core.cob` (DESIGN.md §3) [`43_int128`, against clang and gcc on x86-64, 400 random operand pairs too]. Still
FATAL: widths that aren't whole bytes, and the overflow intrinsics on `i128`.

Seeds 1-1000 again, after that and the native arithmetic: **866 agree, 0 miscompile, 0 crash, 0 timeout**; 131
skipped (native run > 1 s) and 3 loud limits, none of them integers: a literal struct type over 1 KB of text (287,
529) and an IR line over 256 KB (318). Seed 464 runs in time now.

Those three were buffer sizes, not features: the constant-GEP buffers were 256 bytes (the "1 KB" in the message was
wrong), and lines are now 1 MB. All three agree with gcc now, so seeds 1-1000 have **no** loud limits left
[`42_long_lines`].

**Seeds 1001-10000 (December 2026):** 7,823 agree, 1,174 skipped, and 3 findings. Two were one silent miscompile
(4100, 5026): an `i192` bitfield container was sized 32 bytes instead of 24, because `COMPUTE` keeps a quotient's
fraction, so arrays of such structs were indexed at the wrong stride. Fixed [`50_wide_bitfield_arrays`]; both agree now.
The third (9400) was gcc killed for memory while two jobs compiled big programs at once; alone, it agrees. So seeds
1-10000 have no known miscompile. The skips are almost all programs that run long natively: of 165 sampled, 163 were
still running after 20 s (hours, in COBOL), and the 2 that finished (1373, 8568) agree with `NATIVE_TIMEOUT=10
COB_TIMEOUT=1700`.

## 20. The Lua test suite

`lua-5.4.7-tests` (the official one) exercises everything: the GC, string formatting, `goto`, coroutines,
`math`, `utf8`, `pcall` depth. It needs files (`io` reads its own scripts), probably `os.time`/`os.clock`,
and the speed of milestone 18 (the suite runs for seconds natively). Start with a subset that needs no
C-API tests (`ltests`): `bisect.lua`, `sort.lua`, `strings.lua`, `closure.lua`, `nextvar.lua`, `utf8.lua`,
`math.lua`. Vendor the chosen files under `third_party/lua-tests` with its license, and write a
`wasi/05_lua_suite.c` that runs them and returns 42 when all pass.

**Done** (`wasi/07_lua_suite`): **18 files of Lua 5.4.7's own suite pass on COBOL** in one Lua state, about 4.5
minutes: `sort strings closure nextvar utf8 math goto vararg literals bitwise tpack events pm coroutine errors
attrib db big`, with the suite's `_soft` and `_port` switches. The files are vendored unmodified, with their
license, in `07_lua_suite.files/`, which `run.sh` now copies into the test's scratch dir. They're read through
`fopen` → `path_open` → `CBL_OPEN_FILE`, so this also exercises milestone 16. Not included: `calls`,
`constructs`, `locals` (slow on COBOL), `gc` (fails natively here too), and the C-API ones (`api`, `code`: need `ltests`).

What it took. Every item was wrong before, and most were silent:
- **Speculative shifts.** clang turns `y >= 64 ? 0 : x << y` into a `shl` and a `select`, so a shift by 64 or more
  is poison that nobody uses. COBOL computed `x * 2^y` for real and overflowed, or spent forever on `2^huge`. Out-of-
  range variable shift amounts now give 0 without arithmetic. This also fixed Csmith seed 464, the fuzzing timeout. [`34_shift_poison`]
- **`umul.with.overflow.i64`** computed `ua * ub` (up to 2^128, past 38 digits, no `ON SIZE ERROR`), and 64-bit
  rotates (`fshl`) computed `(x mod 2^64) * 2^k`. [`32_overflow_intrinsics`] The 38-digit guard now names the function.
- **The C stack.** Every C call is a COBOL `CALL`, and cobc's frames for big functions are big, so Lua's
  C-stack-overflow tests segfaulted at 8 MB. `cobolc-main.cob` raises the soft stack limit to the hard limit
  (`getrlimit`/`setrlimit`, called from COBOL).
- Platform, not compiler: musl's `setlocale("pt_BR")` succeeds without changing anything, so the host makes
  `os.setlocale` refuse locales other than `C`, like glibc does for missing ones. wasi-libc declares `tmpfile` but
  doesn't define it; the host provides one that fails.

## 21. COBOL ⇄ C interop

A C compiler that targets COBOL should let C use COBOL for what COBOL is for: decimal money.
- **C → COBOL:** a hand-written COBOL program named `c_<name>` is already callable from C (any undeclared
  function resolves to it), and it reads `CC-ARG`. Make that official: `c2cob` accepts extra `.cob`
  files to compile and link, and `include/cobolc.h` documents the ABI (args, return value, and how to reach `CC-MEM`
  through a pointer). The test calls a COBOL routine that computes compound interest in `PIC S9(13)V99 COMP-3` with
  `ROUNDED MODE NEAREST-EVEN` and returns the cents to C.
- **COBOL → C:** a plain COBOL program (not generated) `CALL`s a C function compiled by cobolc, such as musl's
  `qsort` on a table, with a callback written in C. It needs a small COBOL-side copybook that sets up
  `CC-ARG` and calls `cobolc_dispatch` for pointers.
- `27_interop.c` + `27_interop.cob`, so `run.sh` learns to pass a sibling `.cob` file.

**Done** (`35_interop`): `c2cob file.c extra.cob ...` compiles hand-written COBOL against the ABI copybook and links
it in, and `run.sh` passes a test's sibling `NAME.cob`. No translator change was needed. The ABI already was the
interface, which is the nice part. C calls COBOL's `compound_interest` (packed decimal, banker's rounding, checked
against Python's `decimal`). COBOL's `ledger_report` calls C's `sort_accounts`, which calls a C comparator through
`cobolc_dispatch`, and COBOL prints the result with an edited money picture. COBOL can't take a C function's
address, so C hands it one (`comparator()`). The table and rules are in DESIGN.md §10. Not done: an `include/cobolc.h`.
The ABI is small enough that the copybook and §10 are the documentation.

## 22. Capstone: DOOM

[doomgeneric](https://github.com/ozkl/doomgeneric) needs five platform functions: init, draw a frame, sleep,
get ticks, get a key. `DG_DrawFrame` downsamples the 320×200 framebuffer to 80×25 ASCII by luminance and
`DISPLAY`s it with an ANSI home-cursor. The WAD is **Freedoom** (BSD-licensed; id's shareware WAD isn't ours
to vendor). It's read through milestone 16's files, or embedded as a global if that's simpler. No keyboard:
it plays a recorded demo (`-timedemo` or `-playdemo`), and exits 42 after the demo ends, with a frame
hash compared against a native build of the same doomgeneric for the test.

Needs about 8 MB+ of memory (14), files (16) and every bit of speed (18). DOOM is about 60k lines of C; expect
a Lua-sized COBOL program, and a GCC build that tests the `-O0` plan again. Even at one frame per second, "DOOM runs
on COBOL" is the README's new first line.

**Done** (`tests/doom/01_doom`, `make freedoom test-doom`, nightly in CI). doomgeneric (vendored, GPLv2, without
its platform files, 320x200) plus musl: **287,346 lines of COBOL**, translated and compiled in ~80 s, and **60 frames of
Freedoom's demo1 in 24 s (2.5 fps)**. Frame 60's framebuffer hash equals a native gcc build of the same sources. The
platform (`01_doom.c`) has no window, keyboard or clock: time advances when asked, so the run is deterministic.
The WAD is read through `fopen` → `path_open` → `CBL_OPEN_FILE`.

What it took:
- **The global initializer walk, rewritten zero-copy.** DOOM's `finesine` (10,240 entries, a 115 KB IR line) and
  `states` (98 KB) broke both the 64 KB line limit and the 1,024-element split. Initializers are now walked in place
  inside one line buffer (256 KB then, 1 MB now) with a small stack of frames (position, index, element type, address): any number of
  elements, no copies. Lines are read without `READ ... INTO`, which would space-fill 256 KB per line.
- `c2cob` takes several `.c` files (bitcode each, then `llvm-link`), and a test's `// c2cob:` line can name them
  with a glob.
- Platform stubs: `system()` (no shell in WASI) in the test's platform file.
- Not needed, to my surprise: any change to the code generator. The fuzzing and Lua milestones had already found
  what DOOM would have.

## 23. Ouroboros²: cobolc compiles cobolc

The pipeline already emits C: `cobc` turns COBOL into C. So take `src/cobolc.cob`, have `cobc -C` emit
its C, compile that C (plus **libcob**, plus libcob's dependency **GMP**, built with `--disable-assembly`) through
cobolc to COBOL, and build *that*. The stage-2 translator, a COBOL program translated from C that was
generated from COBOL, must translate `03_fib.ll` into byte-identical output to stage 1.

Hard parts we know about: libcob's own use of `setjmp`, `stdio`, `time`, `locale`; GMP's size; files (cobolc
reads `.ll` and writes `.cob`); and memory (the translator's tables are tens of MB). This is the last
milestone for a reason. It could get its own phase.

**Stage A, done:** COBOL programs run through the ouroboros. `tools/build-libcob-bc.sh` (`make libcob-bc`, ~2 min)
builds GMP 6.3.0 and libcob 3.1.2 from Ubuntu's source packages with `tools/ouroboros/wcc`, a compiler wrapper that
emits bitcode and does an honest link check against musl, so `configure` detects what really exists.
`tools/ouroboros/shim.c` stubs what WASI lacks (signals, `dlopen`, `getpid`). `make test-ouroboros` runs
`tests/ouroboros/*.cob` (`cobc -C`, then `c2cob --wasi` on the C plus libcob and GMP). Expected output comes from native
GnuCOBOL. This required dynamic `alloca` (VLAs, `36_vla`) and a `MANGLE` rule: C names ending in `_` or `_module_init`
get an `_x` suffix, because cobc defines those names itself for every program.

**Stage 2, done:** `make stage2` (`tools/ouroboros/stage2.sh`, ~4 min). `src/cobolc.cob` with smaller tables
(sed: 20,000-line body and init buffers, 32,768 symbols, bound checks shrunk with them) goes through `cobc -x -C`
(22.7k lines of C, 96 libcob functions), then through `c2cob --wasi --mem=256M` with libcob, GMP and musl: 12 MB of
COBOL, 2.2 million lines of C from cobc, a 35 MB executable. That translator, given `03_fib.ll`, writes the same 162
lines as stage 1. So do the other 31 tests that need no flags or extra files (`make stage2 T="tests/1*.c"`), floats and varargs included,
at about 400× stage 1's time (`18_float_exact`: 0.18 s → 72 s).

Getting there fixed eight real bugs, most of them silent:

| bug | found as | now |
|---|---|---|
| `indirectbr` lists over 8 KB were cut (cobc's C: one `goto *` target per `PERFORM` return, 9,873 bytes) | "computed goto to a bad label address" | read from the line by position; tokens over 8 KB or past 64 FATAL |
| SSA names over 128 characters collided (`%.ph.ph.ph…`, 2,700 characters) | segfault in `38_many_labels` | hashed (`SHORTEN-SN`) |
| block labels over 63 characters (`.splitsplit…_crit_edge`) | cobc error | hashed (`MAKE-PARA`) |
| `blockaddress(` inside a string constant parsed as IR | FATAL on cobolc's own IR | scanner skips strings (`37_ir_in_strings`) |
| globals capped at 2 MB | FATAL | anything below the stack |
| libcob's `config.h` assumed 64-bit `long` (cross-compiling) | π became 1413754129 | fixed in the build (`ouroboros/03_wide`) |
| libcob read `errno` after a successful `fopen`; WASI has no `fcntl` locks | file status 30 | shim, `ac_cv_func_fcntl=no` |
| `argv` was always empty under `--wasi` | the translator had no input file | `args_get`/`environ_get` in COBOL (`wasi/08_argv`) |

---

## Paper cuts closed (December 2026)

- **`alloca` in loops** was never a leak: C says `alloca` memory lives until the function returns, and that is what
  happens; VLAs in loops are freed each round through `llvm.stacksave`/`stackrestore`. Now checked: 40 live allocas,
  then 20,000 VLAs whose address must not move [`46_alloca_loops`].
- **`__builtin_*_overflow` on `__int128`**: `cobolc_hop` does them in 256 bits and checks that the result fits
  [`47_int128_overflow`, against clang and gcc].
- **Whole aggregates as SSA values**: structs and arrays, nested, as one value per scalar leaf (DESIGN.md §6g):
  `insertvalue`, `extractvalue`, load/store, `select`, `freeze`, and by-value arguments and results. clang's C never
  makes these on wasm32, so the test's IR is hand-written, as another front end would write it (`c2cob` takes `.ll`
  files now) [`48_aggregates`, against the same `.c` and `.ll` compiled natively]. `__builtin_frexp` was the one
  C source of them, `{ double, i32 }`, and works too.
- **`long double`**: IEEE binary128, through compiler-rt's soft-float compiled from C to COBOL by cobolc
  (DESIGN.md §6h), `%Lf %Le %Lg` in the stand-in printf, and musl's own long double `printf` and `strtold` under
  `--wasi` [`49_long_double`, `wasi/09_long_double`, against `__float128` and libquadmath].

## Known paper cuts (small, good first tasks)

- Vectors (`<4 x i32>`, `__attribute__((vector_size))`) → FATAL: ROADMAP 27. `c2cob` turns clang's vectorizers
  off, so only explicit vector code meets this.
- Aggregate *constants* used as values (`insertvalue {i32, i32} { i32 1, i32 2 }, ...`) → FATAL; `undef`,
  `poison` and `zeroinitializer` work. So do integers of 65-120 bits inside an aggregate, except to or from memory.
- `long double`: `fmal` (a fused multiply-add must not round twice) → FATAL, and the stand-in libc has no `sinl`,
  `sqrtl` or other long double math (`--wasi` has musl's). A stand-in `%Lf` over 500 characters prints a marker.
- On integers wider than 128 bits: the overflow intrinsics and funnel shifts by a variable amount → FATAL. clang 18
  refuses `_BitInt` past 128 bits on wasm32, so widths up to 256 share code that is only tested at 128.

## Out of scope, forever (probably)

Threads (one COBOL run unit, one thread), inline assembly beyond the `__stack_pointer` idiom and empty `asm("")`, and
signals. `setjmp`/`longjmp` was on this list once, too.

# Phase 3 (from December 2026)

Phase 2 ended with every milestone done and Csmith seeds 1-10000 clean. Phase 3 widens what C gets tested, then runs
something big, then makes it fast. Same rules: a pending test before each milestone, and "done" is measured.

## 24. gcc's C torture suite

gcc's `gcc.c-torture/execute`: 1,656 small self-checking programs (they `abort()` when wrong), many of them a past
compiler bug each. `tools/get-torture.sh` fetches them (gcc 14.2.0, GPL, so never committed); `tools/torture.sh`
builds each natively with gcc and clang (`-m32`) and through cobolc (the stand-in libc, or `--wasi` when a test needs
more), and only tests both native compilers pass count. Csmith never writes varargs, `asm`, complex numbers or library
calls; these do.

**Done** (December 2026): **1,536 of the 1,576 that both native compilers pass, 97.5%** (80 more fail natively:
nested functions and other GNU C clang lacks, and undefined behaviour gcc and clang read differently). The first run
found a silent miscompile and five missing pieces [`51_torture_shapes`, `52_torture_shapes2`, `wasi/10_math_intrinsics`]:
- a small struct through `...`, which clang coerces to an `i16`, took 2 bytes of the varargs buffer where wasm32's
  `va_arg` steps 4: every later argument came from the wrong place (931004-4, 931004-8);
- `asm("")`, gcc's optimization barrier, in 64 tests: no instructions, so it is translated exactly (DESIGN.md §6i);
- complex `*` and `/` (`__mulsc3`, `__divdc3`...) and float/double to and from `__int128`, from compiler-rt;
- `llvm.bitreverse`; calls with up to 64 arguments (was 32); `llvm.sin` and the other libm intrinsics (`--wasi`).

The 40 left: vectors, 26 (ROADMAP 27); `__builtin_return_address` and `frame_address`, 5 (COBOL has no return address
to give; they stay FATAL, and `return-addr` prints addresses, which never match); WASI has no `mmap` or `tmpnam`, 5;
and clang refuses 4 for wasm32 (`__builtin_longjmp`, an x87 `asm` constraint, a label's address).

## 25. SQLite on COBOL

The amalgamation (one 250,000-line C file) under `--wasi`, running SQL from a script and checked against the native
build's output. The headline after DOOM and Lua, and the hardest test yet of the translator's buffers and the libc.
**Done when** a script of CREATE/INSERT/SELECT/JOIN/aggregate queries gives the native output byte for byte, in CI.

**Done** (December 2026), on the first run [`tests/sqlite/01_sqlite`, `make test-sqlite`, CI job `sqlite`]: SQLite
3.55.0 (`tools/get-sqlite.sh`, pinned by SHA3-256) and a driver in one translation unit, `SQLITE_OS_OTHER` with a VFS
that opens no files and has fixed dice and a stopped clock. A 70-statement script (joins, aggregates, window functions,
recursive CTEs, JSON, dates, `printf`, transactions and savepoints, 3,000 rows sorted and grouped, one deliberate
constraint error) prints 121 rows identical to native gcc's, and gcc `-m32` and clang agree with it. 1.4 million lines
of COBOL (`sqlite3VdbeExec` alone is 72,000), 6.4 million of cobc's C; it runs in 1.7 s, native in 7 ms. The one thing
it needed was in `c2cob`: gcc ran out of memory on the C in one piece, so a module past 200,000 lines of COBOL is
compiled in parts (`COBOLC_PART_LINES`, `COBOLC_JOBS`).

## 26. Phi values in slots, not memory

`reg2mem` turns every phi into a store and a load, and memory is the expensive part (Lua's computed-goto build is 20%
slower than its `switch` because of it). Translate phis directly: each predecessor's branch moves the incoming values
into the phi's slot before its `GO TO`. **Done when** `make bench` improves on Lua and DOOM, and every test, the
torture suite and Csmith 1-1000 still agree.

**Done** (December 2026) [`53_phi_slots`, DESIGN.md §6j]: `reg2mem` is gone. A phi is a slot, and END-FUNCTION adds
each edge's moves before a lone `GO TO`, or in a stub paragraph that a conditional branch, switch case or computed goto
is pointed at; a block's phis are one parallel copy. Values used across blocks stay in their slots too, so SQLite's IR
is half the size. Same machine, old against new: Lua 0.145 s → **0.076 s** (1.9×), DOOM's 60 demo frames 2.16 s →
**1.46 s** (1.48×, same frame hash), arith 1.7×, fnv 1.5×; Lua builds in 46 s instead of 71. `53_phi_slots`' frame
holds its 16-byte buffer and nothing else (48 bytes before). Every test, the torture suite and stage 2 agree, and so
does Csmith: seeds 1-1000 on the final translator (with ROADMAP 27) give **869 agree, 0 miscompile, 0 crash**, and the
same 131 skipped as always (native run > 1 s). Found on
the way: `43_int128` computed a checksum in an overflowing `int` (undefined, and `nsw` isn't wrapped), which reg2mem's
stores had been truncating back.

## 27. Vectors

`<N x T>` values as N leaves (the aggregate machinery of §6g), `extractelement`, `insertelement`, `shufflevector`,
element-wise arithmetic and compares, vector constants. **Done when** the 26 vector tests of the torture suite pass;
then `c2cob` can stop turning off clang's vectorizers if it doesn't cost speed.

**Done** (December 2026) [`54_vectors`, DESIGN.md §6k]: all 26 pass; the torture suite is now **1,562 of the 1,576**
both native compilers pass, **99.1%**. `c2cob` runs opt's `scalarizer`, which leaves only vector values, constant-index
element access, constants and bitcasts; vectors are aggregates. Two of the 26 were not about vectors: a `static`
function is `fastcc`, and "call fastcc <16 x i8>" read the return type as `fastcc` (pr94524-2, pr70903). The 14 left:
return and frame addresses (5, and COBOL has none to give), clang refusing wasm32 (`__builtin_longjmp` twice, an x87
`asm` constraint, a label's address), WASI's missing `mmap` (2), and four printf tests the stand-in libc can't link.
The vectorizers stay off: the scalarizer would undo their work, a loop at a time.

## 28. Legacy COBOL's call surface

Milestone 21 let C call COBOL written for cobolc: a program named `c_<name>` that reads `CC-ARG`. The COBOL
feature audit (issue #1, [AUDIT.md](AUDIT.md)) measured what stored COBOL actually looks like at its boundaries:
fixed format, CALLs with 4 to 8+ arguments, LINKAGE groups and tables of records, BY VALUE, RETURNING, DISPLAY and
packed numbers, built with vendor settings such as SIGN=EBCDIC and NOTRUNC. **Done when** C calls such a program,
unchanged, through an adapter, and reads its data in both GnuCOBOL's default layout and a vendor's.

**Done** (December 2026) [`55_legacy_call`, `56_vendor_layout`, DESIGN.md §10]: `run.sh` links a test's `NAME.cbl`
next to its `NAME.cob`. `c2cob` reads a first line naming `c2cob-cobc: FLAGS` and compiles that file with those cobc
flags (`-fixed`, `-fsign=EBCDIC`, `-fnotrunc`, `-fbinary-size=2-4-8`). The adapter passes C pointers as BY REFERENCE
slices of `CC-MEM`. No translator change was needed. `make test-dialects` showed that the generated code doesn't
depend on these settings either: every test passes with them, and with `-std=mf` and `-std=ibm`.
`tools/emitted-features.sh` answers the audit's "does cobolc emit X?" questions. Found on the way: `PIC 99 COMP` is
1 byte under GnuCOBOL's default (the first run read 0), GnuCOBOL 3.1 has no `PROCEDURE DIVISION ... RETURNING`, and
the stand-in printf ignored `%.Ns` and read on to the next NUL (fixed, `06_printf`).
