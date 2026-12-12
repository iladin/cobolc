# What cobolc emits: answers to the 2026-12-11 COBOL feature audit

Issue #1 lists actions from a COBOL feature audit of three corpora of stored compiler inputs. The audit's feature IDs
(D10, M17, ...) are used here as they are there. This file answers the parts addressed to cobolc. It uses only the
issue's aggregates, and no corpus text.

"Emitted" means the construct appears in COBOL that cobolc ships: the code the translator writes (every test in
`tests/`, translated with `c2cob -S`) or the runtime linked into every program (`runtime/*.cob`). `make
emitted-features` (`tools/emitted-features.sh`) recounts it. The check is lexical, like the audit's, so every `-`
below was also checked by reading the emitters in `src/cobolc.cob`.

## The `?` entries of R1, resolved

| ID | Feature | cobolc | Where |
|---|---|---|---|
| D10 | OCCURS on a group | **E** | every frame: `05 V-E OCCURS n` holds `10 V`; runtime `CC-ARG-E`, `WF`, `BN-ROW` |
| D11 | Multi-dimensional tables | **E** | `VH-E OCCURS n` / `VHN ... OCCURS 32` (wide values, subscripted `VHN(i, j)`); runtime `BN-L(x, i)` |
| D19 | VALUE on groups, VALUE ALL, VALUE figurative | – | values start in `INIT-GLOBAL`'s byte moves; the runtime's VALUEs are literals on elementary items |
| M02 | MOVE crossing numeric and alphanumeric | **E** (runtime) | softfloat's `%f` digits: `MOVE BN-NINE TO FM-DS(...)` |
| M03 | Group at either end of a MOVE | **E** (runtime) | softfloat's bignum: `MOVE BN-ROW(1) TO BN-ROW(2)`; generated code moves elementary items only |
| M17 | Figurative constants | **E** | `LOW-VALUES` and `ZERO` throughout generated code; `SPACES` in the runtime. No `HIGH-VALUE`, `QUOTE` or `NULL` |
| K08 | Comparison with a figurative constant | **E** (runtime) | `= LOW-VALUE` (C strings' NUL), `= SPACES` |
| R02 | LENGTH OF | – | sizes are known at translation time and emitted as literals |
| T08 | INSPECT REPLACING | – | |
| T09 | INSPECT CONVERTING | **E** (runtime) | softfloat upper-cases `%E`/`%G` output |
| T10 | INSPECT BEFORE/AFTER INITIAL | – | |
| A02 | ADD/SUBTRACT/MULTIPLY ... GIVING | – | arithmetic is `ADD ... TO`, `COMPUTE`, or reference-modification arithmetic (DESIGN.md §3) |
| A03 | MULTIPLY ... BY in place | – | |
| A04 | DIVIDE in place | – | only `DIVIDE ... GIVING ... REMAINDER` (A05, A06) |
| F11 | OPEN I-O / EXTEND | – | files are libcob's `CBL_*_FILE` routines (F26); stdin is `OPEN INPUT` |
| F15 | WRITE | – | output is `DISPLAY` and `CBL_WRITE_FILE` |
| N08 | USAGE COMP / BINARY / COMP-4 | – | binaries are `BINARY-CHAR`...`BINARY-DOUBLE` (N09) and `COMP-X` (N14), never truncated to a PICTURE |
| O06 | Plain ACCEPT | – | stdin is a 1-byte-record file (CLAUDE.md: byte-exact input) |
| O07 | Environment, arguments | **E** (runtime) | `--wasi`: `ACCEPT ... FROM ARGUMENT-VALUE`, `FROM ENVIRONMENT` (`W-ARGV`) |
| P-NEW-1 | THREAD-LOCAL-STORAGE | – | decision below |

Two `–` entries in R1 should be **E** (runtime): M05, numeric to numeric-edited (`MOVE ... TO BN-TOP`, `PIC Z(8)9`),
and N06, unsigned DISPLAY numerics (`PIC 9(9)`, `PIC 9(5)`). The generated code has neither.

## C and COBOL across the boundary (R4)

The measured call surface is a CALL with 4 to 7 arguments, often 8 or more. Most parameters are groups, many with
OCCURS. A large share are passed BY VALUE, and the linkage storage is mostly DISPLAY or native binary. Two tests now
check that C can call COBOL written that way. Each has a C program, a free-format adapter (`.cob`) and a fixed-format
legacy program (`.cbl`) that knows nothing about cobolc:

- `55_legacy_call` makes ten USING parameters: a group record, a table of records (`OCCURS 4` on a group), a
  `COMP-5` BY VALUE, and outputs in zoned decimal, packed decimal, `COMP` (big-endian) and `COMP-5` (native). The
  answer comes back in RETURN-CODE through the caller's `CALL ... RETURNING`. C lays out every field byte by byte.
  The totals are checked against Python's `decimal` with ROUND_HALF_UP.
- `56_vendor_layout` builds the legacy program with a vendor's settings (`-fsign=EBCDIC -fnotrunc
  -fbinary-size=2-4-8`, named on its first line), and C reads and writes that layout: `{ A-I` / `} J-R` overpunched
  signs, 2-byte `PIC 99 COMP`, and binary values past their PICTURE.

DESIGN.md §10 has the layout table. Not covered: BY CONTENT (almost absent in the corpora; to a callee it is BY
REFERENCE to a copy) and `PROCEDURE DIVISION ... RETURNING` (GnuCOBOL 3.1 does not implement it).

## Decisions

- **ADDRESS OF (R03) and POINTER (N12): out of scope for emitted code.** A C pointer in cobolc is an offset into
  `CC-MEM` (DESIGN.md §2), and a COBOL POINTER is a machine address. Generated code never needs the second.
  Legacy code can still use them *inside* itself on the BY REFERENCE slices an adapter passes, because those are
  ordinary data. What is not supported is passing a COBOL POINTER to C as a C pointer. That would need an address to
  offset conversion against `ADDRESS OF CC-MEM`, and nothing asks for it yet.
- **THREAD-LOCAL-STORAGE (P-NEW-1): `–`.** cobolc is one run unit and one thread (ROADMAP: out of scope). GnuCOBOL
  3.1 rejects the section ("reserved word, but isn't supported" under `-std=mf`), so a program that has one must have
  it renamed WORKING-STORAGE before cobc sees it. In a single thread, the two mean the same thing.

## Vendor settings and the machine-COBOL overlap (R4 item 4)

R4 pairs cobolc's E entries with measured predicates. The question is whether cobolc's emitted layout differs from
a vendor build under the recipes' settings (SIGN=EBCDIC, NOTRUNC, binary sizes, dialect). It does not.
`make test-dialects` rebuilds the generated code of every test with `-fsign=EBCDIC -fnotrunc -fbinary-size=2-4-8`, with
`-fbinary-byteorder=native`, with `-std=mf` and with `-std=ibm`, and all tests pass under each. The reason is that cobolc
emits no signed DISPLAY numerics and no `COMP`/`BINARY` items. Its binaries are fixed-size `BINARY-*`, and its decimals
are `COMP-3`, whose sign nibbles these settings don't change. So no pending test was needed. Where layouts do differ is
at the boundary, in the legacy program's own data, and `56_vendor_layout` covers that. Micro Focus `COMP-5=1` and
`IBMCOMP` have no single cobc flag. `-fbinary-size=2-4-8` is IBMCOMP's size rule without its alignment, and neither
is claimed here.

## Shared regression targets (R5)

C01, D01, D03, D07, D09, K01, N01, N07 and T01 are E in both crustsmith and cobolc, so crustsmith's generated COBOL
can exercise the same paths cobolc emits. C20 (GOBACK), D08 (overlays: `REDEFINES` of groups and tables, e.g.
`VHN REDEFINES VH`), I01 and I03 (CALL literal, BY REFERENCE) are E in cobolc only, and every cobolc test exercises
them. crustsmith's issue #1 tracks the other side.
