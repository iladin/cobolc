# COBOLC build. `make test` is the only command that matters.
COBC     ?= cobc
CFLAGS_C := -free -fstatic-call -frelax-syntax-checks -I runtime

all: build/cobolc build/libcobolc.o build/softfloat.o build/core.o build/wasi.o

build/cobolc: src/cobolc.cob
	@mkdir -p build
	$(COBC) -x -free -o $@ $< 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true
	@test -x $@

build/core.o: runtime/core.cob runtime/cobolc-abi.cpy runtime/cobolc-fop.cpy
	@mkdir -p build
	$(COBC) -c $(CFLAGS_C) -o $@ $< 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true
	@test -f $@

build/wasi.o: runtime/wasi.cob runtime/cobolc-abi.cpy runtime/cobolc-fop.cpy
	@mkdir -p build
	$(COBC) -c $(CFLAGS_C) -o $@ $< 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true
	@test -f $@

build/softfloat.o: runtime/softfloat.cob runtime/cobolc-fop.cpy
	@mkdir -p build
	$(COBC) -c $(CFLAGS_C) -o $@ $< 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true
	@test -f $@

build/libcobolc.o: runtime/libcobolc.cob runtime/cobolc-abi.cpy runtime/cobolc-fop.cpy
	@mkdir -p build
	$(COBC) -c $(CFLAGS_C) -o $@ $< 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true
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
