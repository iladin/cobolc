# LLVM IR primer (for people who know Java and COBOL, not the C toolchain)

## The pipeline you're hijacking

`clang foo.c` normally does this:

1. **Front end (clang):** preprocess (`#include`, macros), parse, type-check, then emit **LLVM IR**.
2. **Middle end (opt):** optimization passes, IR → IR.
3. **Back end (llc):** IR → assembly for x86, ARM, wasm and so on.
4. **Link (ld):** object files plus libraries → executable.

COBOLC replaces steps 3 and 4. We take IR after step 2 and print COBOL. Analogy: IR is to C roughly
what JVM bytecode is to Java. It's typed, low-level and portable, except it's SSA-form text you can read.

See it for yourself:

```sh
clang --target=wasm32 -O1 -S -emit-llvm foo.c -o foo.ll   # C -> IR text
opt -passes=reg2mem -S foo.ll -o foo2.ll                  # phis to memory (cobolc used to need this)
bin/c2cob -k foo.c -o foo                                 # whole pipeline, keeps .ll and .cob
```

## Reading IR

```llvm
define hidden i32 @fib(i32 noundef %0) {     ; function: returns i32, one param named %0
  %3 = icmp slt i32 %0, 2                    ; %3 = (%0 < 2) signed, an i1 (boolean)
  br i1 %3, label %9, label %4               ; if %3 goto block 9 else block 4

4:                                           ; a basic block, named "4"
  %5 = add nsw i32 %0, -1                    ; nsw = "no signed wrap" promise (we ignore it, safely)
  %6 = tail call i32 @fib(i32 noundef %5)    ; recursive call
  ...
  ret i32 %10
}
```

- **`%name`** is a local SSA value, assigned exactly once. **`@name`** is a global (function or variable).
- **SSA** (static single assignment): every value is written once. A C variable modified in a loop becomes
  several values merged by **phi** nodes (`%x = phi i32 [0, %entry], [%y, %loop]`). cobolc turns each
  phi into moves on the edges into its block (DESIGN.md §6j).
- **Types:** `i1` (bool), `i8` (char), `i16`, `i32` (int), `i64` (long long), `ptr` (any pointer,
  32-bit on wasm32), `float`, `double`, `[N x T]` arrays, `%struct.X` / `{ T, T }` structs.
- **Integers have no sign.** `i32 -1` and `i32 4294967295` are the same bits. The *instruction* picks the
  interpretation: `sdiv` vs `udiv`, `icmp slt` vs `icmp ult`, `ashr` vs `lshr`, `sext` vs `zext`.
- **Basic blocks** are straight-line code ending in exactly one terminator (`br`, `switch`, `ret`,
  `unreachable`). They map one-to-one onto COBOL paragraphs and `GO TO`.

## The instruction set cobolc cares about

| Instruction | Meaning |
|---|---|
| `alloca T` | Reserve stack space for a T and return its address (C local whose address matters). |
| `load T, ptr p` / `store T v, ptr p` | Read/write memory. |
| `getelementptr T, ptr p, idx...` | Address arithmetic only, with no memory access: `&p[i].field[j]`. |
| `add sub mul sdiv udiv srem urem` | Integer arithmetic. |
| `and or xor shl lshr ashr` | Bitwise ops and shifts. |
| `icmp <pred>` | Compare → i1. Predicates: `eq ne slt sle sgt sge ult ule ugt uge`. |
| `zext sext trunc` | Widen with zero, widen with sign, narrow. |
| `select i1 c, T a, T b` | `c ? a : b` without a branch. |
| `call` | Call a function. `@llvm.*` are **intrinsics**, built-ins such as `llvm.memcpy`. |
| `br`, `switch`, `ret`, `unreachable` | Terminators. |
| `phi` | SSA merge: a slot, written by moves on each incoming edge (DESIGN.md §6j). |

Noise you can ignore: `noundef`, `nonnull`, `dereferenceable(N)`, `align N`, `!tbaa !7` (metadata),
`#0` (attribute groups), `local_unnamed_addr`, `dso_local`, `hidden`, `tail`.

## Why `--target=wasm32`

The target decides pointer size, endianness, struct layout and calling conventions *inside the IR*.
x86-64 IR is full of ABI detail (64-bit pointers, structs split into registers, `byval`). wasm32 is
the simplest real target: 32-bit pointers, little-endian, structs passed by pointer. It also has
**wasi-libc**, a complete libc that bottoms out in about 10 "syscalls" (WASI imports) we can write in COBOL.

## libc in one paragraph

`printf`, `malloc` and `strlen` aren't part of C the language. They're a library (libc) linked in at step 4.
Headers (`stdio.h`) just declare them. On wasm32 there's no libc unless you bring one (wasi-libc), so
for now tests declare prototypes by hand, and `libcobolc.cob` provides COBOL implementations
named `c_printf` and so on. Milestone 6 swaps that for the real thing.

## Debugging tips

- `bin/c2cob -k` keeps the `.ll` and `.cob`. Read them side by side. COBOLC's FATAL messages print
  the IR line number and text.
- `-O0` IR is huge and naive, and `-O1` is what we use. At `-O2`, the vectorizer emits `<4 x i32>` vector types
  that we don't support, which is why `c2cob` passes `-fno-vectorize -fno-slp-vectorize`.
- If clang folds your whole test to `ret i32 42`, it isn't testing anything. Use `noinline` and inputs
  the compiler can't see through.
