# COBOLC build. `make test` is the only command that matters.
COBC     ?= cobc
CFLAGS_C := -free -fstatic-call -I runtime

all: build/cobolc build/libcobolc.o build/softfloat.o

build/cobolc: src/cobolc.cob
	@mkdir -p build
	$(COBC) -x -free -o $@ $< 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' || true
	@test -x $@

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
	cd build/ouroboros && $(COBC) -C -free -fstatic-call -I ../../runtime $(notdir $(T:.c=)).cob
	@echo "C in:  $(T) ($$(wc -l < $(T)) lines)"
	@echo "C out: build/ouroboros/$(notdir $(T:.c=)).c ($$(cat build/ouroboros/$(notdir $(T:.c=))*.c* | wc -l) lines)"

clean:
	rm -rf build tests/*.out.actual tests/pending/*.out.actual

# Tests for milestones not built yet. Turning these green IS the roadmap.
pending: all
	@tests/run.sh tests/pending

.PHONY: all test clean ouroboros pending
