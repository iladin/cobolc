# compiler-rt soft-float, binary128 only

`long double` on wasm32 is IEEE binary128, and nothing in COBOL does that.
These are the `*tf*` routines of LLVM's compiler-rt builtins, unmodified,
from `llvmorg-18.1.8` (`compiler-rt/lib/builtins/`, Apache-2.0 WITH
LLVM-exception, see `LICENSE.TXT`). They are C written with `__int128`.

Plus `cobolc_fmodl.c`: musl's `fmodl` (MIT), for `frem fp128`, which
compiler-rt has no routine for. And, from the same compiler-rt: complex
multiply and divide (`__mulsc3`, `__divdc3`, `__divtc3`...: C99 Annex G's
recovery of infinities) and float/double to and from `__int128`
(`__fixsfti`, `__floattidf`...), which gcc's torture tests use.

`make` compiles them to wasm32 bitcode (`build/tf.bc`); `bin/c2cob` links
that into any program whose IR mentions `fp128`, and cobolc translates them
to COBOL with the rest. The translator lowers `fadd fp128` to
`CALL "c___addtf3"` and so on (`src/cobolc.cob`, "long double").
So long double arithmetic is compiler-rt, compiled from C to COBOL by a C
compiler written in COBOL, running on cobolc's own 128-bit integers.
