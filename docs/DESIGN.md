# COBOLC design: mapping C onto COBOL

This document covers how each piece of C (via LLVM IR) is represented in COBOL, where the mapping is
clean, and where it fights back. Read it before changing any lowering in `src/cobolc.cob`.

## 1. Why go through LLVM IR, and why wasm32

Clang resolves all of C's hard surface parts before we see anything: the preprocessor, typedefs, implicit
promotions, struct syntax and most undefined behavior. What reaches us is about 60 typed, assembly-like
instructions. We translate IR **text** to COBOL **text** (like `llvm-cbe`), not through a real LLVM backend,
because real backends assume registers and machine instructions.

`--target=wasm32` gives 32-bit pointers, little-endian layout, a trivial ABI and natural alignment.
It also sets up wasi-libc as the route to a real libc (ROADMAP milestone 6).

Phi nodes are translated as they are (§6j). Until ROADMAP 26, `opt -passes=reg2mem` demoted every phi, and every
value used outside its block, to an `alloca` plus loads and stores: simple, and slow, since memory is the expensive part.

## 2. Memory model

C requires flat, byte-addressable memory where `&x` is a number. COBOL has named, typed fields.
We bridge them by making one enormous field:

```
01 CC-HEAP EXTERNAL.
   05 CC-MEM PIC X(4194304).
```

(4 MB by default. `c2cob --mem=64M` builds with a bigger one, up to GnuCOBOL's 256 MB limit for a data item;
the Makefile builds a runtime per size in `build/rt-<bytes>/`.)

| Region | Addresses | Notes |
|---|---|---|
| NULL guard | 0 – 1023 | Address 0 is NULL. Nothing lives below 1024. |
| Globals | 1024 ↑ | Laid out by the translator, initialized by `COBOLC-INIT`. |
| Heap | `CC-BRK` ↑ | Bump allocator, 16-byte aligned, 8-byte size header per block. |
| Stack | ↓ top of memory | `alloca` subtracts from `CC-SP` and aligns down. The top quarter, at most 1 MB. |

Loads and stores pun bytes and integers through REDEFINES:

```cobol
01 T32  USAGE BINARY-LONG SIGNED.
01 T32B REDEFINES T32 PIC X(4).

*> %v = load i32, ptr %p
    MOVE CC-MEM(V(3) + 1:4) TO T32B.
    MOVE T32 TO V(9).
```

`BINARY-LONG` and its relatives are native-endian, which is little-endian on x86/ARM and matches wasm32. If you ever run
this on a big-endian mainframe, all byte-level punning (reading an `int` as `char`s) will flip.
That would arguably be the most authentic configuration.

## 3. Values and integer semantics

Every SSA value `%x` becomes `V(n)` in the function's `LOCAL-STORAGE` (so recursion works), declared
`BINARY-DOUBLE SIGNED OCCURS <count>`, or `PIC S9(38) COMP-3` in a function that uses integers wider than 64 bits.
Fast paths (milestone 18): i8/i16/i32 `add/sub/mul/shl` wrap by taking the low bytes of a 64-bit result, and
`nsw` ops don't wrap at all (signed overflow is undefined). The count is only known at the end of the function, which is
why bodies are buffered. COBOL insists that you declare everything up front.

**Canonical form:** a value is always held as the *signed* interpretation of its LLVM type. An i32
holding `0xFFFFFFFF` is stored as -1, and `i1` is 0 or 1. LLVM integers have no signedness of their own, since the
operation decides, so:

| IR | COBOL |
|---|---|
| `add/sub/mul` | `COMPUTE TBIG = a op b`, then wrap |
| wrap to width w | `COMPUTE V = FUNCTION MOD(TBIG + 2**(w-1), 2**w) - 2**(w-1)` |
| `sdiv` | `FUNCTION INTEGER-PART(a / b)` (truncates toward zero, like C) |
| `srem` | `FUNCTION REM(a, b)` (sign of dividend, like C) |
| `udiv/urem` | the same, after `FUNCTION MOD(x, 2**w)` on both operands |
| `shl` | `a * 2**b`, then wrap |
| `ashr` | `FUNCTION INTEGER(a / 2**b)`, which is **floor**, so `-7 >> 1 == -4` |
| `lshr` | `FUNCTION INTEGER(MOD(a, 2**w) / 2**b)` |
| `icmp s*` | plain `IF a < b` |
| `icmp u*` | `IF FUNCTION MOD(a, 2**w) < FUNCTION MOD(b, 2**w)` |
| `zext` | `FUNCTION MOD(a, 2**from)` |
| `sext` | no-op (already canonical), except from i1: 1 becomes -1 |
| `trunc` | wrap to the target width |

That table is the general form, and what a function with wide (`COMP-3`) slots still gets. Narrow functions get
the native forms below. `TBIG` is `PIC S9(38) COMP-3`: 38 decimal digits, enough for an i64 × i64 (or `i64 << 63`) before
wrapping. GnuCOBOL does intermediate arithmetic with arbitrary precision (GMP), so none of this
overflows. COBOL's decimal heritage turns out to be very good at being wrong in exactly C's way on purpose.

**Native forms (narrow functions).** GnuCOBOL 3.1 sends every `COMPUTE` through GMP decimals, even on
`BINARY-DOUBLE`. Four things it compiles to plain C, measured in its output: a `MOVE` between alphanumeric items (or
same-sized binaries) is `memcpy`; `SET` of an `INDEX` item is an `int` assignment, so it wraps mod 2^32; `ADD`/`SUBTRACT`
of something that fits an `int` (a literal, an `INDEX` item) to a binary item is `+=`; and a reference modification's
offset is C arithmetic, `*` and `/` included. So each slot `V(n)` has a byte view `VX(n)`, and:

| IR | COBOL |
|---|---|
| `load i32` | the 4 bytes into `VX(n)(1:4)`, then sign-fill bytes 5-8 from byte 4 (`IF VX(n)(4:1) >= X"80"`, a C compare) |
| `store`, `zext`, `trunc`, constants | byte `MOVE`s; a constant is an `X"..."` literal |
| `add/sub` (i8-i32), `getelementptr` | `MOVE a TO V(d)`, `SET CC-XI TO b`, `ADD CC-XI TO V(d)`, then sign-fill to the width |
| `mul` by a constant, `shl` | doubling and adding: `SET CC-XI TO V(d)`, `ADD CC-XI TO V(d)` (which is `2·d mod 2^32`) |
| `lshr`, `ashr`, `udiv`, `sdiv`, `urem`, `srem`, `mul` | the result's bytes, one `MOVE` each, read back from `CC-ID` |

`CC-ID` (in the ABI) is the 256 bytes 0..255, so `MOVE CC-ID(e + 1:1) TO VX(d)(j:1)` stores the value of the C
expression `e` as a byte, if it is in 0..255. Byte j of any nonnegative quantity Q is `Q / 2^8j - Q / 2^(8j+8) * 256`,
so a quotient, a remainder or a product's low 32 bits (split so that nothing passes 2^63) is a few such `MOVE`s.
Signed results are made nonnegative first (`+ 2^31`) and the bias taken off after. i64 `add`/`sub` work in 32-bit
halves (the carry is part of the high half's expression), i64 `mul` on 16-bit limbs with the carries stored a byte at a
time, and i64 `sdiv` checks at run time that its operands are under 2^62, divides magnitudes, and jumps to the general
`COMPUTE` otherwise. `tests/40_native_alu.c` checks all of it against `gcc -m32`.

Integers of 121 to 256 bits (clang's containers for packed bitfields: a 162-bit struct is one `i168`) don't fit in
COMP-3's 38 digits. They live in `VH(n)`, 32 bytes of two's complement, sign-extended, beside the function's other
slots; `VHN(n, k)` is byte k as an unsigned number. Loads and stores move bytes, and/or/xor call `CBL_AND` and friends
over 32 bytes, eq/ne compare the bytes, and a shift by a constant writes each result byte through `CC-ID` from two
source bytes: `(VHN(s, i) * 4 - VHN(s, i) * 4 / 256 * 256) + VHN(s, i - 1) / 64` for `shl` by 2. Constants are
turned into bytes by long division in the translator.

Arithmetic on them (`__int128`) is `CALL "cobolc_hop" USING "+016" VH(a) VH(b) VH(d)` (`runtime/core.cob`): one
character for the op and the width in bytes. The runtime views the 32 bytes as eight `BINARY-LONG UNSIGNED` limbs and
does grade-school arithmetic with `COMP-3` products: add/sub/mul with carries, then cuts the result to N bits and
sign-extends it again. Division takes magnitudes (sdiv/srem negate first and fix the signs after, C truncation);
a divisor under 2^94 is long division a limb at a time, `(R * 2^32 + limb) / D` staying inside 38 digits, and a
bigger one is restoring division a bit at a time. Shifts by a variable amount, and of a constant, go through it too;
ordered compares write `"<"`, `"="` or `">"` into `CC-H3(1:1)`, which `smax`/`umin`/`select`-style picks then test.
`i128` arguments and results travel as 32 bytes in `CC-HARG(n)` / `CC-HRET`; through `...` they take a 16-byte slot
aligned to 16, which is what wasm32's `va_arg` reads. `tests/43_int128.c` is differential against native clang and gcc.
Only i128 is tested: clang 18 refuses `_BitInt` past 128 bits on wasm32, so the wider widths share untested code.

A function only learns that it is wide (an `i96` further down) after its earlier instructions are emitted, so each
narrow instruction is emitted twice, tagged: `!N` lines (byte views, native forms) and `!W` lines (the general form).
`END-FUNCTION` keeps the set that matches the slots it declares.

**Bitwise ops** have no COBOL equivalent. Options considered:
GnuCOBOL's `CBL_AND`/`CBL_OR`/`CBL_XOR` (which work on byte buffers, not numbers), or arithmetic. We chose
arithmetic: `cobolc_bitop` peels bits off with `MOD 2` and halving, and exits early once both operands are 0.
Special cases inlined by the translator:
- `and/or/xor i1` become `IF` statements.
- `xor x, -1` (that is, `~x`) becomes `-1 - x`.

## 4. Functions and the calling convention

```
PROGRAM-ID. CFN-0001 AS "c_fib" RECURSIVE.
```

- One RECURSIVE program per C function. The external name is `c_` + the C name (with `.` → `_`).
- **ABI** (`runtime/cobolc-abi.cpy`): caller does `MOVE arg TO CC-ARG(i)`, `CALL "c_f"`,
  `MOVE CC-RET TO V(k)`. The callee copies `CC-ARG` into its own `V(...)` first thing. That makes these "registers",
  invented in COBOL.
- Frame: `FRAME-SP` (LOCAL-STORAGE) saves `CC-SP` on entry, and `ret` restores it, which pops every
  `alloca` of the call at once.
- `cobc -fstatic-call` makes literal `CALL`s direct C calls, so no dynamic loader is involved.
- Calls to external functions (`printf`) resolve to `c_printf` in `libcobolc`, and their variadic extras just occupy
  more `CC-ARG` slots. Variadic functions *defined in the program* use the wasm32 convention instead: the
  caller packs the extras into an aligned stack buffer and passes its address as a hidden last argument,
  which `va_start` hands to clang's own `va_arg` code.

## 5. Control flow

| IR | COBOL |
|---|---|
| basic block `7:` | paragraph `BB-7.` |
| entry block | paragraph `BB-ENTRY.` (LLVM forbids branching to it) |
| `br label %7` | `GO TO BB-7.` |
| `br i1 %c, label %a, label %b` | `IF V(c) NOT = 0 GO TO BB-a ELSE GO TO BB-b END-IF.` |
| `switch` | `EVALUATE v WHEN 1 GO TO ... WHEN OTHER GO TO ... END-EVALUATE.` |
| `ret` | `MOVE v TO CC-RET. MOVE FRAME-SP TO CC-SP. GOBACK.` |
| `unreachable` | display a message, `RETURN-CODE 134`, `STOP RUN` |

LLVM's unstructured CFG maps onto `GO TO` with zero impedance. Dijkstra would weep.

## 6. Globals

The translator lays globals out from address 1024 as it reads them (LLVM prints all globals before
functions) and records `@name → address` in the symbol table. Their initializers become `MOVE`s in
`COBOLC-INIT`, called before `main`:

- `c"Hello\0A\00"` becomes `MOVE X"48656C6C6F0A00" TO CC-MEM(1025:7).` (in 32-byte chunks)
- scalars and `[T a, T b, ...]` arrays are punned in through `T8/T16/T32/T64`
- `zeroinitializer`: no code needed, since `CC-MEM` starts as LOW-VALUES
- `ptr @other` is the other global's address, so it must already be defined (forward refs → FATAL)

## 6b. Structs

`%struct.p = type { i32, ptr }` goes into a struct table, and the layout uses wasm32 rules (each field aligned
to its own alignment, size rounded to the largest; `<{ }>` packed means alignment 1). LLVM prints struct
types in order of first *use*, so a container can appear before its members. Layout therefore resolves
lazily, with a fixpoint, because COBOL paragraphs can't recurse. A GEP step into a struct adds the field's
byte offset, a constant the translator knows. A constant GEP used as an operand is folded to a plain address.
`byval` arguments are copied onto the stack before the call, since the callee owns its copy.

## 6c. Function pointers and the two-pass read

The translator reads the `.ll` file twice (`CLOSE` + `OPEN INPUT`, the COBOL way). Pass 1 learns every
function name, struct type and global address, and pass 2 emits code, so nothing is ever referenced before it's
known. A function's address is an ID (`0x70000000 + n`, above any memory size), and an indirect call goes through `cobolc_dispatch`,
a generated `EVALUATE CC-FN` that `CALL`s the right program. Function pointers in COBOL are a lookup
table and a switch statement, which is also how most C programmers first meet vtables.

## 6d. Floating point: softfloat, in COBOL

GnuCOBOL's `FLOAT-LONG` arithmetic goes through decimals and isn't IEEE-exact (measured: `0.1 + 0.2` is
2 ULP off, and overflow is a SIZE ERROR, not infinity). So float values are just their bit patterns, and
`runtime/softfloat.cob` implements IEEE 754 binary32/binary64 with integer arithmetic. It unpacks to
`M × 2^E`, computes exactly in 38-digit `COMP-3`, and packs with round-to-nearest-even. The translator
emits `CALL "cobolc_fop" USING FOP-BLOCK` for every float op. `18_float_exact` checks thousands
of random operations bit for bit against x86 hardware, and they all match.

## 6e. Being the linker, for wasi-libc

With `--wasi`, cobolc compiles a whole program *including the C library*. That makes it the linker too:
- It allocates `external` globals and gives linker symbols (`__heap_base`, `__heap_end`, `__stack_high`)
  addresses that match the memory map: heap from after the globals to the stack, stack in the top quarter of memory (at most 1 MB).
  `wasm.memory.grow` always fails, so dlmalloc lives within that region.
- It resolves `alias`es, runs `llvm.global_ctors` in `COBOLC-INIT`, and calls `exit()` after `main` so stdio flushes.
- It folds the constant expressions clang leaves in operands. With no recursion, folding is done by
  repeatedly rewriting the innermost `( ... )` in the line text.
- It keeps C names: `foo` is program `c_foo`. That needs GnuCOBOL's 63-character limit, which only applies to
  code compiled `-c -frelax-syntax-checks` (not `-x`). So the executable's `main` is a separate stub.
WASI imports, libc's only contact with the "OS", are COBOL programs in `runtime/wasi.cob`.

## 6f. setjmp/longjmp: exceptions, the old way

There are no exceptions in COBOL, so a `longjmp` is a flag. `longjmp(buf, v)` stores the target (frame ID, setjmp site,
stack pointer, value) in `CC-LJ-*` and returns normally. In any module that calls `setjmp`, every `CALL` is
followed by `IF CC-LJ-ACTIVE NOT = 0 GO TO LJ-CHECK`. Each function's `LJ-CHECK` either recognises its own frame
and site (it restores `CC-SP`, stores the value as setjmp's result and `GO TO SJ-RESUME-k`, a paragraph opened right
after the inlined setjmp) or `GOBACK`s to its caller, which checks again. Frame IDs come from a counter
(`CC-FRAMES`), so recursion is handled.

## 6g. Aggregates as SSA values

A struct or array value lives in one slot per scalar *leaf*: its fields, flattened through nested structs and arrays in
layout order (`FLATTEN`, an explicit stack because paragraphs can't recurse). Leaf 0 is the value's own slot `%v`,
leaf k is `%v#k`, so the `{T, i1}` of an overflow intrinsic or `cmpxchg` is just a two-leaf aggregate. `extractvalue`
and `insertvalue` turn their index path into a range of leaves (`LEAF-RANGE`, counting the leaves of the siblings
before each index) and move slots; a load or store moves each leaf to or from its offset with the usual byte puns;
`select` and `freeze` go leaf by leaf. An i128 leaf has a VH slot like any huge value; one of 65-120 bits can be moved
between slots but not to memory.

By value across a call, an aggregate travels through memory, as `byval` does: the caller stores the leaves in a fresh
stack slot and passes its address in `CC-ARG(n)`; the callee loads them at entry. A result goes just below the
callee's frame (dead once it returns, and the caller reads it before anything else can run), with `CC-RET` pointing
there. clang's C on wasm32 never makes aggregate SSA values (structs go by `sret`/`byval`), so `48_aggregates.ll` is
hand-written IR, the way Rust or Swift would write it, linked with C.

## 6h. long double: compiler-rt, compiled to COBOL

wasm32's `long double` is IEEE binary128 (`fp128`). Its bits ride in VH slots like an i128, so loads, stores,
arguments, `select` and `bitcast` need nothing new, and `0xL<low 64><high 64>` constants become 32 bytes. The
arithmetic is not softfloat.cob's, whose 38-digit `COMP-3` can't hold a 226-bit product: it is LLVM's compiler-rt
(`third_party/compiler-rt-tf`: `__addtf3`, `__letf2`, `__fixtfti`... C written with `__int128`), compiled to wasm32
bitcode by `make` and linked by `c2cob` into any program that mentions `fp128`. The translator turns `fadd fp128` into
`CALL "c___addtf3"` (fp128 arguments in `CC-HARG`, results in `CC-HRET`); each `fcmp` predicate is `__letf2`,
`__getf2` or `__unordtf2` against zero; `fneg`, `fabs` and `copysign` flip the sign bit in place. `frem` is musl's
`fmodl`, vendored beside them as `__cobolc_fmodl`. So long double arithmetic is C, translated by a C compiler written in
COBOL into COBOL, running on cobolc's own 128-bit integers (`cobolc_hop`).

Printing: the stand-in printf's `%Lf %Le %Lg` use the same decimal bignum as `%f` (§6d), widened to 600 limbs for
binary128's ±16,383 exponent. Under `--wasi`, `c2cob` links wasi-libc's long double printf/scanf over the default one
(`llvm-link --override`), and musl formats and parses long doubles itself, with all of its binary128 arithmetic
lowered as above.

## 6i. Things gcc's torture suite asked for

- **`asm("")`**, gcc's optimization barrier, has no instructions, so it can be translated exactly: nothing, and an output
  tied to input k (`"=r,0"`) is that input (`DO-EMPTY-ASM`, reading the asm text, constraints and arguments from the
  line). Any real instruction is wasm, and an untied output would be undefined: both stay FATAL.
- **libm intrinsics**: clang turns `sin(x)`, `pow(x, y)`... into `llvm.sin.f64` and so on (errno never matters on
  wasm32). They become calls to libm's `sin`/`sinf`/`sinl`; only `--wasi` has a libm, and `c2cob` keeps those functions
  through internalize when the IR uses them.
- **compiler-rt beyond long double**: complex `*` and `/` (`__mulsc3`...) and float/double to and from `__int128`
  (`__fixsfti`...) are linked from the same `build/tf.bc`.
- **Arguments**: `CC-ARG`, `CC-WARG` and `CC-HARG` have 64 slots (`multi-ix` calls with 41).

## 6j. Phis, without reg2mem

Every SSA value already has a slot in the function's `LOCAL-STORAGE`, found by name (so a use that comes before its
definition in the text, which dominance allows, gets the same slot). A phi is one more slot, written on the edges into
its block. The branch is usually translated before the block it feeds, so the translator records as it goes and
finishes at `END-FUNCTION`:

- **phis** (`RECORD-PHI`): read from the line, not the tokens, because a dispatch loop's phi can have hundreds of
  entries; an entry's block is what follows its last comma at depth 1 (values like `{ i32 1, i32 2 }` have commas).
- **edges** (`REC-EDGE`): every branch target, with the body line that names it. Blocks are numbered by paragraph name.
- **moves** (`EXPAND-PHIS`): for a lone `GO TO`, written just before it. For an `IF`, a switch case or a computed
  goto's `GO TO ... DEPENDING ON`, the target is renamed to a stub paragraph `PHE-n` (after the last block) that moves
  and jumps on. One stub per (from, to), since a switch's cases can share a target and the phi then lists it twice.
- **parallel copy** (`EDGE-COPIES`): a block's phis read their values at once. A source that is another phi of the
  block is copied to a temporary `%d~p` first; the rest can't be disturbed and go straight in.
- each move is `%d = freeze T %v` through the ordinary emitters, so integers, floats, huge integers and aggregates are
  all covered; `undef` and `poison` sources move nothing.

The entry block has no label line, but phis name it: it is numbered after the unnamed parameters.

## 6k. Vectors

GCC's vector extensions (`typedef int v4si __attribute__((vector_size(16)))`) reach the translator as `<4 x i32>`.
`c2cob` runs LLVM's `scalarizer` pass first, which turns every element-wise operation, compare, `select`,
`shufflevector` and variable-index element access into scalar instructions on `extractelement`/`insertelement` with
constant indices. What is left is vectors as values, and they are aggregates (§6g): one slot per element.

- **Layout**: elements packed; the vector aligned to its size rounded up to a power of two (`<3 x i32>` is 12 bytes in
  16), which is LLVM's default and what wasm32 gets. A vector of `i1` in memory is FATAL.
- **`extractelement`/`insertelement`** with a constant index are `extractvalue`/`insertvalue`.
- **Constants** (`<i32 1, i32 2>`) give their elements as leaves, as call arguments, stores and global initializers.
- **`bitcast`** between a vector and an integer, or two vector shapes, stores the leaves just below `CC-SP` (free
  between instructions) and loads them back as the other type.
- Loads, stores, phis, `select` on an `i1`, arguments and returns go through the aggregate paths unchanged.

## 7. Output file shape

```
COBOLC-START     entry: zero memory, set CC-SP, CALL init, CALL "c_main", RETURN-CODE = CC-RET
CFN-0001..n      one per C function
COBOLC-INIT      global initializers, then sets CC-BRK past the globals
COBOLC-DISPATCH  EVALUATE CC-FN -> CALL, for indirect calls
```

The runtime is linked as `core.o` (bit ops, mem*), `softfloat.o`, and either `libcobolc.o` (stand-in libc)
or `wasi.o` (WASI syscalls, under the real libc).

The result is linked with `build/libcobolc.o`.

## 8. Where it breaks (and the plan): see ROADMAP.md (history: HISTORY.md)

The short list: floats
(`FLOAT-LONG` plus bit-casting), `va_arg`, `setjmp/longjmp`, threads and atomics, and inline asm. The last three
are out of scope forever. Probably.

## 9. Performance

*(This section is the phase 1 view; docs/BENCH.md has what was done since: binary slots, then byte moves and the native
forms in §3, which took DOOM in the browser from under one frame a second to twenty.)*

There's no performance to speak of. Each `i32` add is a GMP-backed decimal computation and a modulus. Each `&` is
a loop of up to 32 divisions. Measured: `fib(25)` takes 0.58 s through COBOL vs 0.002 s native (~300×). Optimizing it would be a valid project
(peepholes: skip the wrap when `nsw` guarantees no overflow? use `COMP-5` arithmetic with
`binary-truncate: no`?), but measure first and keep it correct. It is now the plan: ROADMAP milestones 12, 17
and 18. Measured since: one `xor` costs about ten times the rest of a hash loop, so bitwise ops go first.

## 10. Calling COBOL from C, and C from COBOL

A C function cobolc doesn't define becomes `CALL "c_<name>"`, so **any COBOL program whose external name is
`c_<name>` is that C function**. Write it by hand and pass it to `c2cob` after the C file:

```sh
bin/c2cob ledger.c ledger.cob -o ledger      # tests/35_interop.c + .cob is the worked example
```

The COBOL side uses the same ABI as generated code (`COPY "cobolc-abi.cpy"`):

| C | COBOL |
|---|---|
| `long long f(long long a, int b)` | `PROGRAM-ID. F AS "c_f".`, reads `CC-ARG(1)`, `CC-ARG(2)`, sets `CC-RET`, `GOBACK` |
| integers, pointers (≤ 64 bits) | `CC-ARG(i)` / `CC-RET`, `BINARY-DOUBLE SIGNED` (wider: `CC-WARG(i)` / `CC-WRET`) |
| a pointer `p` | a byte offset: the data is `CC-MEM(p + 1:len)`; pun through a `REDEFINES` (little-endian, wasm32 layout) |
| `double` | its IEEE bits, as an integer (do arithmetic through `cobolc_fop`, or don't) |
| call C from COBOL | `MOVE` the args to `CC-ARG(1..n)`, `CALL "c_name"`, read `CC-RET` |
| a C function pointer | an ID number; get one from C (COBOL can't take a C function's address) |

The test does what each language is for. C hands COBOL a ledger, and COBOL compounds the interest in
`PIC S9(13)V99 COMP-3` with `ROUNDED MODE NEAREST-EVEN` (banker's rounding, to the cent, every year: C has no type for
that). COBOL then calls back into a C sort that takes a C comparator, and `DISPLAY`s the report with
`PIC $$$,$$$,$$$,$$9.99-`. The numbers match Python's `decimal` module.

### Legacy programs: real USING parameters (ROADMAP 28)

A COBOL program that was never written for cobolc has a `PROCEDURE DIVISION USING`, and fixed-format source. Link
it as a `.cbl` and write a small adapter, `c_<name>`, that turns C's arguments into COBOL ones (`55_legacy_call.cob`):

```cobol
CALL "LEGACY-PRICE" USING
    BY REFERENCE CC-MEM(CC-ARG(1) + 1:21)    *> a C pointer to a 21-byte record
    BY VALUE     TAX-N                       *> a COMP-5 copy of CC-ARG(3)
    RETURNING    RC-N                        *> the callee's RETURN-CODE
```

A legacy file can carry its own cobc flags on its first line, `      * c2cob-cobc: -fixed -fsign=EBCDIC -fnotrunc`
(`-free` is the default). C then lays out COBOL's data itself, byte for byte:

| COBOL | Bytes (GnuCOBOL default) | With a vendor's settings |
|---|---|---|
| `PIC 9(6)` | `"004217"` | the same |
| `PIC S9(5)`, -12 / +7 | `"0001r"` / `"00007"`: a negative last digit is 0x70 + digit | `-fsign=EBCDIC`: `"0001K"` / `"0000G"` (`{ A-I`, `} J-R`) |
| `PIC S9(7)V99 COMP-3`, 1999.95 | `00 01 99 99 5C`: sign nibble C or D | the same |
| `PIC 99 COMP` | **1 byte** (binary-size 1-2-4-8), big-endian | `-fbinary-size=2-4-8`: 2 bytes |
| `PIC 9(4) COMP`, 5000 * 3 | `13 88`: truncated to the PICTURE's digits, 5000 | `-fnotrunc`: 15000 (`3A 98`) |
| `PIC S9(4) COMP-5` | native: little-endian here | the same |

GnuCOBOL 3.1 warns that BY VALUE parameters are "unfinished", but binary items work. It does not implement
`PROCEDURE DIVISION ... RETURNING`, so a legacy program answers in `RETURN-CODE`, which is what `CALL ... RETURNING`
receives. cobolc's own generated code uses none of these layouts (only `BINARY-*`, `COMP-3` and bytes), so it is the
same under all of these settings (`make test-dialects`).

Rules: a hand-written program must not call `setjmp` or anything that `longjmp`s across it (there is no `LJ-CHECK`
in it), and it shouldn't touch `CC-SP` unless it means to allocate C stack (`SUBTRACT n FROM CC-SP`, and restore it).

