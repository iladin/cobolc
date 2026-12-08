*> =================================================================
*> cobolc-abi.cpy -- THE CALLING CONVENTION
*>
*> Every program in a cobolc build (generated functions, the start-up
*> driver, the runtime library) COPYs this book. The EXTERNAL items are
*> shared by name across all programs, so together they form the
*> machine that C thinks it is running on:
*>
*>   CC-MEM   flat, byte-addressable memory. C pointers are offsets
*>            into it (0 = NULL, globals from 1024 up, stack grows
*>            down from the top, malloc bumps up from CC-BRK).
*>   CC-SP    the stack pointer.
*>   CC-BRK   the heap break (next byte malloc will hand out).
*>   CC-RET   the return-value "register".
*>   CC-ARG   the argument "registers". Callee copies them into its
*>            LOCAL-STORAGE on entry, before doing anything else.
*>   CC-FN    the function ID for an indirect call (cobolc_dispatch).
*>   CC-LJ-*  a longjmp in flight: every frame checks CC-LJ-ACTIVE after
*>            each CALL and GOBACKs until the frame CC-LJ-FRAME (which
*>            called setjmp at site CC-LJ-SITE) catches it.
*>   CC-FRAMES  counter handing out frame IDs.
*>
*> We invented registers. In COBOL. On purpose.
*>
*> Change anything here and you must rebuild EVERYTHING: GnuCOBOL
*> checks that EXTERNAL items agree in size at run time.
*> =================================================================
 01 CC-HEAP EXTERNAL.
    05 CC-MEM                PIC X(4194304).
 01 CC-REGS EXTERNAL.
    05 CC-SP                 USAGE BINARY-DOUBLE SIGNED.
    05 CC-BRK                USAGE BINARY-DOUBLE SIGNED.
    05 CC-RET                USAGE BINARY-DOUBLE SIGNED.
    05 CC-FN                 USAGE BINARY-DOUBLE SIGNED.
    05 CC-LJ-ACTIVE          USAGE BINARY-LONG SIGNED.
    05 CC-LJ-FRAME           USAGE BINARY-DOUBLE SIGNED.
    05 CC-LJ-SITE            USAGE BINARY-LONG SIGNED.
    05 CC-LJ-SP              USAGE BINARY-DOUBLE SIGNED.
    05 CC-LJ-VAL             USAGE BINARY-DOUBLE SIGNED.
    05 CC-FRAMES             USAGE BINARY-DOUBLE SIGNED.
    05 CC-ARG                USAGE BINARY-DOUBLE SIGNED OCCURS 32.
 *> integers wider than 64 bits (i65..i120: clang's bitfield containers,
 *> _BitInt) don't fit the BINARY-DOUBLE registers, so they travel here.
 01 CC-WREGS EXTERNAL.
    05 CC-WRET               PIC S9(38) USAGE COMP-3.
    05 CC-WARG               PIC S9(38) USAGE COMP-3 OCCURS 32.
*> --- scratch "registers" for punning bytes <-> integers ---------
 01 T8                       USAGE BINARY-CHAR SIGNED.
 01 T8B  REDEFINES T8        PIC X(1).
 01 T16                      USAGE BINARY-SHORT SIGNED.
 01 T16B REDEFINES T16       PIC X(2).
 01 T32                      USAGE BINARY-LONG SIGNED.
 01 T32B REDEFINES T32       PIC X(4).
 01 T64                      USAGE BINARY-DOUBLE SIGNED.
 01 T64B REDEFINES T64       PIC X(8).
*> 38 decimal digits: wide enough for an i64 * i64 before wrapping.
 01 TBIG                     PIC S9(38) USAGE COMP-3.
*> --- operands for cobolc_bitop (AND/OR/XOR, done with arithmetic) -
 01 BOP-OP                   PIC X.
 01 BOP-A                    USAGE BINARY-DOUBLE SIGNED.
 01 BOP-B                    USAGE BINARY-DOUBLE SIGNED.
 01 BOP-W                    USAGE BINARY-LONG SIGNED.
 01 BOP-R                    USAGE BINARY-DOUBLE SIGNED.
*> --- byte-level shifts, zext and trunc (MOVEs compile to memcpy; any
*>     COMPUTE goes through GMP decimals), and 2^0..2^31 for variable
*>     shifts, which would otherwise be "2 ** n", a GMP power each time
 01 T64X                     USAGE BINARY-DOUBLE SIGNED.
 01 T64XB REDEFINES T64X     PIC X(8).
 01 CC-P2-TABLE.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 1.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 2.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 4.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 8.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 16.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 32.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 64.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 128.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 256.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 512.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 1024.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 2048.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 4096.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 8192.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 16384.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 32768.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 65536.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 131072.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 262144.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 524288.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 1048576.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 2097152.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 4194304.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 8388608.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 16777216.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 33554432.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 67108864.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 134217728.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 268435456.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 536870912.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 1073741824.
    05 FILLER USAGE BINARY-DOUBLE SIGNED VALUE 2147483648.
 01 CC-P2-R REDEFINES CC-P2-TABLE.
    05 CC-P2 USAGE BINARY-DOUBLE SIGNED OCCURS 32.
*> --- parameter block for cobolc_fop (IEEE softfloat, softfloat.cob) --
 01 FOP-BLOCK.
    COPY "cobolc-fop.cpy".
