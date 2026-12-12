# COBOLC build. `make test` is the only command that matters.
COBC     ?= cobc
# CC-MEM's size in bytes. The copybook is the ABI, and GnuCOBOL checks that
# EXTERNAL items agree in size at run time, so each size gets its own runtime
# objects in build/rt-<bytes>/. bin/c2cob --mem=64M picks one.
MEM      ?= 4194304
RT       := build/rt-$(MEM)
CFLAGS_C := -free -fstatic-call -frelax-syntax-checks -I $(RT) -I runtime
FILTER   := grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true

all: build/cobolc $(RT)/core.o $(RT)/softfloat.o $(RT)/libcobolc.o $(RT)/wasi.o build/tf.bc

# compiler-rt's binary128 soft-float (long double), as wasm32 bitcode for c2cob
TF_SRC := $(wildcard third_party/compiler-rt-tf/*.c)
build/tf.bc: $(TF_SRC) $(wildcard third_party/compiler-rt-tf/*.h third_party/compiler-rt-tf/*.inc)
	@mkdir -p build/tf
	for f in $(TF_SRC); do clang --target=wasm32 -O1 -fno-vectorize -fno-slp-vectorize -fno-unroll-loops \
	    -w -c -emit-llvm $$f -o build/tf/$$(basename $$f .c).bc || exit 1; done
	llvm-link build/tf/*.bc -o $@

build/cobolc: src/cobolc.cob
	@mkdir -p build
	$(COBC) -x -free -o $@ $< 2>&1 | $(FILTER)
	@test -x $@

$(RT)/cobolc-abi.cpy: runtime/cobolc-abi.cpy
	@mkdir -p $(RT)
	sed 's/PIC X(4194304)/PIC X($(MEM))/' $< > $@
	@grep -q 'PIC X($(MEM))' $@

$(RT)/%.o: runtime/%.cob $(RT)/cobolc-abi.cpy runtime/cobolc-fop.cpy
	$(COBC) -c $(CFLAGS_C) -o $@ $< 2>&1 | $(FILTER)
	@test -f $@

test: all
	@tests/run.sh

# The punchline: show the C that GnuCOBOL generates from our COBOL.
#   make ouroboros T=tests/03_fib.c
ouroboros: all
	@mkdir -p build/ouroboros
	bin/c2cob -k $(T) -o build/ouroboros/$(notdir $(T:.c=))
	cd build/ouroboros && $(COBC) -C -free -fstatic-call -frelax-syntax-checks -I ../../runtime $(notdir $(T:.c=)).cob
	@echo "C in:  $(T) ($$(wc -l < $(T)) lines)"
	@echo "C out: build/ouroboros/$(notdir $(T:.c=)).c ($$(cat build/ouroboros/$(notdir $(T:.c=))*.c* | wc -l) lines)"

clean:
	rm -rf build tests/*.out.actual tests/pending/*.out.actual tests/wasi/*.out.actual

# The real C library (wasi-libc / musl), built as LLVM bitcode. Once.
wasi-libc: build/wasi/libc.bc

build/wasi/libc.bc:
	tools/build-wasi-libc.sh

# Programs that #include <stdio.h> and use the real printf, malloc, qsort...
test-wasi: all build/wasi/libc.bc
	@tests/run.sh tests/wasi

# The generated code under a shop's cobc settings (ROADMAP 28): it must mean the same
# with the display sign, truncation and binary sizes of the audited vendor builds.
DIALECTS = "-fsign=EBCDIC -fnotrunc -fbinary-size=2-4-8" "-fbinary-byteorder=native" "-std=mf" "-std=ibm"
test-dialects: all
	@for d in $(DIALECTS); do echo "== COBOLC_COBFLAGS=$$d"; COBOLC_COBFLAGS="$$d" tests/run.sh || exit 1; done

# Which audited COBOL features cobolc emits (docs/AUDIT.md)
emitted-features: all
	@tools/emitted-features.sh

# Tests for milestones not built yet. Turning these green IS the roadmap.
pending: all
	@tests/run.sh tests/pending



# Wall-clock benchmarks vs native (docs/BENCH.md has the history).
#   make bench           quick set, ~30 s
#   make bench-lua       plus Lua on COBOL: build and run (minutes)
bench: all
	@bench/run.sh

bench-lua: all build/wasi/libc.bc
	@bench/run.sh --lua

# Freedoom (BSD game data) for tests/doom, downloaded and checksummed. Once.
freedoom: build/freedoom/freedoom1.wad

build/freedoom/freedoom1.wad:
	tools/get-freedoom.sh

# SQLite (public domain) for tests/sqlite: the amalgamation, downloaded and checksummed. Once.
sqlite: build/sqlite/sqlite3.c

build/sqlite/sqlite3.c:
	tools/get-sqlite.sh

# SQLite on COBOL: the amalgamation through cobolc (~5 min, 1.4 million lines of
# COBOL, compiled in parts), then a SQL script, byte for byte against native gcc.
test-sqlite: all build/wasi/libc.bc build/sqlite/sqlite3.c
	@tests/run.sh tests/sqlite

# DOOM on COBOL: ~80 s to build, ~25 s to play 60 frames of the demo.
test-doom: all build/wasi/libc.bc build/freedoom/freedoom1.wad
	@tests/run.sh tests/doom


# ROADMAP 23, the ouroboros: libcob and GMP as wasm32 bitcode (from Ubuntu's
# source packages), then COBOL programs run on a libcob compiled to COBOL.
libcob-bc: build/ouro/libcob/common.bc

build/ouro/libcob/common.bc: build/wasi/libc.bc tools/build-libcob-bc.sh tools/ouroboros/shim.c
	tools/build-libcob-bc.sh

test-ouroboros: all build/wasi/libc.bc build/ouro/libcob/common.bc
	@tests/ouroboros/run.sh

# ROADMAP 23: the translator, via cobc's C, via itself. T= picks the tests.
stage2: all build/wasi/libc.bc build/ouro/libcob/common.bc
	@tools/ouroboros/stage2.sh $(or $(T),tests/03_fib.c)
