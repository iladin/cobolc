>>SOURCE FORMAT IS FREE
*> =====================================================================
*> COBOLC -- a C compiler whose back end emits COBOL, written in COBOL.
*>
*>   C --clang--> LLVM IR --COBOLC--> COBOL
*>     --cobc--> C --gcc--> machine code
*>
*> Yes, the C comes back. That is the joke. It is also the build.
*>
*> Input : a textual .ll file (clang --target=wasm32 -O1). Phis become
*>         moves on the edges into their block (EXPAND-PHIS).
*> Output: one free-format COBOL source file containing
*>           COBOLC-START   the entry point (sets up memory, calls main)
*>           CFN-nnnn       one RECURSIVE program per C function
*>           COBOLC-INIT    writes global initializers into CC-MEM
*>         Link it with runtime/libcobolc.cob (see Makefile, bin/c2cob).
*>
*> Value model: every SSA value lives in V(n), a BINARY-DOUBLE in the
*> function's LOCAL-STORAGE, held in CANONICAL SIGNED form for its LLVM
*> type (i32 -1 is -1, never 4294967295). i1 is 0/1. The general form of
*> an operation computes exactly and wraps back into range with FUNCTION
*> MOD; the narrow forms (EMIT-NATIVE-ARITH) move bytes and smuggle C
*> arithmetic through SET, ADD and reference modification instead,
*> because GnuCOBOL sends every COMPUTE through GMP.
*>
*> See docs/DESIGN.md for the full story and docs/ROADMAP.md for the
*> list of things that make this program say FATAL.
*> =====================================================================
IDENTIFICATION DIVISION.
PROGRAM-ID. COBOLC.
AUTHOR. A COMMITTEE OF ONE.
ENVIRONMENT DIVISION.
INPUT-OUTPUT SECTION.
FILE-CONTROL.
    SELECT IR-FILE ASSIGN TO WS-IN-NAME
        ORGANIZATION IS LINE SEQUENTIAL
        FILE STATUS IS WS-IN-STAT.
    SELECT COB-FILE ASSIGN TO WS-OUT-NAME
        ORGANIZATION IS LINE SEQUENTIAL
        FILE STATUS IS WS-OUT-STAT.
DATA DIVISION.
FILE SECTION.
FD IR-FILE
    RECORD VARYING IN SIZE FROM 0 TO 1048576 CHARACTERS DEPENDING ON IR-LEN.
01 IR-REC                PIC X(1048576).
FD COB-FILE.
01 COB-REC               PIC X(256).

WORKING-STORAGE SECTION.
*> ---------------------------------------------------------------- I/O
01 WS-IN-NAME            PIC X(512).
01 WS-OUT-NAME           PIC X(512).
01 WS-IN-STAT            PIC XX.
01 WS-OUT-STAT           PIC XX.
01 WS-EOF                PIC X VALUE "N".
01 LN                    PIC X(1048576).
01 LN-HIGH               BINARY-LONG VALUE 1048576.
01 IR-LEN                BINARY-LONG.
01 LN-LEN                BINARY-LONG.
01 LINE-NO               BINARY-LONG VALUE 0.
01 LINE-NO-ED            PIC Z(8)9.
01 FATAL-MSG             PIC X(200).

*> ---------------------------------------------------------- tokenizer
01 TOK-TABLE.
   05 TOK                PIC X(8192) OCCURS 64.
01 TOK-N                 BINARY-LONG.
01 TOK-OVER              PIC X.
*> where each token sits in LN, at full length (TOK() truncates at 8 KB)
01 TOK-POS-TABLE.
   05 TOK-POS            BINARY-LONG OCCURS 64.
   05 TOK-LEN            BINARY-LONG OCCURS 64.
01 TB-START              BINARY-LONG.
01 TB                    PIC X(1048576).
01 TB-LEN                BINARY-LONG.
01 CI                    BINARY-LONG.
01 DEPTH                 BINARY-LONG.
01 IN-Q                  PIC X.
01 CHR                    PIC X.

*> ------------------------------------------------------- symbol table
*> Entries 1..SYM-GN are globals (kind G, value = address).
*> Entries SYM-GN+1..SYM-N are the current function's SSA values
*> (kind V, value = index into V).
01 SYM-TABLE.
   05 SYM-ENTRY OCCURS 131072.
      10 SYM-NAME        PIC X(128).
      10 SYM-KIND        PIC X.
      10 SYM-VAL         BINARY-DOUBLE SIGNED.
      10 SYM-NEXT        BINARY-LONG.
*> hash chains: locals (stamped with the function number, so "clearing"
*> them per function is free) and globals (indexed lazily, append-only)
01 LH-TABLE.
   05 LH-ENTRY OCCURS 65536.
      10 LH-HEAD         BINARY-LONG.
      10 LH-GEN          BINARY-LONG.
01 GH-TABLE.
   05 GH-HEAD            BINARY-LONG OCCURS 65536.
01 GH-BUILT-N            BINARY-LONG VALUE 0.
01 HN-H                  BINARY-LONG.
01 HN-ACC                BINARY-DOUBLE SIGNED.
01 HN-I                  BINARY-LONG.
01 HN-L                  BINARY-LONG.
01 HN-SAVE               PIC X(256).
01 SYM-N                 BINARY-LONG VALUE 0.
01 SYM-GN                BINARY-LONG VALUE 0.
01 LK-NAME               PIC X(256).
01 LK-FOUND              PIC X.
01 LK-VAL                BINARY-DOUBLE SIGNED.

*> -------------------------------------------------------- output bufs
*> A function's body is buffered because its LOCAL-STORAGE (which must
*> come first in COBOL) depends on how many SSA values it turned out
*> to have. COBOL: declare everything up front, or else.
01 BODY-BUF.
   05 BODY-LINE          PIC X(256) OCCURS 400000.
01 BODY-N                BINARY-LONG VALUE 0.
01 INIT-BUF.
   05 INIT-LINE          PIC X(256) OCCURS 200000.
01 INIT-N                BINARY-LONG VALUE 0.

*> ------------------------------------------------ phis (ROADMAP 26)
*> A phi is a slot like any value. Each edge into its block moves the
*> incoming values there, but the branch is often translated before the
*> block whose phis it feeds, so phis are recorded as they come (PHI-*,
*> PE-*: one per incoming entry, its text in PH-AR), every branch target
*> is recorded with the body line that names it (ED-*), and END-FUNCTION
*> fills in the moves (EXPAND-PHIS). Blocks are numbered by paragraph
*> name (BK-*, hashed like locals).
01 PH-TABLES.
   05 PHI-N              BINARY-LONG VALUE 0.
   05 PHI-E OCCURS 32768.
      10 PHI-DST         PIC X(128).
      10 PHI-TPOS        BINARY-LONG.
      10 PHI-TLEN        BINARY-LONG.
      10 PHI-E1          BINARY-LONG.
      10 PHI-EN          BINARY-LONG.
   05 PE-N               BINARY-LONG VALUE 0.
   05 PE-E OCCURS 262144.
      10 PE-PRED         BINARY-LONG.
      10 PE-VPOS         BINARY-LONG.
      10 PE-VLEN         BINARY-LONG.
   05 PH-AR-N            BINARY-LONG VALUE 0.
   05 PH-AR              PIC X(4194304).
01 BK-TABLES.
   05 BK-N               BINARY-LONG VALUE 0.
   05 BK-E OCCURS 65536.
      10 BK-NAME         PIC X(80).
      10 BK-NEXT         BINARY-LONG.
      10 BK-PHI1         BINARY-LONG.
      10 BK-PHIN         BINARY-LONG.
   05 BKH-E OCCURS 65536.
      10 BKH-HEAD        BINARY-LONG.
      10 BKH-GEN         BINARY-LONG.
01 ED-TABLES.
   05 ED-N               BINARY-LONG VALUE 0.
   05 ED-E OCCURS 262144.
      10 ED-FROM         BINARY-LONG.
      10 ED-TO           BINARY-LONG.
      10 ED-LINE         BINARY-LONG.
      10 ED-KIND         PIC X.
      10 ED-STUB         BINARY-LONG.
      10 ED-XS           BINARY-LONG.
      10 ED-XE           BINARY-LONG.
   05 PS-N               BINARY-LONG VALUE 0.
   05 PS-E OCCURS 65536.
      10 PS-S            BINARY-LONG.
      10 PS-END          BINARY-LONG.
*> one block's phis, for the edge being expanded: entry, source name
01 PX-GROUP.
   05 PX-G OCCURS 8192.
      10 PX-ENT          BINARY-LONG.
      10 PX-SN           PIC X(128).
      10 PX-T            PIC X.
01 CUR-BLK               BINARY-LONG VALUE 0.
01 BK-I                  BINARY-LONG.
01 BK-PARA               PIC X(80).
01 RE-PARA               PIC X(80).
01 RE-KIND               PIC X.
01 PX-ORIG               BINARY-LONG.
01 PX-E                  BINARY-LONG.
01 PX-F                  BINARY-LONG.
01 PX-X                  BINARY-LONG.
01 PX-P                  BINARY-LONG.
01 PX-S                  BINARY-LONG.
01 PX-I                  BINARY-LONG.
01 PX-J                  BINARY-LONG.
01 PX-K                  BINARY-LONG.
01 PX-N                  BINARY-LONG.
01 PX-HI                 BINARY-LONG.
01 PX-CONFLICT           PIC X.
01 PX-PASS               BINARY-LONG.
01 PX-LINE               PIC X(256).
01 PX-NEW                PIC X(80).
01 PX-OL                 BINARY-LONG.
01 PX-NL                 BINARY-LONG.
01 PX-O                  BINARY-LONG.
01 RP-K                  BINARY-LONG.
01 PC-TY                 PIC X(8192).
01 PC-SRC                PIC X(8192).
01 PC-DST                PIC X(256).
01 RP-I                  BINARY-LONG.
01 RP-J                  BINARY-LONG.
01 RP-D                  BINARY-LONG.
01 RP-START              BINARY-LONG.
01 RP-VS                 BINARY-LONG.
01 RP-COMMA              BINARY-LONG.
01 RP-L                  BINARY-LONG.
01 RP-CH                 PIC X.
01 RP-INQ                PIC X.
01 WB-K                  BINARY-LONG.
01 UC-A                  PIC X(120).
01 UC-B                  PIC X(120).
01 BS-K                  BINARY-LONG.
01 BS-KB                 BINARY-LONG.
01 BS-NB                 BINARY-LONG.
01 BS-LEN                BINARY-LONG.
01 BS-LEN-TXT            PIC X(4).
01 LOWB-W                BINARY-LONG.
01 AP-ACTIVE             PIC X VALUE "N".
01 AP-OFF                BINARY-DOUBLE VALUE 0.
01 AP-NEW                BINARY-DOUBLE VALUE 0.
01 INIT-PARTS            BINARY-LONG VALUE 0.
01 INIT-CHUNK            BINARY-LONG VALUE 0.
01 E-LINE                PIC X(256).
01 EMIT-TO               PIC X VALUE "B".
*> narrow/wide variants (EMIT, END-FUNCTION): " " both, "N" or "W" one
01 EMIT-TAG              PIC X VALUE SPACE.
01 EM-SAVE               PIC X(256).
*> byte-level code (NARROW-*, LIT-HEX, EMIT-SIGN-FILL)
01 NV-ON                 PIC X VALUE "N".
01 NV-WANT               PIC X VALUE "N".
01 NV-DEPTH              BINARY-LONG VALUE 0.
01 VXD                   PIC X(64).
01 VXS                   PIC X(64).
01 SF-VX                 PIC X(64).
01 SF-NB                 BINARY-LONG.
01 SF-TXT                PIC X(4).
01 SF-REST-TXT           PIC X(4).
01 LH-SRC                PIC X(64).
01 LH-NB                 BINARY-LONG.
01 LH-TXT                PIC X(24).
01 LH-V                  PIC S9(20) COMP-3.
01 LH-Q                  PIC S9(20) COMP-3.
01 LH-R                  BINARY-LONG.
01 LH-H                  BINARY-LONG.
01 LH-L                  BINARY-LONG.
01 LH-I                  BINARY-LONG.
01 LH-P                  BINARY-LONG.
01 HEXD                  PIC X(16) VALUE "0123456789ABCDEF".
01 MS-SRC                PIC X(64).
01 MS-DST                PIC X(64).
01 MS-TXT                PIC X(160).
01 MS-LIT                PIC X.
01 MS-NARROW             PIC X VALUE "N".
01 SEL-COND              PIC X(240).
*> native arithmetic (NATIVE-PLAN, EMIT-NATIVE-ARITH, EMIT-MUL-CONST)
01 NA-A                  PIC X(64).
01 NA-B                  PIC X(64).
01 NA-T                  PIC X(64).
01 NA-ALIT               PIC X.
01 NA-BLIT               PIC X.
01 NA-KIND               PIC X(8).
01 NA-C                  BINARY-DOUBLE SIGNED.
01 NA-K                  BINARY-LONG.
01 NA-NB                 BINARY-LONG.
01 FS-K                  BINARY-LONG.
01 BM-SRC                PIC X(64).
01 BM-HEX                PIC X(16).
01 BM-I                  BINARY-LONG.
01 BM-J                  BINARY-LONG.
01 MC-X                  PIC X(64).
01 MC-ACC                PIC X(64).
01 MC-C                  BINARY-DOUBLE SIGNED.
01 MC-Q                  BINARY-DOUBLE SIGNED.
01 MC-Q2                 BINARY-DOUBLE SIGNED.
01 MC-BITS.
   05 MC-BIT             BINARY-LONG OCCURS 64.
01 MC-NBITS              BINARY-LONG.
01 MC-I                  BINARY-LONG.
01 SR-E                  BINARY-LONG.
01 SR-J                  BINARY-LONG.
01 SR-D1                 PIC X(48).
01 SR-D2                 PIC X(48).
01 SR-EXPR               PIC X(160).
01 GN-OK                 PIC X.
01 GN-BASE               PIC X(64).
01 GN-K                  BINARY-DOUBLE SIGNED.
01 GN-N                  BINARY-LONG.
01 GN-TERMS.
   05 GN-TERM OCCURS 16.
      10 GN-IDX          PIC X(64).
      10 GN-SZ           BINARY-DOUBLE SIGNED.
01 GN-I                  BINARY-LONG.
01 ZX-SRC                PIC X(64).
01 ZX-NB                 BINARY-LONG.
01 ZX-DST                PIC X(8).
01 CB-Q                  PIC X(200).
01 CB-NB                 BINARY-LONG.
01 CB-DST                PIC X(64).
01 CB-J                  BINARY-LONG.
01 CB-OFF                BINARY-LONG VALUE 0.
01 CB-E                  BINARY-LONG.
01 CB-D1                 PIC X(40).
01 CB-D2                 PIC X(40).
01 NA-CHK                PIC X(240).
01 NA-SEQ-TXT            PIC X(12).
01 NA-X1                 PIC X(64).
01 NA-X2                 PIC X(64).

*> ----------------------------------------------------- function state
01 IN-FUNC               PIC X VALUE "N".
*> milestone 18: SSA slots are BINARY-DOUBLE (native int64: no packed
*> decimal, no GMP) unless the function touches an integer wider than 64
*> bits, which needs the 38-digit COMP-3 slots. Set by TYPE-WIDTH and
*> SIZE-ALIGN; the slot declaration is written after the body.
01 FN-WIDE               PIC X VALUE "N".
01 INS-NSW               PIC X VALUE "N".
01 IN-SWITCH             PIC X VALUE "N".
01 SW-DEFAULT            PIC X(80).
01 FN-COUNT              BINARY-LONG VALUE 0.
01 FN-COUNT-ED           PIC 9(4).
01 FN-NAME               PIC X(128).
01 FN-SIG                PIC X(8192).
01 V-COUNT               BINARY-LONG VALUE 0.
01 GLOBAL-BRK            BINARY-DOUBLE SIGNED VALUE 1024.

*> ---------------------------------------------------- function table
*> Filled by a first pass over the whole file (globals can point at
*> functions defined later). A function pointer is FN-ID-BASE + index:
*> 0x70000000, above the largest CC-MEM GnuCOBOL allows (256 MB), so it
*> never equals a data address. (Label addresses live at 0x7F000000.)
01 FN-TABLE.
   05 FN-ENTRY OCCURS 4096.
      10 FN-T-NAME       PIC X(128).
      10 FN-T-TAKEN      PIC X.
      10 FN-T-DEF        PIC X.
      10 FN-T-ALIAS      BINARY-LONG.
01 FN-T-N                BINARY-LONG VALUE 0.
*> attribute groups that say norecurse ("attributes #N = { ... }", pass 1)
01 AT-TABLE.
   05 AT-NOREC           PIC X OCCURS 8192 VALUE "N".
01 AT-N                  BINARY-LONG.
01 AT-CNT                BINARY-LONG.
01 FN-NOREC              PIC X VALUE "N".
*> integers wider than 120 bits (HUGE-*): 32-byte slots VH(n)
01 FN-HUGE               PIC X VALUE "N".
01 HG-DONE               PIC X.
01 HG-TY                 PIC X(64).
01 HG-W                  BINARY-LONG.
01 HG-W2                 BINARY-LONG.
01 HG-NB                 BINARY-LONG.
01 HG-MB                 BINARY-LONG.
01 HG-Q                  BINARY-LONG.
01 HG-R                  BINARY-LONG.
01 HG-I                  BINARY-LONG.
01 HG-J                  BINARY-LONG.
01 HG-K                  BINARY-LONG.
01 HG-S                  PIC X(16).
01 HG-D                  PIC X(16).
01 HG-VS                 PIC X(24).
01 HG-VD                 PIC X(24).
01 HG-A                  PIC X(128).
01 HG-B                  PIC X(128).
01 HG-LREG               PIC X(8) VALUE "CC-H1".
01 HG-OPC                PIC X.
01 HG-OPS                PIC X(4).
01 HG-NBT                PIC 999.
01 TF-NAME               PIC X(16).
01 TF-ARGS               BINARY-LONG.
01 TF-W                  BINARY-LONG.
01 TF-COND               PIC X(16).
01 TF-COND2              PIC X(16).
01 HG-T1                 PIC X(16).
01 HG-T2                 PIC X(16).
01 HG-T3                 PIC X(16).
01 HG-EXPR               PIC X(200).
01 HL-SRC                PIC X(128).
01 HL-HEX                PIC X(64).
01 HL-NEG                PIC X.
01 HL-LEN                BINARY-LONG.
01 HL-I                  BINARY-LONG.
01 HL-B                  BINARY-LONG.
01 HL-REM                BINARY-LONG.
01 HL-CUR                BINARY-LONG.
01 HL-CARRY              BINARY-LONG.
01 HL-DIGS.
   05 HL-DIG             BINARY-LONG OCCURS 128.
01 HL-BYTES.
   05 HL-BYTE            BINARY-LONG OCCURS 32.
01 FN-T-IDX              BINARY-LONG.
01 FF-I                  BINARY-LONG.
01 FN-ID-BASE            BINARY-DOUBLE SIGNED VALUE 1879048192.
*> ------------------------------------------------------- memory map
*> CC-MEM's size comes from $COBOLC_MEM (bin/c2cob --mem). The stack is
*> the top MEM-STACK bytes; the heap is everything between the globals
*> and the stack.
01 MEM-SIZE              BINARY-DOUBLE SIGNED VALUE 4194304.
01 MEM-STACK             BINARY-DOUBLE SIGNED VALUE 1048576.
01 MEM-HEAP-END          BINARY-DOUBLE SIGNED.
01 MEM-ENV               PIC X(32).
01 INDIRECT              PIC X.
01 CALLEE-VAR            PIC X(128).
*> varargs: for variadic functions defined in this module the caller
*> packs the extra arguments into a stack buffer (wasm32 layout: natural
*> alignment) and passes its address as a hidden last argument.
01 VA-MODE               PIC X.
*> setjmp/longjmp: SJ-MODULE if anything calls setjmp. Each setjmp call
*> site gets a resume paragraph SJ-RESUME-k and a slot for its result.
01 SJ-MODULE             PIC X VALUE "N".
01 SJ-N                  BINARY-LONG.
01 SJ-I                  BINARY-LONG.
01 SJ-TABLE.
   05 SJ-DEST            PIC X(64) OCCURS 256.
01 VA-NFIX               BINARY-LONG.
01 VA-FIRST              BINARY-LONG.
01 VA-DOTS               BINARY-LONG.
01 VA-OFF                BINARY-DOUBLE SIGNED.
01 VA-TOTAL              BINARY-DOUBLE SIGNED.
01 VA-SIZE               BINARY-DOUBLE SIGNED.
01 VA-STEP               BINARY-DOUBLE SIGNED.
*> empty inline asm (DO-EMPTY-ASM)
01 AS-OK                 PIC X.
01 AS-P                  BINARY-LONG.
01 AS-Q                  BINARY-LONG OCCURS 4.
01 AS-QN                 BINARY-LONG.
01 AS-I                  BINARY-LONG.
01 AS-D                  BINARY-LONG.
01 AS-CON                PIC X(512).
01 AS-C                  PIC X(64) OCCURS 32.
01 AS-NC                 BINARY-LONG.
01 AS-OUTS               BINARY-LONG.
01 AS-ARGI               BINARY-LONG.
01 AS-TIE                BINARY-LONG.
01 VA-ALIGN              BINARY-DOUBLE SIGNED.

*> -------------------------------------------------- instruction parse
01 DST                   PIC X(256).
01 OP                    PIC X(64).
01 P                     BINARY-LONG.
01 ARG-TABLE.
   05 A                  PIC X(8192) OCCURS 64.
*> A(n) came from TOK(A-K(n)): long operands are read from LN by position
01 A-K-TABLE.
   05 A-K                BINARY-LONG OCCURS 64.
01 AN                    BINARY-LONG.
01 K                     BINARY-LONG.
01 K2                    BINARY-LONG.
01 L                     BINARY-LONG.
01 PP                    BINARY-LONG.

*> ------------------------------------------- call / param arg splitter
01 PARGS                 PIC X(65536).
01 PARGS-LEN             BINARY-LONG.
01 PIECE                 PIC X(65536).
01 PIECE-LEN             BINARY-LONG.
01 SPLIT-TABLE.
   05 SPLIT-VAL          PIC X(256)  OCCURS 1024.
   05 SPLIT-TY           PIC X(1024)  OCCURS 1024.
   05 SPLIT-FULL         PIC X(65536) OCCURS 1024.
01 SPLIT-N               BINARY-LONG.
01 SJ                    BINARY-LONG.
01 PF-K                  BINARY-LONG.

*> ------------------------------------------------------------ structs
*> One entry per struct type: named (%struct.x = type {...}) or an
*> anonymous literal ({ i32, ptr }) met in an instruction, whose name is
*> its own text. Layout is computed LAZILY: LLVM happily defines
*> %struct.rect before the %struct.point it contains, and COBOL
*> paragraphs cannot recurse, so RESOLVE-STRUCTS iterates to a fixpoint.
01 ST-TABLE.
   05 ST-ENTRY OCCURS 256.
      10 ST-NAME         PIC X(1024).
      10 ST-PACKED       PIC X.
      10 ST-DONE         PIC X.
      10 ST-SIZE         BINARY-DOUBLE SIGNED.
      10 ST-ALIGN        BINARY-DOUBLE SIGNED.
      10 ST-NF           BINARY-LONG.
      10 ST-FIELD OCCURS 128.
         15 ST-FOFF      BINARY-DOUBLE SIGNED.
         15 ST-FTY       PIC X(1024).
01 ST-N                  BINARY-LONG VALUE 0.
01 SI                    BINARY-LONG.
01 SF                    BINARY-LONG.
01 FS-NAME               PIC X(1024).
01 RS-TL                 BINARY-LONG.
01 FS-IDX                BINARY-LONG.
01 RS-BODY               PIC X(8192).
01 RS-LEN                BINARY-LONG.
01 RS-PROGRESS           PIC X.
01 SA-TY                 PIC X(1024).
01 SA-SIZE               BINARY-DOUBLE SIGNED.
01 SA-ALIGN              BINARY-DOUBLE SIGNED.
01 SA-MULT               BINARY-DOUBLE SIGNED.
01 SA-OK                 PIC X.
01 CL-OFF                BINARY-DOUBLE SIGNED.
01 CL-MAXAL              BINARY-DOUBLE SIGNED.
01 CL-OK                 PIC X.
01 AE-IN                 PIC X(1024).
01 AE-N                  BINARY-DOUBLE SIGNED.
01 AE-ELEM               PIC X(1024).
01 AE-K                  BINARY-LONG.
01 AE-L                  BINARY-LONG.
01 GEP-FIELD             BINARY-LONG.
01 PF-DEPTH              BINARY-LONG.

*> ------------------------------------------------------------- floats
*> Floats travel as raw IEEE bits in ordinary V() slots; all math is in
*> runtime/softfloat.cob. FCTX is the float type an operand is read as,
*> because LLVM prints float constants as DOUBLE hex bits.
01 FCTX                  PIC X(8) VALUE "double".
01 FW                    BINARY-LONG.
01 FW2                   BINARY-LONG.
01 FHALF-TXT             PIC X(32).
01 FC-U                  PIC S9(38) COMP-3.
01 FC-MAG                PIC S9(38) COMP-3.
01 FC-EF                 PIC S9(38) COMP-3.
01 FC-FR                 PIC S9(38) COMP-3.
01 FC-F32                PIC S9(38) COMP-3.
01 FC-M32                PIC S9(38) COMP-3.
01 FC-S                  BINARY-LONG.
01 FC-FE                 BINARY-LONG.
01 FC-I                  BINARY-LONG.
01 FC-DIG                BINARY-LONG.
01 FC-STR                PIC X(64).
01 XF64                  USAGE FLOAT-LONG.
01 XF64B REDEFINES XF64  PIC X(8).
01 XI64                  USAGE BINARY-DOUBLE SIGNED.
01 XI64B REDEFINES XI64  PIC X(8).
*> exact decimal -> double (LLVM prints "9.995000e+01" whenever that
*> round-trips, which does NOT mean it is exact; and GnuCOBOL's own
*> decimal->float conversion is 1 ULP off. So: integers.)
01 TP2-TABLE.
   05 TP2                PIC S9(38) COMP-3 OCCURS 127.
01 DC-D                  PIC S9(38) COMP-3.
01 DC-P5                 PIC S9(38) COMP-3.
01 DC-N                  PIC S9(38) COMP-3.
01 DC-R                  PIC S9(38) COMP-3.
01 DC-M                  PIC S9(38) COMP-3.
01 DC-Q                  PIC S9(38) COMP-3.
01 DC-X                  PIC S9(38) COMP-3.
01 DC-HALF               PIC S9(38) COMP-3.
01 DC-EF                 PIC S9(38) COMP-3.
01 DC-FR                 PIC S9(38) COMP-3.
01 DC-E                  BINARY-LONG.
01 DC-K                  BINARY-LONG.
01 DC-FD                 BINARY-LONG.
01 DC-EPOS               BINARY-LONG.
01 DC-I                  BINARY-LONG.
01 DC-S                  BINARY-LONG.
01 DC-SH                 BINARY-LONG.
01 DC-BL                 BINARY-LONG.
01 DC-TOP                BINARY-LONG.
01 DC-QE                 BINARY-LONG.
01 DC-LO                 BINARY-LONG.
01 DC-HI                 BINARY-LONG.
01 DC-MID                BINARY-LONG.
01 DC-STICKY             PIC X.
01 DC-SEEN-DOT           PIC X.
*> tiny bignum for the out-of-range path: two numbers, base 10^9 limbs
01 BN-TABLE.
   05 BN-NUM OCCURS 2.
      10 BN-LEN          BINARY-LONG.
      10 BN-LIMB         PIC S9(18) COMP-3 OCCURS 64.
01 BN-W                  BINARY-LONG.
01 BN-K                  PIC S9(18) COMP-3.
01 BN-N                  BINARY-LONG.
01 BN-I                  BINARY-LONG.
01 BN-T                  PIC S9(38) COMP-3.
01 BN-CARRY              PIC S9(38) COMP-3.
01 BN-X                  PIC S9(38) COMP-3.
01 BN-C                  BINARY-LONG.
01 CM-M                  PIC S9(38) COMP-3.
01 CM-E                  BINARY-LONG.
01 CM-RES                BINARY-LONG.
01 BS-LO                 PIC S9(38) COMP-3.
01 BS-HI                 PIC S9(38) COMP-3.
01 BS-MID                PIC S9(38) COMP-3.
01 BS-B                  PIC S9(38) COMP-3.
01 FO-OP                 PIC X(3).
01 FO-PRED               PIC X(3).
01 FO-A                  PIC X(64).
01 FO-B                  PIC X(64).
01 FO-W                  BINARY-LONG.
01 FO-W2                 BINARY-LONG.

*> ---------------------------------------------- wide ints (i65..i120)
01 TW-BIG                PIC S9(38) COMP-3.
01 TW-ED                 PIC -(38)9.
01 TW-I                  BINARY-LONG.
01 TW-N                  BINARY-LONG.
01 PN1                   PIC X(8).
01 PN2                   PIC X(8).
01 PSZ                   PIC X(8).

*> ------------------------------------- constant-expression folding
*> clang nests constant expressions inside operands:
*>   br i1 icmp ult (ptr @__heap_end, ptr @__heap_base), ...
*>   store i32 sub (i32 ptrtoint (ptr @a to i32), i32 ptrtoint (...)), ...
*> No recursion in COBOL, so: find the INNERMOST foldable "( ... )",
*> evaluate it, splice the number into the line, repeat until none left.
01 CX-DONE               PIC X.
01 CX-FOUND              PIC X.
01 CX-STK-TABLE.
   05 CX-STK             BINARY-LONG OCCURS 128.
01 CX-SP                 BINARY-LONG.
01 CX-Q                  PIC X.
01 CX-LP                 BINARY-LONG.
01 CX-RP                 BINARY-LONG.
01 CX-START              BINARY-LONG.
01 CX-WS                 BINARY-LONG.
01 CX-WE                 BINARY-LONG.
01 CX-WORD               PIC X(64).
01 CX-OPW                PIC X(64).
01 CX-PRED               PIC X(8).
01 CX-TRIES              BINARY-LONG.
01 CX-C                  PIC X(8192).
01 CX-CLEN               BINARY-LONG.
01 CX-TO                 BINARY-LONG.
01 CX-T1                 PIC X(256).
01 CX-T2                 PIC X(256).
*> computed goto: blockaddress(@f, %bb) <-> a number, 2130706432 + n.
*> Registered on first sight, from either end (the constant or the
*> indirectbr that lists it), so the order they appear in doesn't matter.
01 BA-TABLE.
   05 BA-KEY             PIC X(256) OCCURS 8192.
01 BA-N                  BINARY-LONG VALUE 0.
01 BA-FN                 PIC X(128).
01 BA-LBL                PIC X(128).
01 BA-WANT               PIC X(256).
01 BA-ID                 BINARY-DOUBLE SIGNED.
01 BA-I                  BINARY-LONG.
01 BA-J                  BINARY-LONG.
01 BA-K                  BINARY-LONG.
01 BA-INSTR             PIC X.
01 BA-CNT                BINARY-LONG.
01 BA-ARGS               PIC X(512).
01 IB-OPX                PIC X(256).
01 IB-TXT                PIC X(1048576).
01 IB-LEN                BINARY-LONG.
01 IB-N                  BINARY-LONG.
01 IB-SEQ                BINARY-LONG VALUE 0.
01 IB-LO                 BINARY-DOUBLE SIGNED.
01 IB-HI                 BINARY-DOUBLE SIGNED.
01 IB-V                  BINARY-DOUBLE SIGNED.
01 IB-LO-TXT             PIC X(40).
01 IB-BAD                PIC X(40).
01 IB-TARGETS.
   05 IB-TGT OCCURS 8192.
      10 IB-ID           BINARY-DOUBLE SIGNED.
      10 IB-PARA         PIC X(80).
01 CX-V1                 PIC S9(38) COMP-3.
01 CX-V2                 PIC S9(38) COMP-3.
01 CX-R                  PIC S9(38) COMP-3.
01 CX-VAL                PIC S9(38) COMP-3.
01 CX-FULL               PIC S9(38) COMP-3.
01 CX-HALF               PIC S9(38) COMP-3.
01 CX-B1                 PIC S9(38) COMP-3.
01 CX-B2                 PIC S9(38) COMP-3.
01 CX-PLACE              PIC S9(38) COMP-3.
01 CX-I                  BINARY-LONG.
01 CX-TAIL               PIC X(1048576).
01 CX-PTR                BINARY-LONG.

*> --------------------------------------------- constructors, linker
01 CT-TABLE.
   05 CT-ENTRY OCCURS 64.
      10 CT-PRIO         BINARY-LONG.
      10 CT-NAME         PIC X(128).
01 CT-N                  BINARY-LONG VALUE 0.
01 CT-I                  BINARY-LONG.
01 CT-J                  BINARY-LONG.
01 CT-TMP-P              BINARY-LONG.
01 CT-TMP-N              PIC X(128).
01 G-EXT                 PIC X.
01 HEAP-BASE             BINARY-DOUBLE SIGNED.
*> C name -> external program name ("c_" + name, up to 63 characters)
01 MG-IN                 PIC X(128).
01 AG-S                  BINARY-LONG.
*> @a = alias ..., ptr @b   (musl's weak_alias(), everywhere)
01 AL-TABLE.
   05 AL-ENTRY OCCURS 1024.
      10 AL-NAME         PIC X(128).
      10 AL-TGT          PIC X(128).
      10 AL-DONE         PIC X.
01 AL-N                  BINARY-LONG VALUE 0.
01 AL-I                  BINARY-LONG.
01 AL-PROGRESS           PIC X.
01 AL-HOPS               BINARY-LONG.
01 AG-F                  BINARY-LONG.
01 AG-NF                 BINARY-LONG.
01 AG-ADDR               PIC X(64).
01 AG-VAL                PIC X(1024).
01 AG-SLOT               PIC X(64).
01 AG-OFF-TXT            PIC X(32).
*> aggregates as SSA values: the scalar leaves of a type, in order
01 LF-TABLE.
   05 LF-E OCCURS 512.
      10 LF-TY              PIC X(32).
      10 LF-OFF             BINARY-LONG.
      10 LF-CLS             PIC X.
01 LF-N                  BINARY-LONG.
01 FL-IN                 PIC X(1024).
01 FL-T                  PIC X(1024).
01 FL-MODE               PIC X.
01 FL-COUNT              BINARY-LONG.
01 FL-D                  BINARY-LONG.
01 FL-STACK.
   05 FL-FR OCCURS 32.
      10 FL-TY              PIC X(1024).
      10 FL-ETY             PIC X(1024).
      10 FL-BASE            BINARY-LONG.
      10 FL-I               BINARY-LONG.
      10 FL-N               BINARY-LONG.
      10 FL-SIDX            BINARY-LONG.
      10 FL-ESZ             BINARY-LONG.
      10 FL-KIND            PIC X.
01 LR-CUR                PIC X(1024).
01 LR-ELEM               PIC X(1024).
01 LR-START              BINARY-LONG.
01 LR-CNT                BINARY-LONG.
01 LR-S                  BINARY-LONG.
01 LR-K                  BINARY-LONG.
01 LR-K0                 BINARY-LONG.
01 LR-J                  BINARY-LONG.
01 LR-IDX                BINARY-LONG.
01 AG-SRC                PIC X(1024).
01 AG-SRC2               PIC X(1024).
*> VEC-CONST-LEAF
01 VC-L                  BINARY-LONG.
01 VC-I                  BINARY-LONG.
01 VC-S                  BINARY-LONG.
01 VC-K                  BINARY-LONG.
01 VC-D                  BINARY-LONG.
01 VC-C                  PIC X.
01 VC-Q                  PIC X.
01 VC-E                  PIC X(1024).
01 VB-ADDR               PIC X(64).
01 AG-DST                PIC X(128).
01 AG-SK                 BINARY-LONG.
01 AG-SK2                BINARY-LONG.
01 AG-DK                 BINARY-LONG.
01 AG-LF                 BINARY-LONG.
01 AG-NL                 BINARY-LONG.
01 AG-SCALAR             PIC X.
01 AG-DIR                PIC X.
01 AG-COND               PIC X(128).
01 AGM-S                 PIC X(128).
01 AGM-S2                PIC X(128).
01 AGM-D                 PIC X(128).
01 AG-BIG                PIC X(64).
01 MG-T                  PIC X(128).
01 MG-OUT                PIC X(64).
01 MG-L                  BINARY-LONG.
01 BV-ANY                PIC X.
01 BV-SAVE               PIC X(64).
01 BV-POS                BINARY-LONG.
01 BV-TY                 PIC X(1024).
01 BV-SRC                PIC X(64).
01 BV-SIZE-TXT           PIC X(32).
01 BV-NAME               PIC X(128).
01 BV-TABLE.
   05 BV-REF             PIC X(64) OCCURS 64.
01 SP-Q                  PIC X.

*> -------------------------------------------- second, private splitter
*> SPLIT-ARGS's results are often still being iterated when a struct
*> gets registered or a constant GEP gets folded, so those use SPLIT2.
*> No recursion, no locals: every routine needs its own scratch.
01 S2-SRC                PIC X(8192).
01 S2-LEN                BINARY-LONG.
01 S2-CI                 BINARY-LONG.
01 S2-DEPTH              BINARY-LONG.
01 S2-Q                  PIC X.
01 S2-CH                 PIC X.
01 S2-PIECE              PIC X(8192).
01 S2-PL                 BINARY-LONG.
01 S2-TABLE.
   05 S2-ITEM            PIC X(8192) OCCURS 1024.
01 S2-N                  BINARY-LONG.

*> --------------------------------------- constant-expression GEP fold
01 CG-TABLE.
   05 CG-ITEM            PIC X(1024) OCCURS 32.
01 CG-N                  BINARY-LONG.
01 CG-I                  BINARY-LONG.
01 CG-LEN                BINARY-LONG.
01 CG-CUR                PIC X(1024).
01 CG-ADDR               BINARY-DOUBLE SIGNED.
01 CG-IDX                BINARY-DOUBLE SIGNED.
01 LW-IN                 PIC X(256).
01 LW-OUT                PIC X(256).
01 LW-K                  BINARY-LONG.
01 LW-L                  BINARY-LONG.
01 NG-I                  BINARY-LONG.
01 NG-J                  BINARY-LONG.
01 NG-TMP                PIC X(1048576).
01 CL-SI                 BINARY-LONG.

*> ------------------------------------- aggregate initializer work stack
*> Nested constants ({ %struct.p { i32 1, i32 2 }, [2 x i8] c"hi" })
*> are walked with an explicit stack, for the same no-recursion reason.
*> the global initializer walk (INIT-GLOBAL): frames over G-INIT
01 FR-STACK.
   05 FR-ENTRY OCCURS 64.
      10 FR-KIND         PIC X.
      10 FR-TY           PIC X(1024).
      10 FR-ETY          PIC X(1024).
      10 FR-ESIZE        BINARY-DOUBLE SIGNED.
      10 FR-SIDX         BINARY-LONG.
      10 FR-ADDR         BINARY-DOUBLE SIGNED.
      10 FR-POS          BINARY-LONG.
      10 FR-END          BINARY-LONG.
      10 FR-IDX          BINARY-LONG.
01 FR-N                  BINARY-LONG.
01 IV-TY                 PIC X(1024).
01 IV-POS                BINARY-LONG.
01 IV-LEN                BINARY-LONG.
01 IV-ADDR               BINARY-DOUBLE SIGNED.
01 IE-P                  BINARY-LONG.
01 IE-START              BINARY-LONG.
01 IE-SP                 BINARY-LONG.
01 IE-DEPTH              BINARY-LONG.
01 IE-Q                  PIC X.
01 WK-TY1                PIC X(1024).
01 WK-INIT1              PIC X(65536).
01 WK-ADDR1              BINARY-DOUBLE SIGNED.
01 WK-ETY                PIC X(1024).
01 WK-ESIZE              BINARY-DOUBLE SIGNED.
01 WK-SIDX               BINARY-LONG.
01 SI-ED1                PIC ZZZ9.
01 SI-ED2                PIC ZZZ9.
01 WK-VAL                PIC X(65536).
01 WK-FADDR              BINARY-DOUBLE SIGNED.
01 PR-CI                 BINARY-LONG.
01 PR-DEPTH              BINARY-LONG.
01 PR-LEN                BINARY-LONG.

*> ----------------------------------------------------------- operands
01 OPND                  PIC X(8192).
01 OPX                   PIC X(64).
01 OPE                   PIC X(64).
01 X1                    PIC X(64).
01 X2                    PIC X(64).
01 OW-SB                 BINARY-LONG.
01 AC-ESIZE              BINARY-DOUBLE SIGNED.
01 AC-COUNT              PIC X(64).
01 WB-RTN                PIC X(8).
01 WB-X                  PIC X(64).
01 WB-LO                 PIC X(8).
01 WB-HI                 PIC X(8).
01 OW-SB-TXT             PIC X(8).
01 P2-TXT                PIC X(80).
01 P2Q-TXT               PIC X(80).
01 SH-GUARD              PIC X.
01 SH-SEQ                BINARY-LONG VALUE 0.
01 SH-SEQ-TXT            PIC X(12).
01 SH-AMT                PIC X(64).
01 UM-MAX                PIC X(48).
01 IW-TY                 PIC X(1024).
01 IW                    PIC X.
01 CALL-RTY              PIC X(1024).
01 P2-ED                 PIC -(39)9.
01 P2-K                  BINARY-LONG SIGNED.
01 X3                    PIC X(64).
01 M1                    PIC X(64).
01 M2                    PIC X(64).
01 DX                    PIC X(64).
01 NUM-VAL               BINARY-DOUBLE SIGNED.
01 NUM-ED                PIC -(19)9.
01 NUM-TXT               PIC X(32).
01 SZ-TXT                PIC X(32).
01 AL-TXT                PIC X(32).
01 SN-BUF                PIC X(8192).
01 MP-L                  BINARY-LONG.
01 MP-I                  BINARY-LONG.
01 MP-H1                 PIC 9(10).
01 MP-H2                 PIC 9(10).
01 PARA                  PIC X(80).
01 PARA2                 PIC X(80).
01 PR-IN                 PIC X(8192).
01 EXPR                  PIC X(1024).
01 EXPR-PTR              BINARY-LONG.
01 COP                   PIC X(8).
01 UNSIGNED-CMP          PIC X.
01 CALLEE                PIC X(128).

*> -------------------------------------------------------------- types
01 TY                    PIC X(1024).
01 TW                    BINARY-LONG.
01 HALF-TXT              PIC X(40).
01 FULL-TXT              PIC X(40).
01 TS-TY                 PIC X(1024).
01 TS-SIZE               BINARY-DOUBLE SIGNED.
01 TS-MULT               BINARY-DOUBLE SIGNED.
01 TS-N                  BINARY-DOUBLE SIGNED.
01 TS-L                  BINARY-LONG.
01 TS-K                  BINARY-LONG.
01 TS-ELEM               PIC X(1024).
01 CUR-TY                PIC X(1024).
01 ALIGN-N               BINARY-DOUBLE SIGNED.

*> ------------------------------------------------------------ globals
01 G-TY                  PIC X(1024).
01 G-INIT                PIC X(1048576).
01 GI-LEN                BINARY-LONG.
01 CS-BUF                PIC X(1048576).
01 G-ADDR                BINARY-DOUBLE SIGNED.
01 G-SKIP                PIC X.
01 G-OFF                 BINARY-DOUBLE SIGNED.
01 G-ELEM-SIZE           BINARY-DOUBLE SIGNED.
01 HEXDIG                PIC X(16) VALUE "0123456789ABCDEF".
01 HEXBUF                PIC X(64).
01 HEX-LEN               BINARY-LONG.
01 HEX-BYTES             BINARY-LONG.
01 BYTE-VAL              BINARY-LONG.
01 HI-N                  BINARY-LONG.
01 LO-N                  BINARY-LONG.

PROCEDURE DIVISION.
*> =====================================================================
MAIN-LINE.
    MOVE 1 TO TP2(1)
    PERFORM VARYING DC-I FROM 2 BY 1 UNTIL DC-I > 127
        COMPUTE TP2(DC-I) = TP2(DC-I - 1) + TP2(DC-I - 1)
    END-PERFORM
    ACCEPT WS-IN-NAME FROM ARGUMENT-VALUE
    ACCEPT WS-OUT-NAME FROM ARGUMENT-VALUE
    PERFORM SET-MEMORY-MAP
    IF WS-IN-NAME = SPACES OR WS-OUT-NAME = SPACES
        DISPLAY "usage: cobolc input.ll output.cob" UPON SYSERR
        MOVE 2 TO RETURN-CODE
        STOP RUN
    END-IF
    OPEN INPUT IR-FILE
    IF WS-IN-STAT NOT = "00"
        DISPLAY "cobolc: cannot open " FUNCTION TRIM(WS-IN-NAME)
            " (status " WS-IN-STAT ")" UPON SYSERR
        MOVE 2 TO RETURN-CODE
        STOP RUN
    END-IF
    *> Pass 1: learn every function name. Pass 2: everything else.
    *> Reading a file twice to resolve forward references: COBOL has been
    *> doing this since before linkers were cool.
    PERFORM SCAN-FUNCTIONS
    PERFORM PATCH-LINKER-SYMBOLS
    PERFORM RESOLVE-ALIASES
    CLOSE IR-FILE
    OPEN INPUT IR-FILE
    MOVE "N" TO WS-EOF
    MOVE 0 TO LINE-NO
    OPEN OUTPUT COB-FILE
    PERFORM WRITE-PROLOGUE
    PERFORM UNTIL WS-EOF = "Y"
        MOVE 0 TO IR-LEN
        READ IR-FILE
            AT END
                MOVE "Y" TO WS-EOF
            NOT AT END
                ADD 1 TO LINE-NO
                PERFORM RECORD-TO-LN
                PERFORM PROCESS-LINE
        END-READ
    END-PERFORM
    PERFORM WRITE-INIT-PROGRAM
    PERFORM WRITE-DISPATCH-PROGRAM
    CLOSE IR-FILE COB-FILE
    MOVE 0 TO RETURN-CODE
    STOP RUN.

*> =====================================================================
*> Line dispatch
*> =====================================================================
*> Pass 1: functions get IDs, struct types get registered, and every
*> global gets its address, so pass 2 may reference anything anywhere.
SCAN-FUNCTIONS.
    PERFORM UNTIL WS-EOF = "Y"
        MOVE 0 TO IR-LEN
        READ IR-FILE
            AT END
                MOVE "Y" TO WS-EOF
            NOT AT END
                ADD 1 TO LINE-NO
                PERFORM RECORD-TO-LN
                MOVE IR-LEN TO LN-LEN
                PERFORM TRIM-LN
                EVALUATE TRUE
                    WHEN LN(1:7) = "define " OR LN(1:8) = "declare "
                        PERFORM TOKENIZE
                        PERFORM REGISTER-FUNCTION
                    WHEN LN(1:12) = "attributes #"
                        PERFORM REGISTER-ATTRIBUTES
                    WHEN LN(1:1) = "%" OR LN(1:1) = "@"
                        PERFORM NORMALIZE-CONST-GEP
                        PERFORM TOKENIZE
                        IF TOK-N >= 4 AND TOK(1)(1:1) = "%" AND TOK(3) = "type"
                            MOVE TOK(1) TO FS-NAME
                            MOVE TOK(4) TO RS-BODY
                            PERFORM REGISTER-STRUCT
                        END-IF
                        IF TOK(1)(1:1) = "@"
                            PERFORM ALLOCATE-GLOBAL
                        END-IF
                END-EVALUATE
        END-READ
    END-PERFORM.

*> "attributes #N = { ... norecurse ... }": remember N. A function that
*> LLVM proved never re-entered keeps its slots in WORKING-STORAGE, which
*> is static, instead of LOCAL-STORAGE, which GnuCOBOL allocates (and
*> zeroes, and frees) on every call (END-FUNCTION).
REGISTER-ATTRIBUTES.
    MOVE 0 TO AT-N
    MOVE 13 TO K
    PERFORM UNTIL K > LN-LEN OR LN(K:1) NOT NUMERIC
        COMPUTE AT-N = AT-N * 10 + FUNCTION NUMVAL(LN(K:1))
        ADD 1 TO K
    END-PERFORM
    MOVE 0 TO AT-CNT
    INSPECT LN(1:LN-LEN) TALLYING AT-CNT FOR ALL " norecurse "
    IF AT-CNT > 0 AND AT-N < 8192
        MOVE "Y" TO AT-NOREC(AT-N + 1)
    END-IF.

REGISTER-FUNCTION.
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > TOK-N
        IF TOK(K)(1:1) = "@"
            MOVE 0 TO PP
            INSPECT TOK(K) TALLYING PP FOR CHARACTERS BEFORE INITIAL "("
            IF FN-T-N >= 4096
                MOVE "more than 4096 functions" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            ADD 1 TO FN-T-N
            MOVE SPACES TO FN-T-NAME(FN-T-N)
            MOVE TOK(K)(2:PP - 1) TO FN-T-NAME(FN-T-N)
            MOVE "N" TO FN-T-TAKEN(FN-T-N)
            MOVE 0 TO FN-T-ALIAS(FN-T-N)
            IF FN-T-NAME(FN-T-N) = "setjmp" OR FN-T-NAME(FN-T-N) = "_setjmp"
               OR FN-T-NAME(FN-T-N) = "sigsetjmp"
                MOVE "Y" TO SJ-MODULE
            END-IF
            IF LN(1:7) = "define "
                MOVE "Y" TO FN-T-DEF(FN-T-N)
            ELSE
                MOVE "N" TO FN-T-DEF(FN-T-N)
            END-IF
            EXIT PERFORM
        END-IF
    END-PERFORM.

*> LK-NAME "@add" -> FN-T-IDX (0 if not a function)
FIND-FUNC.
    MOVE 0 TO FN-T-IDX
    PERFORM VARYING FF-I FROM 1 BY 1 UNTIL FF-I > FN-T-N
        IF FN-T-NAME(FF-I) = LK-NAME(2:)
            MOVE FF-I TO FN-T-IDX
            EXIT PERFORM
        END-IF
    END-PERFORM
    *> an alias is the function it names
    MOVE 0 TO AL-HOPS
    PERFORM UNTIL FN-T-IDX = 0 OR AL-HOPS > 16
        IF FN-T-ALIAS(FN-T-IDX) = 0
            EXIT PERFORM
        END-IF
        MOVE FN-T-ALIAS(FN-T-IDX) TO FN-T-IDX
        ADD 1 TO AL-HOPS
    END-PERFORM.

*> IR-REC -> LN. "READ ... INTO LN" space-fills all 1 MB of LN for every
*> line; instead copy the record and blank only what the last line used
*> (splices only ever shorten a line, so that's the high-water mark).
RECORD-TO-LN.
    IF IR-LEN > 0
        MOVE IR-REC(1:IR-LEN) TO LN(1:IR-LEN)
    END-IF
    IF LN-HIGH > IR-LEN
        MOVE SPACES TO LN(IR-LEN + 1:LN-HIGH - IR-LEN)
    END-IF
    MOVE IR-LEN TO LN-HIGH.

*> LN-LEN (an upper bound: the record length) -> without trailing spaces
TRIM-LN.
    IF LN-LEN >= 1048576
        MOVE "an IR line is 1 MB or longer (LN and IR-REC are 1 MB)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM UNTIL LN-LEN = 0
        IF LN(LN-LEN:1) NOT = SPACE
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM LN-LEN
    END-PERFORM.

PROCESS-LINE.
    MOVE IR-LEN TO LN-LEN
    PERFORM TRIM-LN
    IF LN-LEN = 0
        EXIT PARAGRAPH
    END-IF
    PERFORM NORMALIZE-BLOCKADDR
    PERFORM FOLD-CONST-EXPRS
    PERFORM TOKENIZE
    IF TOK-N = 0
        EXIT PARAGRAPH
    END-IF
    EVALUATE TRUE
        WHEN IN-SWITCH = "Y"
            PERFORM SWITCH-CASE-LINE
        WHEN TOK(1) = "define"
            PERFORM START-FUNCTION
        WHEN TOK(1) = "}" AND IN-FUNC = "Y"
            PERFORM END-FUNCTION
        WHEN IN-FUNC = "N" AND TOK(1)(1:1) = "@"
            PERFORM INIT-GLOBAL
        WHEN IN-FUNC = "N" AND TOK(1)(1:1) = "%" AND TOK-N >= 4
             AND TOK(3) = "type"
            *> registered in pass 1
            CONTINUE
        WHEN IN-FUNC = "Y" AND LN(1:1) NOT = SPACE
            PERFORM DEFINE-LABEL
        WHEN IN-FUNC = "Y"
            PERFORM TRANSLATE-INSTR
        WHEN OTHER
            CONTINUE
    END-EVALUATE.

*> "getelementptr inbounds (T, ptr @g, i32 0, i32 1)" used as an operand
*> becomes "getelementptr(T, ...)": one token, folded by CONST-GEP.
*> (An instruction "getelementptr inbounds T, ..." has no "(" and is left.)
NORMALIZE-CONST-GEP.
    MOVE 1 TO NG-I
    PERFORM UNTIL NG-I > LN-LEN - 14
        IF LN(NG-I:14) = "getelementptr "
            COMPUTE NG-J = NG-I + 14
            PERFORM UNTIL NG-J > LN-LEN
                EVALUATE TRUE
                    WHEN LN(NG-J:9) = "inbounds "
                        ADD 9 TO NG-J
                    WHEN LN(NG-J:4) = "nuw "
                        ADD 4 TO NG-J
                    WHEN LN(NG-J:5) = "nusw "
                        ADD 5 TO NG-J
                    WHEN OTHER
                        EXIT PERFORM
                END-EVALUATE
            END-PERFORM
            IF LN(NG-J:1) = "("
                MOVE LN(NG-J:) TO NG-TMP
                MOVE NG-TMP TO LN(NG-I + 13:)
                COMPUTE LN-LEN = LN-LEN - (NG-J - NG-I - 13)
            END-IF
        END-IF
        ADD 1 TO NG-I
    END-PERFORM.

FOLD-CONST-EXPRS.
    MOVE "N" TO CX-DONE
    PERFORM UNTIL CX-DONE = "Y"
        PERFORM CX-FIND
        IF CX-FOUND = "Y"
            PERFORM CX-EVAL
            PERFORM CX-SPLICE
        ELSE
            MOVE "Y" TO CX-DONE
        END-IF
    END-PERFORM.

*> innermost "( ... )" whose opener follows a constant-expression keyword
CX-FIND.
    MOVE "N" TO CX-FOUND CX-Q
    MOVE 0 TO CX-SP
    PERFORM VARYING CI FROM 1 BY 1 UNTIL CI > LN-LEN OR CX-FOUND = "Y"
        MOVE LN(CI:1) TO CHR
        EVALUATE TRUE
            WHEN CX-Q = "Y"
                IF CHR = '"'
                    MOVE "N" TO CX-Q
                END-IF
            WHEN CHR = '"'
                MOVE "Y" TO CX-Q
            WHEN CHR = ";"
                *> comment: stop
                MOVE LN-LEN TO CI
            WHEN CHR = "("
                IF CX-SP < 128
                    ADD 1 TO CX-SP
                    MOVE CI TO CX-STK(CX-SP)
                END-IF
            WHEN CHR = ")"
                IF CX-SP > 0
                    MOVE CX-STK(CX-SP) TO CX-LP
                    SUBTRACT 1 FROM CX-SP
                    MOVE CI TO CX-RP
                    PERFORM CX-CHECK-OPENER
                END-IF
        END-EVALUATE
    END-PERFORM.

*> Is the word(s) before CX-LP a constant-expression operator?
CX-CHECK-OPENER.
    MOVE SPACES TO CX-OPW CX-PRED
    COMPUTE CX-WE = CX-LP - 1
    MOVE 0 TO CX-TRIES
    PERFORM UNTIL CX-TRIES > 4
        ADD 1 TO CX-TRIES
        PERFORM UNTIL CX-WE < 1 OR LN(CX-WE:1) NOT = SPACE
            SUBTRACT 1 FROM CX-WE
        END-PERFORM
        IF CX-WE < 1
            EXIT PARAGRAPH
        END-IF
        MOVE CX-WE TO CX-WS
        PERFORM UNTIL CX-WS <= 1
            IF LN(CX-WS - 1:1) = SPACE OR LN(CX-WS - 1:1) = "("
               OR LN(CX-WS - 1:1) = "," OR LN(CX-WS - 1:1) = "["
               OR LN(CX-WS - 1:1) = "{"
                EXIT PERFORM
            END-IF
            SUBTRACT 1 FROM CX-WS
        END-PERFORM
        IF CX-WE - CX-WS + 1 > 64
            EXIT PARAGRAPH
        END-IF
        MOVE SPACES TO CX-WORD
        MOVE LN(CX-WS:CX-WE - CX-WS + 1) TO CX-WORD
        EVALUATE CX-WORD
            WHEN "inbounds" WHEN "nuw" WHEN "nsw" WHEN "nusw" WHEN "exact"
            WHEN "disjoint" WHEN "nneg"
                COMPUTE CX-WE = CX-WS - 1
            WHEN "eq" WHEN "ne" WHEN "ugt" WHEN "uge" WHEN "ult" WHEN "ule"
            WHEN "sgt" WHEN "sge" WHEN "slt" WHEN "sle"
                MOVE CX-WORD TO CX-PRED
                COMPUTE CX-WE = CX-WS - 1
            WHEN "getelementptr" WHEN "ptrtoint" WHEN "inttoptr" WHEN "bitcast"
            WHEN "addrspacecast" WHEN "trunc" WHEN "zext" WHEN "sext"
            WHEN "add" WHEN "sub" WHEN "mul" WHEN "and" WHEN "or" WHEN "xor"
            WHEN "shl" WHEN "lshr" WHEN "ashr" WHEN "icmp"
                IF CX-WORD = "icmp" AND CX-PRED = SPACES
                    EXIT PARAGRAPH
                END-IF
                IF CX-WORD NOT = "icmp" AND CX-PRED NOT = SPACES
                    EXIT PARAGRAPH
                END-IF
                *> only if nothing un-folded is nested inside
                MOVE 0 TO CX-I
                IF CX-RP - CX-LP > 1
                    INSPECT LN(CX-LP + 1:CX-RP - CX-LP - 1)
                        TALLYING CX-I FOR ALL "("
                END-IF
                IF CX-I = 0
                    MOVE CX-WORD TO CX-OPW
                    MOVE CX-WS TO CX-START
                    MOVE "Y" TO CX-FOUND
                END-IF
                EXIT PARAGRAPH
            WHEN OTHER
                EXIT PARAGRAPH
        END-EVALUATE
    END-PERFORM.

*> CX-OPW + LN(CX-LP+1 .. CX-RP-1) -> NUM-VAL
CX-EVAL.
    COMPUTE CX-CLEN = CX-RP - CX-LP - 1
    MOVE SPACES TO CX-C
    IF CX-CLEN > 0
        MOVE LN(CX-LP + 1:CX-CLEN) TO CX-C
    END-IF
    EVALUATE CX-OPW
        WHEN "getelementptr"
            MOVE SPACES TO OPND
            STRING "getelementptr(" DELIMITED BY SIZE
                   CX-C(1:CX-CLEN) DELIMITED BY SIZE
                   ")" DELIMITED BY SIZE INTO OPND
            PERFORM CONST-GEP
            EXIT PARAGRAPH
        WHEN "ptrtoint" WHEN "inttoptr" WHEN "bitcast" WHEN "addrspacecast"
        WHEN "trunc" WHEN "zext" WHEN "sext"
            *> "T1 value to T2"
            MOVE 0 TO CX-TO
            INSPECT CX-C TALLYING CX-TO FOR CHARACTERS BEFORE INITIAL " to "
            MOVE SPACES TO LW-IN CX-T1 CX-T2
            MOVE CX-C(1:CX-TO) TO LW-IN
            UNSTRING LW-IN DELIMITED BY SPACE INTO CX-T1
            MOVE FUNCTION TRIM(CX-C(CX-TO + 5:)) TO CX-T2
            PERFORM LAST-WORD
            PERFORM CX-VALUE
            MOVE CX-VAL TO CX-R
            EVALUATE CX-OPW
                WHEN "trunc"
                    MOVE CX-T2 TO TY
                    PERFORM CX-WIDTH
                    PERFORM CX-WRAP
                WHEN "zext"
                    MOVE CX-T1 TO TY
                    PERFORM CX-WIDTH
                    COMPUTE CX-R = FUNCTION MOD(CX-R, CX-FULL)
            END-EVALUATE
        WHEN OTHER
            *> "T a, T b"
            MOVE SPACES TO S2-SRC
            MOVE CX-CLEN TO S2-LEN
            MOVE CX-C TO S2-SRC
            PERFORM SPLIT2
            IF S2-N NOT = 2
                MOVE "malformed constant expression" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE SPACES TO CX-T1
            UNSTRING S2-ITEM(1) DELIMITED BY SPACE INTO CX-T1
            MOVE S2-ITEM(2) TO LW-IN
            PERFORM LAST-WORD
            PERFORM CX-VALUE
            MOVE CX-VAL TO CX-V2
            MOVE S2-ITEM(1) TO LW-IN
            PERFORM LAST-WORD
            PERFORM CX-VALUE
            MOVE CX-VAL TO CX-V1
            MOVE CX-T1 TO TY
            PERFORM CX-WIDTH
            PERFORM CX-ARITH
    END-EVALUATE
    MOVE CX-R TO NUM-VAL.

CX-ARITH.
    EVALUATE CX-OPW
        WHEN "add"
            COMPUTE CX-R = CX-V1 + CX-V2
            PERFORM CX-WRAP
        WHEN "sub"
            COMPUTE CX-R = CX-V1 - CX-V2
            PERFORM CX-WRAP
        WHEN "mul"
            COMPUTE CX-R = CX-V1 * CX-V2
            PERFORM CX-WRAP
        WHEN "shl"
            MOVE CX-V1 TO CX-R
            PERFORM CX-V2 TIMES
                ADD CX-R TO CX-R
            END-PERFORM
            PERFORM CX-WRAP
        WHEN "lshr" WHEN "ashr"
            IF CX-OPW = "lshr"
                COMPUTE CX-R = FUNCTION MOD(CX-V1, CX-FULL)
            ELSE
                MOVE CX-V1 TO CX-R
            END-IF
            MOVE 1 TO CX-PLACE
            PERFORM CX-V2 TIMES
                ADD CX-PLACE TO CX-PLACE
            END-PERFORM
            COMPUTE CX-R = FUNCTION INTEGER(CX-R / CX-PLACE)
            PERFORM CX-WRAP
        WHEN "and" WHEN "or" WHEN "xor"
            PERFORM CX-BITWISE
            PERFORM CX-WRAP
        WHEN "icmp"
            IF CX-PRED(1:1) = "u"
                COMPUTE CX-V1 = FUNCTION MOD(CX-V1, CX-FULL)
                COMPUTE CX-V2 = FUNCTION MOD(CX-V2, CX-FULL)
            END-IF
            MOVE 0 TO CX-R
            EVALUATE CX-PRED
                WHEN "eq"  IF CX-V1 = CX-V2 MOVE 1 TO CX-R END-IF
                WHEN "ne"  IF CX-V1 NOT = CX-V2 MOVE 1 TO CX-R END-IF
                WHEN "ugt" WHEN "sgt" IF CX-V1 > CX-V2 MOVE 1 TO CX-R END-IF
                WHEN "uge" WHEN "sge" IF CX-V1 >= CX-V2 MOVE 1 TO CX-R END-IF
                WHEN "ult" WHEN "slt" IF CX-V1 < CX-V2 MOVE 1 TO CX-R END-IF
                WHEN "ule" WHEN "sle" IF CX-V1 <= CX-V2 MOVE 1 TO CX-R END-IF
            END-EVALUATE
    END-EVALUATE.

*> and/or/xor of CX-V1, CX-V2 at CX-FULL, the slow honest way
CX-BITWISE.
    COMPUTE CX-B1 = FUNCTION MOD(CX-V1, CX-FULL)
    COMPUTE CX-B2 = FUNCTION MOD(CX-V2, CX-FULL)
    MOVE 0 TO CX-R
    MOVE 1 TO CX-PLACE
    PERFORM UNTIL CX-PLACE >= CX-FULL
        EVALUATE CX-OPW
            WHEN "and"
                IF FUNCTION MOD(CX-B1, 2) = 1 AND FUNCTION MOD(CX-B2, 2) = 1
                    ADD CX-PLACE TO CX-R
                END-IF
            WHEN "or"
                IF FUNCTION MOD(CX-B1, 2) = 1 OR FUNCTION MOD(CX-B2, 2) = 1
                    ADD CX-PLACE TO CX-R
                END-IF
            WHEN "xor"
                IF FUNCTION MOD(CX-B1, 2) NOT = FUNCTION MOD(CX-B2, 2)
                    ADD CX-PLACE TO CX-R
                END-IF
        END-EVALUATE
        DIVIDE CX-B1 BY 2 GIVING CX-B1
        DIVIDE CX-B2 BY 2 GIVING CX-B2
        ADD CX-PLACE TO CX-PLACE
    END-PERFORM.

*> TY -> CX-FULL = 2^w, CX-HALF = 2^(w-1)
CX-WIDTH.
    PERFORM TYPE-WIDTH
    MOVE 1 TO CX-FULL
    PERFORM TW TIMES
        ADD CX-FULL TO CX-FULL
    END-PERFORM
    DIVIDE CX-FULL BY 2 GIVING CX-HALF.

CX-WRAP.
    IF CX-FULL = 2
        COMPUTE CX-R = FUNCTION MOD(CX-R, 2)
    ELSE
        COMPUTE CX-R = FUNCTION MOD(CX-R + CX-HALF, CX-FULL) - CX-HALF
    END-IF.

*> LW-OUT (a constant operand) -> CX-VAL
CX-VALUE.
    EVALUATE TRUE
        WHEN LW-OUT(1:1) = "@"
            MOVE LW-OUT TO LK-NAME
            PERFORM FIND-GLOBAL
            IF LK-FOUND = "Y"
                MOVE LK-VAL TO CX-VAL
            ELSE
                PERFORM FIND-FUNC
                IF FN-T-IDX = 0
                    MOVE SPACES TO FATAL-MSG
                    STRING "constant expression names unknown " DELIMITED BY SIZE
                           LW-OUT DELIMITED BY SPACE INTO FATAL-MSG
                    PERFORM FATAL
                END-IF
                MOVE "Y" TO FN-T-TAKEN(FN-T-IDX)
                COMPUTE CX-VAL = FN-ID-BASE + FN-T-IDX
            END-IF
        WHEN LW-OUT = "null" OR LW-OUT = "undef" OR LW-OUT = "poison"
          OR LW-OUT = "zeroinitializer" OR LW-OUT = "false"
            MOVE 0 TO CX-VAL
        WHEN LW-OUT = "true"
            MOVE 1 TO CX-VAL
        WHEN FUNCTION TEST-NUMVAL(LW-OUT) = 0
            MOVE FUNCTION NUMVAL(LW-OUT) TO CX-VAL
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported constant-expression operand: " DELIMITED BY SIZE
                   LW-OUT DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> replace LN(CX-START .. CX-RP) with the number in NUM-VAL
CX-SPLICE.
    PERFORM ED-NUM
    MOVE SPACES TO CX-TAIL
    IF CX-RP < LN-LEN
        MOVE LN(CX-RP + 1:LN-LEN - CX-RP) TO CX-TAIL
    END-IF
    COMPUTE CX-I = LN-LEN - CX-RP
    MOVE CX-START TO CX-PTR
    MOVE SPACES TO LN(CX-START:LN-LEN - CX-START + 1)
    STRING NUM-TXT DELIMITED BY SPACE INTO LN WITH POINTER CX-PTR
    IF CX-I > 0
        MOVE CX-TAIL(1:CX-I) TO LN(CX-PTR:CX-I)
    END-IF
    COMPUTE LN-LEN = CX-PTR - 1 + CX-I.

*> Split LN into TOK(1..TOK-N) on spaces and commas, but not inside
*> (), [], {}, <> or "". Everything after a top-level ';' is a comment.
TOKENIZE.
    MOVE 0 TO TOK-N TB-LEN DEPTH
    MOVE "N" TO IN-Q TOK-OVER
    PERFORM VARYING CI FROM 1 BY 1 UNTIL CI > LN-LEN
        MOVE LN(CI:1) TO CHR
        EVALUATE TRUE
            WHEN IN-Q = "Y"
                PERFORM TB-APPEND
                IF CHR = '"'
                    MOVE "N" TO IN-Q
                END-IF
            WHEN CHR = '"'
                MOVE "Y" TO IN-Q
                PERFORM TB-APPEND
            WHEN CHR = ";" AND DEPTH = 0
                MOVE LN-LEN TO CI
            WHEN CHR = "(" OR CHR = "[" OR CHR = "{" OR CHR = "<"
                ADD 1 TO DEPTH
                PERFORM TB-APPEND
            WHEN CHR = ")" OR CHR = "]" OR CHR = "}" OR CHR = ">"
                IF DEPTH > 0
                    SUBTRACT 1 FROM DEPTH
                END-IF
                PERFORM TB-APPEND
            WHEN (CHR = SPACE OR CHR = ",") AND DEPTH = 0
                PERFORM TB-FLUSH
            WHEN OTHER
                PERFORM TB-APPEND
        END-EVALUATE
    END-PERFORM
    PERFORM TB-FLUSH.

TB-APPEND.
    IF TB-LEN = 0
        MOVE CI TO TB-START
    END-IF
    *> TB is as long as a line (64 KB, and TRIM-LN refuses longer ones), so
    *> this can't overflow. It used to stop at 32 KB *silently*, cutting
    *> off big global initializers (Csmith found it).
    ADD 1 TO TB-LEN
    MOVE CHR TO TB(TB-LEN:1).

TB-FLUSH.
    IF TB-LEN > 0
        IF TOK-N < 64
            ADD 1 TO TOK-N
            MOVE TB(1:TB-LEN) TO TOK(TOK-N)
            MOVE TB-START TO TOK-POS(TOK-N)
            MOVE TB-LEN TO TOK-LEN(TOK-N)
        ELSE
            MOVE "Y" TO TOK-OVER
        END-IF
        MOVE 0 TO TB-LEN
    END-IF.

*> =====================================================================
*> Functions
*> =====================================================================
START-FUNCTION.
    *> the allocas at the top of the entry block are laid out here, at
    *> compile time (DO-ALLOCA)
    MOVE "Y" TO AP-ACTIVE
    MOVE 0 TO AP-OFF
    MOVE 0 TO K
    PERFORM VARYING K2 FROM 1 BY 1 UNTIL K2 > TOK-N OR K > 0
        IF TOK(K2)(1:1) = "@"
            MOVE K2 TO K
        END-IF
    END-PERFORM
    IF K = 0
        MOVE "define without a function name" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE TOK(K) TO FN-SIG
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(FN-SIG TRAILING))
    MOVE 0 TO PP
    INSPECT FN-SIG TALLYING PP FOR CHARACTERS BEFORE INITIAL "("
    MOVE SPACES TO FN-NAME
    MOVE FN-SIG(2:PP - 1) TO FN-NAME
    INSPECT FN-NAME REPLACING ALL "." BY "_"
    MOVE SPACES TO PARGS
    COMPUTE PARGS-LEN = L - PP - 2
    IF PARGS-LEN > 0
        MOVE FN-SIG(PP + 2:PARGS-LEN) TO PARGS
    END-IF
    ADD 1 TO FN-COUNT
    MOVE "N" TO FN-WIDE
    MOVE "N" TO FN-NOREC
    MOVE "N" TO FN-HUGE
    PERFORM VARYING K2 FROM 1 BY 1 UNTIL K2 > TOK-N
        IF TOK(K2)(1:1) = "#" AND TOK(K2)(2:1) IS NUMERIC
            MOVE 0 TO AT-N
            MOVE 2 TO K
            PERFORM UNTIL K > 12 OR TOK(K2)(K:1) NOT NUMERIC
                COMPUTE AT-N = AT-N * 10 + FUNCTION NUMVAL(TOK(K2)(K:1))
                ADD 1 TO K
            END-PERFORM
            IF AT-N < 8192
                MOVE AT-NOREC(AT-N + 1) TO FN-NOREC
            END-IF
        END-IF
    END-PERFORM
    MOVE 0 TO SJ-N
    MOVE SYM-GN TO SYM-N
    MOVE 0 TO V-COUNT BODY-N
    MOVE 0 TO PHI-N PE-N PH-AR-N BK-N ED-N PS-N
    MOVE "Y" TO IN-FUNC
    MOVE "B" TO EMIT-TO
    PERFORM SPLIT-ARGS
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        IF SPLIT-VAL(SJ) = "..."
            *> variadic: the caller's hidden buffer pointer arrives here
            MOVE "%__va" TO OPND
        ELSE
            MOVE SPLIT-VAL(SJ) TO OPND
        END-IF
        IF SPLIT-TY(SJ)(1:1) = "{" OR SPLIT-TY(SJ)(1:1) = "%"
           OR SPLIT-TY(SJ)(1:1) = "[" OR SPLIT-TY(SJ)(1:2) = "<{"
              OR (SPLIT-TY(SJ)(1:1) = "<" AND SPLIT-TY(SJ)(2:1) IS NUMERIC)
            *> an aggregate by value: CC-ARG(n) is the address of a copy
            MOVE SJ TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO AG-ADDR
            STRING "CC-ARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")" DELIMITED BY SIZE INTO AG-ADDR
            MOVE OPND TO AG-VAL
            MOVE SPLIT-TY(SJ) TO FL-IN
            MOVE "L" TO AG-DIR
            PERFORM AGG-MEM
            EXIT PERFORM CYCLE
        END-IF
        PERFORM RESOLVE-OPERAND
        MOVE SPLIT-TY(SJ) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0
            MOVE "Y" TO FN-HUGE
            MOVE OPX TO MS-SRC
            PERFORM HUGE-OPERAND
            MOVE SJ TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    MOVE CC-HARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ") TO " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            EXIT PERFORM CYCLE
        END-IF
        MOVE SPLIT-TY(SJ) TO IW-TY
        PERFORM IS-WIDE-TY
        MOVE SJ TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        IF IW = "Y"
            MOVE "Y" TO FN-WIDE
            STRING "    MOVE CC-WARG(" DELIMITED BY SIZE
                   NUM-TXT DELIMITED BY SPACE ") TO " DELIMITED BY SIZE
                   OPX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
        ELSE
            STRING "    MOVE CC-ARG(" DELIMITED BY SIZE
                   NUM-TXT DELIMITED BY SPACE
                   ") TO " DELIMITED BY SIZE
                   OPX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE
                   INTO E-LINE
        END-IF
        PERFORM EMIT
    END-PERFORM
    *> An unnamed entry block is numbered after the unnamed parameters
    *> (f(i32 %0, i32 %1) starts in block %2), and phis name it so.
    *> A named one ("entry:") gets its own label line (DEFINE-LABEL).
    MOVE 0 TO K
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        IF SPLIT-VAL(SJ)(1:1) = "%" AND SPLIT-VAL(SJ)(2:1) IS NUMERIC
            ADD 1 TO K
        END-IF
    END-PERFORM
    MOVE K TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO PR-IN
    STRING "%" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE INTO PR-IN
    PERFORM MAKE-PARA
    MOVE PARA TO BK-PARA
    PERFORM BK-FIND
    MOVE BK-I TO CUR-BLK.

END-FUNCTION.
    MOVE BODY-N TO PX-ORIG
    MOVE 0 TO PS-N
    IF PHI-N > 0
        PERFORM EXPAND-PHIS
    END-IF
    MOVE FN-COUNT TO FN-COUNT-ED
    IF V-COUNT = 0
        MOVE 1 TO V-COUNT
    END-IF
    MOVE " " TO E-LINE
    PERFORM WRITE-OUT
    MOVE SPACES TO E-LINE
    STRING "*> C function: " DELIMITED BY SIZE
           FN-NAME DELIMITED BY SPACE INTO E-LINE
    PERFORM WRITE-OUT
    MOVE "IDENTIFICATION DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE FN-NAME TO MG-IN
    PERFORM MANGLE
    MOVE SPACES TO E-LINE
    STRING "PROGRAM-ID. CFN-" DELIMITED BY SIZE
           FN-COUNT-ED DELIMITED BY SIZE
           ' AS "' DELIMITED BY SIZE
           MG-OUT DELIMITED BY SPACE
           '" RECURSIVE.' DELIMITED BY SIZE
           INTO E-LINE
    PERFORM WRITE-OUT
    MOVE "DATA DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "WORKING-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
    PERFORM WRITE-OUT
    IF FN-NOREC = "N"
        MOVE "LOCAL-STORAGE SECTION." TO E-LINE
        PERFORM WRITE-OUT
    END-IF
    MOVE "01 LS-FRAME." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "   05 FRAME-SP USAGE BINARY-DOUBLE SIGNED." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "   05 FRAME-ID USAGE BINARY-DOUBLE SIGNED." TO E-LINE
    PERFORM WRITE-OUT
    MOVE V-COUNT TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    IF FN-WIDE = "Y"
        STRING "   05 V PIC S9(38) USAGE COMP-3 OCCURS " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    ELSE
        *> VX(n) is V(n)'s eight bytes, for the narrow code (NARROW-*)
        STRING "   05 V-E OCCURS " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM WRITE-OUT
        MOVE "      10 V USAGE BINARY-DOUBLE SIGNED." TO E-LINE
        PERFORM WRITE-OUT
        MOVE "      10 VX REDEFINES V PIC X(8)." TO E-LINE
    END-IF
    PERFORM WRITE-OUT
    IF FN-HUGE = "Y"
        *> integers wider than 120 bits: 32 bytes, two's complement,
        *> little-endian, sign-extended; VHN reads one byte as a number
        MOVE "01 LS-HUGE." TO E-LINE
        PERFORM WRITE-OUT
        MOVE SPACES TO E-LINE
        STRING "   05 VH-E OCCURS " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM WRITE-OUT
        MOVE "      10 VH PIC X(32)." TO E-LINE
        PERFORM WRITE-OUT
        MOVE "      10 VHN REDEFINES VH USAGE BINARY-CHAR UNSIGNED OCCURS 32." TO E-LINE
        PERFORM WRITE-OUT
    END-IF
    MOVE "PROCEDURE DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "BB-ENTRY." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE CC-SP TO FRAME-SP." TO E-LINE
    PERFORM WRITE-OUT
    IF SJ-MODULE = "Y"
        MOVE "    ADD 1 TO CC-FRAMES." TO E-LINE
        PERFORM WRITE-OUT
        MOVE "    MOVE CC-FRAMES TO FRAME-ID." TO E-LINE
        PERFORM WRITE-OUT
    END-IF
    *> "!N..." lines need BINARY-DOUBLE slots, "!W..." lines are the
    *> general code for the same instructions (EMIT): keep one set
    *> (a lone GO TO's phi moves go just before it; stubs go last, after
    *> the last block's ret, so nothing falls into them)
    MOVE 1 TO PX-E
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > PX-ORIG
        PERFORM UNTIL PX-E > ED-N
            IF ED-LINE(PX-E) > K
                EXIT PERFORM
            END-IF
            IF ED-LINE(PX-E) = K AND ED-XS(PX-E) > 0
                PERFORM VARYING WB-K FROM ED-XS(PX-E) BY 1 UNTIL WB-K > ED-XE(PX-E)
                    PERFORM WRITE-BODY-LINE
                END-PERFORM
            END-IF
            ADD 1 TO PX-E
        END-PERFORM
        MOVE K TO WB-K
        PERFORM WRITE-BODY-LINE
    END-PERFORM
    PERFORM VARYING PX-S FROM 1 BY 1 UNTIL PX-S > PS-N
        PERFORM VARYING WB-K FROM PS-S(PX-S) BY 1 UNTIL WB-K > PS-END(PX-S)
            PERFORM WRITE-BODY-LINE
        END-PERFORM
    END-PERFORM
    IF SJ-MODULE = "Y"
        PERFORM WRITE-LJ-CHECK
    END-IF
    MOVE SPACES TO E-LINE
    STRING "END PROGRAM CFN-" DELIMITED BY SIZE
           FN-COUNT-ED DELIMITED BY SIZE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM WRITE-OUT
    MOVE "N" TO IN-FUNC
    MOVE SYM-GN TO SYM-N.

DEFINE-LABEL.
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(TOK(1) TRAILING))
    IF TOK(1)(L:1) NOT = ":"
        MOVE "unrecognised line at column 1 inside a function" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE SPACES TO PR-IN
    MOVE TOK(1)(1:L - 1) TO PR-IN
    PERFORM MAKE-PARA
    MOVE PARA TO BK-PARA
    PERFORM BK-FIND
    MOVE BK-I TO CUR-BLK
    MOVE SPACES TO E-LINE
    STRING PARA DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> PR-IN ("%9", "9", "for.body") -> PARA ("BB-9", "BB-for-body")
MAKE-PARA.
    IF PR-IN(1:1) = "%"
        MOVE PR-IN(2:) TO PR-IN
    END-IF
    INSPECT PR-IN REPLACING ALL "." BY "-"
    MOVE SPACES TO PARA
    STRING "BB-" DELIMITED BY SIZE PR-IN DELIMITED BY SPACE INTO PARA
    *> COBOL words stop at 63 characters, and LLVM's labels don't (a
    *> computed goto made ".splitsplitsplitsplitsplitsplitsplitsplitsplit
    *> split_crit_edge"). Long ones keep 30 characters plus two hashes of
    *> the whole name; a collision would be a duplicate paragraph, which
    *> cobc rejects, so it can't be silently wrong.
    MOVE 0 TO MP-L
    INSPECT PR-IN TALLYING MP-L FOR CHARACTERS BEFORE INITIAL SPACE
    IF MP-L > 56
        MOVE 7 TO MP-H1
        MOVE 11 TO MP-H2
        PERFORM VARYING MP-I FROM 1 BY 1 UNTIL MP-I > MP-L
            COMPUTE MP-H1 = FUNCTION MOD(MP-H1 * 257
                + FUNCTION ORD(PR-IN(MP-I:1)), 1000000007)
            COMPUTE MP-H2 = FUNCTION MOD(MP-H2 * 131
                + FUNCTION ORD(PR-IN(MP-I:1)), 998244353)
        END-PERFORM
        MOVE SPACES TO PARA
        STRING "BB-" DELIMITED BY SIZE PR-IN(1:30) DELIMITED BY SIZE
               "-" MP-H1 "-" MP-H2 DELIMITED BY SIZE INTO PARA
    END-IF.

*> ---------------------------------------------- phis and edges (§6j)
*> BK-PARA (a paragraph name) -> BK-I, this function's number for it
BK-FIND.
    MOVE BK-PARA TO LK-NAME
    PERFORM HASH-NAME
    IF BKH-GEN(HN-H) NOT = FN-COUNT
        MOVE FN-COUNT TO BKH-GEN(HN-H)
        MOVE 0 TO BKH-HEAD(HN-H)
    END-IF
    MOVE BKH-HEAD(HN-H) TO BK-I
    PERFORM UNTIL BK-I = 0
        IF BK-NAME(BK-I) = BK-PARA
            EXIT PERFORM
        END-IF
        MOVE BK-NEXT(BK-I) TO BK-I
    END-PERFORM
    IF BK-I = 0
        IF BK-N >= 65536
            MOVE "function with more than 65536 blocks (ROADMAP 26)" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO BK-N
        MOVE BK-N TO BK-I
        MOVE BK-PARA TO BK-NAME(BK-I)
        MOVE 0 TO BK-PHI1(BK-I) BK-PHIN(BK-I)
        MOVE BKH-HEAD(HN-H) TO BK-NEXT(BK-I)
        MOVE BK-I TO BKH-HEAD(HN-H)
    END-IF.

*> The body line just emitted (BODY-N) branches from the current block to
*> paragraph RE-PARA; RE-KIND "U" is a lone GO TO, "C" one target of several.
REC-EDGE.
    MOVE RE-PARA TO BK-PARA
    PERFORM BK-FIND
    IF ED-N >= 262144
        MOVE "function with more than 262144 branch targets (ROADMAP 26)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO ED-N
    MOVE CUR-BLK TO ED-FROM(ED-N)
    MOVE BK-I TO ED-TO(ED-N)
    MOVE BODY-N TO ED-LINE(ED-N)
    MOVE RE-KIND TO ED-KIND(ED-N)
    MOVE 0 TO ED-STUB(ED-N) ED-XS(ED-N) ED-XE(ED-N).

*> %d = phi [flags] T [ v1, %b1 ], [ v2, %b2 ], ...   Read from LN, not
*> TOK: a phi in a dispatch loop has hundreds of entries. A value can hold
*> commas and brackets of its own ({ i32 1, i32 2 }, getelementptr (...)),
*> so an entry's block is what follows its last comma at depth 1.
RECORD-PHI.
    MOVE 0 TO RP-K
    PERFORM VARYING K FROM P BY 1 UNTIL K > TOK-N OR RP-K > 0
        IF TOK(K)(1:2) = "[ "
            MOVE K TO RP-K
        END-IF
    END-PERFORM
    IF RP-K < 2 OR RP-K = P
        MOVE "a phi without incoming values" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF PHI-N >= 32768
        MOVE "function with more than 32768 phis (ROADMAP 26)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO PHI-N
    MOVE DST TO PHI-DST(PHI-N)
    *> the type is the token before the first entry
    COMPUTE RP-L = TOK-LEN(RP-K - 1)
    IF PH-AR-N + RP-L > 4194304
        MOVE "phis of one function over 4 MB of text (ROADMAP 26)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    COMPUTE PHI-TPOS(PHI-N) = PH-AR-N + 1
    MOVE RP-L TO PHI-TLEN(PHI-N)
    MOVE TOK(RP-K - 1)(1:RP-L) TO PH-AR(PH-AR-N + 1:RP-L)
    ADD RP-L TO PH-AR-N
    COMPUTE PHI-E1(PHI-N) = PE-N + 1
    MOVE 0 TO PHI-EN(PHI-N)
    IF BK-PHIN(CUR-BLK) = 0
        MOVE PHI-N TO BK-PHI1(CUR-BLK)
    END-IF
    ADD 1 TO BK-PHIN(CUR-BLK)
    MOVE 0 TO RP-D
    MOVE "N" TO RP-INQ
    PERFORM VARYING RP-I FROM TOK-POS(RP-K) BY 1 UNTIL RP-I > LN-LEN
        MOVE LN(RP-I:1) TO RP-CH
        EVALUATE TRUE
            WHEN RP-INQ = "Y"
                IF RP-CH = '"'
                    MOVE "N" TO RP-INQ
                END-IF
            WHEN RP-CH = '"'
                MOVE "Y" TO RP-INQ
            WHEN RP-CH = "[" AND RP-D = 0
                MOVE 1 TO RP-D
                COMPUTE RP-START = RP-I + 1
                MOVE 0 TO RP-COMMA
            WHEN RP-CH = "(" OR RP-CH = "[" OR RP-CH = "{" OR RP-CH = "<"
                ADD 1 TO RP-D
            WHEN RP-CH = "," AND RP-D = 1
                MOVE RP-I TO RP-COMMA
            WHEN RP-CH = "]" AND RP-D = 1
                MOVE 0 TO RP-D
                PERFORM RECORD-PHI-ENTRY
            WHEN RP-CH = ")" OR RP-CH = "]" OR RP-CH = "}" OR RP-CH = ">"
                SUBTRACT 1 FROM RP-D
        END-EVALUATE
    END-PERFORM.

*> one entry, LN(RP-START .. RP-I - 1): "value, %block" (spaces around)
RECORD-PHI-ENTRY.
    IF RP-COMMA = 0
        MOVE "a phi entry without a block" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF PE-N >= 262144
        MOVE "function with more than 262144 phi entries (ROADMAP 26)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    *> the block
    COMPUTE RP-J = RP-COMMA + 1
    PERFORM UNTIL RP-J >= RP-I OR LN(RP-J:1) NOT = SPACE
        ADD 1 TO RP-J
    END-PERFORM
    COMPUTE RP-L = RP-I - RP-J
    PERFORM UNTIL RP-L = 0 OR LN(RP-J + RP-L - 1:1) NOT = SPACE
        SUBTRACT 1 FROM RP-L
    END-PERFORM
    IF RP-L = 0
        MOVE "a phi entry without a block" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE SPACES TO PR-IN
    MOVE LN(RP-J:RP-L) TO PR-IN
    PERFORM MAKE-PARA
    MOVE PARA TO BK-PARA
    PERFORM BK-FIND
    ADD 1 TO PE-N
    ADD 1 TO PHI-EN(PHI-N)
    MOVE BK-I TO PE-PRED(PE-N)
    *> the value
    MOVE RP-START TO RP-VS
    PERFORM UNTIL RP-VS >= RP-COMMA OR LN(RP-VS:1) NOT = SPACE
        ADD 1 TO RP-VS
    END-PERFORM
    COMPUTE RP-L = RP-COMMA - RP-VS
    PERFORM UNTIL RP-L = 0 OR LN(RP-VS + RP-L - 1:1) NOT = SPACE
        SUBTRACT 1 FROM RP-L
    END-PERFORM
    IF RP-L = 0 OR RP-L > 8192
        MOVE "a phi value that is empty or longer than 8 KB" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF PH-AR-N + RP-L > 4194304
        MOVE "phis of one function over 4 MB of text (ROADMAP 26)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    COMPUTE PE-VPOS(PE-N) = PH-AR-N + 1
    MOVE RP-L TO PE-VLEN(PE-N)
    MOVE LN(RP-VS:RP-L) TO PH-AR(PH-AR-N + 1:RP-L)
    ADD RP-L TO PH-AR-N.

*> At END-FUNCTION: every edge into a block with phis gets its moves. A
*> lone GO TO gets them just before it (ED-XS..ED-XE, appended to the
*> body and written in place); a branch with several targets (IF, a
*> switch, a computed goto) is pointed at a stub paragraph PHE-n that
*> moves, then goes on. One stub per (from, to): a switch's cases can
*> share a target, and its phi then lists the block twice.
EXPAND-PHIS.
    MOVE 0 TO PS-N
    PERFORM VARYING PX-E FROM 1 BY 1 UNTIL PX-E > ED-N
        MOVE ED-TO(PX-E) TO PX-X
        IF BK-PHIN(PX-X) > 0
            IF ED-KIND(PX-E) = "U"
                COMPUTE ED-XS(PX-E) = BODY-N + 1
                PERFORM EDGE-COPIES
                MOVE BODY-N TO ED-XE(PX-E)
            ELSE
                MOVE 0 TO PX-S
                COMPUTE PX-F = PX-E - 1
                PERFORM UNTIL PX-F < 1 OR PX-S > 0
                    IF ED-FROM(PX-F) NOT = ED-FROM(PX-E)
                        EXIT PERFORM
                    END-IF
                    IF ED-TO(PX-F) = PX-X AND ED-STUB(PX-F) > 0
                        MOVE ED-STUB(PX-F) TO PX-S
                    END-IF
                    SUBTRACT 1 FROM PX-F
                END-PERFORM
                IF PX-S = 0
                    IF PS-N >= 65536
                        MOVE "function with more than 65536 phi stubs (ROADMAP 26)" TO FATAL-MSG
                        PERFORM FATAL
                    END-IF
                    ADD 1 TO PS-N
                    MOVE PS-N TO PX-S
                    COMPUTE PS-S(PS-N) = BODY-N + 1
                    MOVE PX-S TO NUM-VAL
                    PERFORM ED-NUM
                    MOVE SPACES TO E-LINE
                    STRING "PHE-" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           "." DELIMITED BY SIZE INTO E-LINE
                    PERFORM EMIT
                    PERFORM EDGE-COPIES
                    MOVE SPACES TO E-LINE
                    STRING "    GO TO " DELIMITED BY SIZE BK-NAME(PX-X) DELIMITED BY SPACE
                           "." DELIMITED BY SIZE INTO E-LINE
                    PERFORM EMIT
                    MOVE BODY-N TO PS-END(PX-S)
                END-IF
                MOVE PX-S TO ED-STUB(PX-E)
                PERFORM RETARGET-LINE
            END-IF
        END-IF
    END-PERFORM.

*> The moves for edge PX-E (block ED-FROM -> block PX-X). A block's phis
*> all take their values at once: a source that is another phi of this
*> block (a, b = b, a) is copied to a temporary first ("%d~p": no LLVM
*> name has a "~"); the others can't be disturbed by the moves, and go
*> straight to their phi.
EDGE-COPIES.
    MOVE ED-FROM(PX-E) TO PX-P
    MOVE BK-PHIN(PX-X) TO PX-N
    IF PX-N > 8192
        MOVE "a block with more than 8192 phis (ROADMAP 26)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE "N" TO PX-CONFLICT
    PERFORM VARYING PX-K FROM 1 BY 1 UNTIL PX-K > PX-N
        COMPUTE PX-I = BK-PHI1(PX-X) + PX-K - 1
        MOVE 0 TO PX-ENT(PX-K)
        COMPUTE PX-HI = PHI-E1(PX-I) + PHI-EN(PX-I) - 1
        PERFORM VARYING PX-J FROM PHI-E1(PX-I) BY 1 UNTIL PX-J > PX-HI
            IF PE-PRED(PX-J) = PX-P
                MOVE PX-J TO PX-ENT(PX-K)
                EXIT PERFORM
            END-IF
        END-PERFORM
        IF PX-ENT(PX-K) = 0
            MOVE SPACES TO FATAL-MSG
            STRING "a phi in " DELIMITED BY SIZE BK-NAME(PX-X) DELIMITED BY SPACE
                   " has no value for the edge from " DELIMITED BY SIZE
                   BK-NAME(PX-P) DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
        END-IF
        *> the source's name, as FIND-LOCAL would store it
        MOVE SPACES TO PX-SN(PX-K)
        MOVE "N" TO PX-T(PX-K)
        MOVE PX-ENT(PX-K) TO PX-J
        IF PH-AR(PE-VPOS(PX-J):1) = "%"
            MOVE SPACES TO SN-BUF
            MOVE PH-AR(PE-VPOS(PX-J):PE-VLEN(PX-J)) TO SN-BUF
            IF PE-VLEN(PX-J) <= 121
                MOVE SN-BUF(1:128) TO PX-SN(PX-K)
            ELSE
                PERFORM SHORTEN-SN
                MOVE LK-NAME(1:128) TO PX-SN(PX-K)
            END-IF
            *> another phi of this block?
            PERFORM VARYING PX-J FROM 1 BY 1 UNTIL PX-J > PX-N
                IF PX-J NOT = PX-K
                   AND PX-SN(PX-K) = PHI-DST(BK-PHI1(PX-X) + PX-J - 1)
                    MOVE "Y" TO PX-T(PX-K) PX-CONFLICT
                    EXIT PERFORM
                END-IF
            END-PERFORM
        END-IF
    END-PERFORM
    IF PX-CONFLICT = "Y"
        PERFORM VARYING PX-K FROM 1 BY 1 UNTIL PX-K > PX-N
            IF PX-T(PX-K) = "Y"
                COMPUTE PX-I = BK-PHI1(PX-X) + PX-K - 1
                MOVE PX-ENT(PX-K) TO PX-J
                MOVE SPACES TO PC-TY PC-SRC PC-DST
                MOVE PH-AR(PHI-TPOS(PX-I):PHI-TLEN(PX-I)) TO PC-TY
                MOVE PH-AR(PE-VPOS(PX-J):PE-VLEN(PX-J)) TO PC-SRC
                STRING PHI-DST(PX-I) DELIMITED BY SPACE "~p" DELIMITED BY SIZE
                       INTO PC-DST
                PERFORM EMIT-PHI-COPY
            END-IF
        END-PERFORM
    END-IF
    PERFORM VARYING PX-K FROM 1 BY 1 UNTIL PX-K > PX-N
        COMPUTE PX-I = BK-PHI1(PX-X) + PX-K - 1
        MOVE PX-ENT(PX-K) TO PX-J
        MOVE SPACES TO PC-TY PC-SRC PC-DST
        MOVE PH-AR(PHI-TPOS(PX-I):PHI-TLEN(PX-I)) TO PC-TY
        MOVE PHI-DST(PX-I) TO PC-DST
        IF PX-T(PX-K) = "Y"
            STRING PHI-DST(PX-I) DELIMITED BY SPACE "~p" DELIMITED BY SIZE
                   INTO PC-SRC
            PERFORM EMIT-PHI-COPY
        ELSE
            *> (%a = phi [ %a, %loop ] is already there)
            IF PX-SN(PX-K) NOT = PHI-DST(PX-I)
                MOVE PH-AR(PE-VPOS(PX-J):PE-VLEN(PX-J)) TO PC-SRC
                PERFORM EMIT-PHI-COPY
            END-IF
        END-IF
    END-PERFORM.

*> PC-DST = freeze PC-TY PC-SRC, by the instruction emitters: scalars,
*> floats, huge integers and aggregates (leaf by leaf) alike. An undef
*> or poison source needs no move at all.
EMIT-PHI-COPY.
    IF PC-SRC = "undef" OR PC-SRC = "poison"
        EXIT PARAGRAPH
    END-IF
    MOVE "freeze" TO OP
    MOVE 2 TO AN
    MOVE PC-TY TO A(1)
    MOVE PC-SRC TO A(2)
    MOVE PC-DST TO DST
    IF DST(122:1) NOT = SPACE
        MOVE DST TO SN-BUF
        PERFORM SHORTEN-SN
        MOVE LK-NAME TO DST
    END-IF
    MOVE DST TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO DX
    MOVE PC-TY TO FCTX
    PERFORM HUGE-DISPATCH
    IF HG-DONE = "Y"
        EXIT PARAGRAPH
    END-IF
    IF A(1)(1:1) = "{" OR A(1)(1:1) = "%" OR A(1)(1:1) = "[" OR A(1)(1:2) = "<{"
       OR (A(1)(1:1) = "<" AND A(1)(2:1) IS NUMERIC)
        PERFORM DO-AGG-FREEZE
    ELSE
        MOVE PC-TY TO FCTX
        MOVE A(2) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE OPX TO M1
        PERFORM EMIT-MOVE-M1-DX
    END-IF.

*> Body line ED-LINE(PX-E) names BK-NAME(PX-X) as a target: name stub
*> PHE-<PX-S> instead (whole words only: BB-1 is not BB-12).
RETARGET-LINE.
    MOVE BODY-LINE(ED-LINE(PX-E)) TO PX-LINE
    MOVE PX-S TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO PX-NEW
    STRING "PHE-" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE INTO PX-NEW
    MOVE 0 TO PX-OL PX-NL
    INSPECT BK-NAME(PX-X) TALLYING PX-OL FOR CHARACTERS BEFORE INITIAL SPACE
    INSPECT PX-NEW TALLYING PX-NL FOR CHARACTERS BEFORE INITIAL SPACE
    MOVE SPACES TO E-LINE
    MOVE 0 TO PX-O
    MOVE 1 TO RP-I
    PERFORM UNTIL RP-I > 256 OR PX-O >= 256
        MOVE "N" TO RP-INQ
        IF RP-I + PX-OL - 1 <= 256
            IF PX-LINE(RP-I:PX-OL) = BK-NAME(PX-X)(1:PX-OL)
                MOVE "Y" TO RP-INQ
                IF RP-I > 1
                    IF PX-LINE(RP-I - 1:1) NOT = SPACE
                        MOVE "N" TO RP-INQ
                    END-IF
                END-IF
                IF RP-I + PX-OL <= 256
                    IF PX-LINE(RP-I + PX-OL:1) NOT = SPACE
                       AND PX-LINE(RP-I + PX-OL:1) NOT = "."
                        MOVE "N" TO RP-INQ
                    END-IF
                END-IF
            END-IF
        END-IF
        IF RP-INQ = "Y"
            IF PX-O + PX-NL > 256
                MOVE "a branch line too long for its phi stub (ROADMAP 26)" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE PX-NEW(1:PX-NL) TO E-LINE(PX-O + 1:PX-NL)
            ADD PX-NL TO PX-O
            ADD PX-OL TO RP-I
        ELSE
            ADD 1 TO PX-O
            MOVE PX-LINE(RP-I:1) TO E-LINE(PX-O:1)
            ADD 1 TO RP-I
        END-IF
    END-PERFORM
    MOVE E-LINE TO BODY-LINE(ED-LINE(PX-E)).

*> body line WB-K, keeping one of each "!N"/"!W" pair (see END-FUNCTION)
WRITE-BODY-LINE.
    IF BODY-LINE(WB-K)(1:1) = "!"
        IF (BODY-LINE(WB-K)(2:1) = "N" AND FN-WIDE = "N")
           OR (BODY-LINE(WB-K)(2:1) = "W" AND FN-WIDE = "Y")
            MOVE BODY-LINE(WB-K)(3:) TO E-LINE
            PERFORM WRITE-OUT
        END-IF
    ELSE
        MOVE BODY-LINE(WB-K) TO E-LINE
        PERFORM WRITE-OUT
    END-IF.

*> =====================================================================
*> Instructions
*> =====================================================================
TRANSLATE-INSTR.
    MOVE "double" TO FCTX
    MOVE "N" TO INS-NSW
    IF TOK-N >= 2 AND TOK(2) = "="
        IF TOK-LEN(1) <= 121
            MOVE TOK(1) TO DST
        ELSE
            MOVE TOK(1) TO SN-BUF
            PERFORM SHORTEN-SN
            MOVE LK-NAME TO DST
        END-IF
        MOVE 3 TO P
    ELSE
        MOVE SPACES TO DST
        MOVE 1 TO P
    END-IF
    MOVE TOK(P) TO OP
    ADD 1 TO P
    IF OP = "tail" OR OP = "musttail" OR OP = "notail"
        MOVE TOK(P) TO OP
        ADD 1 TO P
    END-IF
    IF AP-ACTIVE = "Y" AND OP NOT = "alloca"
        PERFORM END-ALLOCA-PROLOGUE
    END-IF
    *> a phi is recorded, and becomes moves on the edges into this block
    *> at END-FUNCTION (EXPAND-PHIS)
    IF OP = "phi"
        PERFORM RECORD-PHI
        EXIT PARAGRAPH
    END-IF
    MOVE 0 TO AN
    *> tokens past the 64th, or longer than TOK's 8 KB, would be lost
    *> silently (an indirectbr's target list once was: ROADMAP 23)
    IF TOK-OVER = "Y"
        MOVE "instruction with more than 64 operands" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM VARYING K FROM P BY 1 UNTIL K > TOK-N
        IF TOK-LEN(K) > 8192 AND OP NOT = "indirectbr"
            MOVE "operand longer than 8 KB" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        EVALUATE TOK(K)
            WHEN "nsw"
                MOVE "Y" TO INS-NSW
            WHEN "nuw" WHEN "exact" WHEN "inbounds"
            WHEN "disjoint" WHEN "nneg" WHEN "volatile" WHEN "samesign"
            WHEN "noundef" WHEN "signext" WHEN "zeroext" WHEN "nonnull"
            WHEN "fast" WHEN "nnan" WHEN "ninf" WHEN "nsz" WHEN "arcp"
            WHEN "contract" WHEN "afn" WHEN "reassoc" WHEN "noalias"
            WHEN "weak"
            *> calling conventions: there is only one here. (A static function
            *> is fastcc, and "call fastcc <16 x i8> @f" once read the return
            *> type as "fastcc": torture pr94524-2.)
            WHEN "fastcc" WHEN "coldcc" WHEN "ccc" WHEN "tailcc"
            *> atomics: one thread, so "atomic" is just a load or store
            WHEN "atomic" WHEN "unordered" WHEN "monotonic" WHEN "acquire"
            WHEN "release" WHEN "acq_rel" WHEN "seq_cst"
                CONTINUE
            WHEN OTHER
                IF TOK(K)(1:10) NOT = "syncscope("
                    ADD 1 TO AN
                    MOVE TOK(K) TO A(AN)
                    MOVE K TO A-K(AN)
                END-IF
        END-EVALUATE
    END-PERFORM
    IF DST NOT = SPACES
        MOVE DST TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE OPX TO DX
    END-IF
    *> a vector reinterpreted: through memory (before HUGE-DISPATCH, which
    *> would take <4 x i32> to i128 for a huge-integer bitcast)
    IF OP = "bitcast" AND AN >= 4
        IF (A(1)(1:1) = "<" AND A(1)(2:1) IS NUMERIC)
           OR (A(4)(1:1) = "<" AND A(4)(2:1) IS NUMERIC)
            PERFORM DO-VEC-BITCAST
            EXIT PARAGRAPH
        END-IF
    END-IF
    *> integers wider than 120 bits go to their own handlers
    PERFORM HUGE-DISPATCH
    IF HG-DONE = "Y"
        EXIT PARAGRAPH
    END-IF
    EVALUATE OP
        WHEN "add" WHEN "sub" WHEN "mul" WHEN "shl"
        WHEN "sdiv" WHEN "udiv" WHEN "srem" WHEN "urem"
        WHEN "ashr" WHEN "lshr"
            PERFORM DO-BINOP
        WHEN "and" WHEN "or" WHEN "xor"
            PERFORM DO-BITOP
        WHEN "icmp"
            PERFORM DO-ICMP
        WHEN "select"
          IF A(3)(1:1) = "{" OR A(3)(1:1) = "%" OR A(3)(1:1) = "[" OR A(3)(1:2) = "<{"
             OR (A(3)(1:1) = "<" AND A(3)(2:1) IS NUMERIC)
            PERFORM DO-AGG-SELECT
          ELSE
            PERFORM DO-SELECT
          END-IF
        WHEN "zext" WHEN "sext" WHEN "trunc"
        WHEN "bitcast" WHEN "ptrtoint" WHEN "inttoptr" WHEN "addrspacecast"
            PERFORM DO-CAST
        WHEN "cmpxchg"
            PERFORM DO-CMPXCHG
        WHEN "extractvalue"
            PERFORM DO-EXTRACTVALUE
        WHEN "insertvalue"
            PERFORM DO-INSERTVALUE
        WHEN "extractelement"
            PERFORM DO-EXTRACTELEMENT
        WHEN "insertelement"
            PERFORM DO-INSERTELEMENT
        WHEN "fence"
            *> one thread, one CPU, one COBOL runtime: nothing to order
            CONTINUE
        WHEN "freeze"
          IF A(1)(1:1) = "{" OR A(1)(1:1) = "%" OR A(1)(1:1) = "[" OR A(1)(1:2) = "<{"
             OR (A(1)(1:1) = "<" AND A(1)(2:1) IS NUMERIC)
            PERFORM DO-AGG-FREEZE
          ELSE
            MOVE A(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO M1
            PERFORM EMIT-MOVE-M1-DX
          END-IF
        WHEN "alloca"
            PERFORM DO-ALLOCA
        WHEN "load"
            PERFORM DO-LOAD
        WHEN "store"
            PERFORM DO-STORE
        WHEN "getelementptr"
            PERFORM DO-GEP
        WHEN "call"
            PERFORM DO-CALL
        WHEN "br"
            PERFORM DO-BR
        WHEN "switch"
            PERFORM DO-SWITCH
        WHEN "indirectbr"
            PERFORM DO-INDIRECTBR
        WHEN "ret"
            PERFORM DO-RET
        WHEN "unreachable"
            MOVE '    DISPLAY "cobolc: reached unreachable" UPON SYSERR.'
                TO E-LINE
            PERFORM EMIT
            MOVE "    MOVE 134 TO RETURN-CODE." TO E-LINE
            PERFORM EMIT
            MOVE "    STOP RUN." TO E-LINE
            PERFORM EMIT
        WHEN "fadd" WHEN "fsub" WHEN "fmul" WHEN "fdiv" WHEN "frem"
            PERFORM DO-FBINOP
        WHEN "fneg"
            PERFORM DO-FNEG
        WHEN "fcmp"
            PERFORM DO-FCMP
        WHEN "sitofp" WHEN "uitofp" WHEN "fptosi" WHEN "fptoui"
        WHEN "fpext" WHEN "fptrunc"
            PERFORM DO-FCAST
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported instruction: " DELIMITED BY SIZE
                   OP DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> X2 (a shift amount) -> P2-TXT, the COBOL for 2^X2. cobc constant-folds
*> `2 ** <literal>` in a signed 64-bit integer: 2 ** 63 is -2^63 and
*> 2 ** 64 is 0 (measured), so `x >> 63` was wrong. A literal amount
*> becomes the exact number from the doubling table; a variable one stays
*> `(2 ** v)`, which cobc evaluates exactly.
SHIFT-POWER.
    MOVE SPACES TO P2-TXT
    IF X2(1:1) IS NUMERIC AND FUNCTION TEST-NUMVAL(X2) = 0
        COMPUTE P2-K = FUNCTION NUMVAL(X2)
        IF P2-K >= 0 AND P2-K <= 126
            MOVE TP2(P2-K + 1) TO P2-ED
            STRING "(" DELIMITED BY SIZE FUNCTION TRIM(P2-ED) DELIMITED BY SIZE
                   ")" DELIMITED BY SIZE INTO P2-TXT
            EXIT PARAGRAPH
        END-IF
    END-IF
    *> a variable amount, which the shift guard has put in [0, w): for
    *> w <= 32, look the power up (CC-P2 in the ABI) instead of "2 ** n"
    IF TW <= 32 AND X2(1:2) = "V("
        STRING "CC-P2(" DELIMITED BY SIZE X2 DELIMITED BY SPACE " + 1)" DELIMITED BY SIZE
               INTO P2-TXT
    ELSE
        STRING "(2 ** " DELIMITED BY SIZE X2 DELIMITED BY SPACE ")" DELIMITED BY SIZE
               INTO P2-TXT
    END-IF.

*> TW, X2 -> P2Q-TXT: 2^(TW - X2), exact for a literal X2, else an
*> expression with a variable exponent (which cobc evaluates exactly).
SHIFT-COPOWER.
    MOVE SPACES TO P2Q-TXT
    IF X2(1:1) IS NUMERIC AND FUNCTION TEST-NUMVAL(X2) = 0
        COMPUTE P2-K = TW - FUNCTION NUMVAL(X2)
        IF P2-K >= 0 AND P2-K <= 126
            MOVE TP2(P2-K + 1) TO P2-ED
            STRING "(" DELIMITED BY SIZE FUNCTION TRIM(P2-ED) DELIMITED BY SIZE
                   ")" DELIMITED BY SIZE INTO P2Q-TXT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE TW TO NUM-VAL
    PERFORM ED-NUM
    STRING "(2 ** (" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE " - "
           DELIMITED BY SIZE X2 DELIMITED BY SPACE "))" DELIMITED BY SIZE
           INTO P2Q-TXT.

*> IW-TY -> IW = "Y" if it's an integer type wider than 64 bits (whose
*> values travel in CC-WARG/CC-WRET). Pure text: clobbers nothing else.
IS-WIDE-TY.
    MOVE "N" TO IW
    IF IW-TY(1:1) = "i" AND FUNCTION TEST-NUMVAL(IW-TY(2:)) = 0
        IF FUNCTION NUMVAL(IW-TY(2:)) > 64
            MOVE "Y" TO IW
        END-IF
    END-IF.

*> --------------------------------------------------- integer binops
*> A(1)=type A(2)=lhs A(3)=rhs.  Result -> TBIG -> wrapped into DX.
*> A shift by a *variable* amount that is >= the width (or negative) is
*> poison in LLVM, and clang computes such shifts speculatively (Lua's
*> luaV_shiftl: "y >= 64 ? 0 : x << y" becomes a shl and a select). COBOL
*> would really compute x * 2^y and overflow, or spend forever on 2^huge,
*> so out-of-range amounts give 0 and skip the arithmetic.
DO-BINOP.
    MOVE "N" TO SH-GUARD
    IF OP = "shl" OR OP = "lshr" OR OP = "ashr"
        MOVE A(3) TO OPND
        PERFORM RESOLVE-OPERAND
        IF NOT (OPE(1:1) IS NUMERIC AND FUNCTION TEST-NUMVAL(OPE) = 0)
            MOVE OPE TO SH-AMT
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            MOVE TW TO NUM-VAL
            PERFORM ED-NUM
            ADD 1 TO SH-SEQ
            MOVE "Y" TO SH-GUARD
            MOVE SPACES TO E-LINE
            STRING "    IF " DELIMITED BY SIZE SH-AMT DELIMITED BY SPACE
                   " < 0 OR " DELIMITED BY SIZE SH-AMT DELIMITED BY SPACE
                   " >= " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   " MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   INTO E-LINE
            PERFORM EMIT
            MOVE SH-SEQ TO NUM-VAL
            PERFORM ED-NUM
            MOVE NUM-TXT TO SH-SEQ-TXT
            MOVE SPACES TO E-LINE
            STRING "        GO TO SH-" DELIMITED BY SIZE SH-SEQ-TXT DELIMITED BY SPACE
                   " END-IF." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        END-IF
    END-IF
    PERFORM DO-BINOP-BODY
    IF SH-GUARD = "Y"
        MOVE SPACES TO E-LINE
        STRING "SH-" DELIMITED BY SIZE SH-SEQ-TXT DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

DO-BINOP-BODY.
    MOVE A(1) TO TY
    PERFORM TYPE-WIDTH
    *> shifts of wide integers (i65..i120, clang's bitfield containers)
    *> work in 38 digits: lshr/ashr divide, and shl reduces first (below).
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE OPX TO NA-A
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X2
    MOVE OPX TO NA-B
    PERFORM SHIFT-POWER
    IF FN-WIDE = "N" AND (OP = "lshr" OR OP = "ashr" OR OP = "shl")
       AND (TW = 16 OR TW = 32 OR TW = 64)
       AND X2(1:1) IS NUMERIC AND FUNCTION TEST-NUMVAL(X2) = 0
        COMPUTE BS-K = FUNCTION NUMVAL(X2)
        IF BS-K > 0 AND BS-K < TW AND FUNCTION MOD(BS-K, 8) = 0
            PERFORM EMIT-BYTE-SHIFT
            EXIT PARAGRAPH
        END-IF
    END-IF
    *> narrow: native C arithmetic where GnuCOBOL has any (EMIT-NATIVE-ARITH),
    *> then the general COMPUTE for the same instruction
    PERFORM NATIVE-PLAN
    PERFORM NARROW-START
    IF NV-ON = "Y"
        PERFORM EMIT-NATIVE-ARITH
    END-IF
    PERFORM NARROW-ELSE
    PERFORM DO-BINOP-GENERAL
    PERFORM NARROW-END.

DO-BINOP-GENERAL.
    MOVE SPACES TO EXPR
    MOVE 1 TO EXPR-PTR
    EVALUATE OP
        WHEN "add"
            STRING X1 DELIMITED BY SPACE " + " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE INTO EXPR WITH POINTER EXPR-PTR
        WHEN "sub"
            STRING X1 DELIMITED BY SPACE " - " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE INTO EXPR WITH POINTER EXPR-PTR
        WHEN "mul"
            STRING X1 DELIMITED BY SPACE " * " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE INTO EXPR WITH POINTER EXPR-PTR
        WHEN "shl"
            IF TW > 64
                *> a * 2^k can pass 38 digits for a wide a; (a mod 2^(w-k))
                *> * 2^k is the same number mod 2^w and never exceeds 2^w.
                *> 2^(w-k) is computed HERE for a literal k: cobc would fold
                *> "2^w / 2^k" (two literals) in 64-bit ints, and overflow.
                PERFORM SHIFT-COPOWER
                STRING "FUNCTION MOD(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                       ", " DELIMITED BY SIZE P2Q-TXT DELIMITED BY "  "
                       ") * " DELIMITED BY SIZE P2-TXT DELIMITED BY "  "
                       INTO EXPR WITH POINTER EXPR-PTR
            ELSE
                STRING X1 DELIMITED BY SPACE " * " DELIMITED BY SIZE
                       P2-TXT DELIMITED BY "  "
                       INTO EXPR WITH POINTER EXPR-PTR
            END-IF
        WHEN "sdiv"
            STRING "FUNCTION INTEGER-PART(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE " / " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE ")" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
        WHEN "srem"
            STRING "FUNCTION REM(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE ")" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
        WHEN "udiv"
            STRING "FUNCTION INTEGER-PART(FUNCTION MOD(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   FULL-TXT DELIMITED BY SPACE
                   ") / FUNCTION MOD(" DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   FULL-TXT DELIMITED BY SPACE "))" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
        WHEN "urem"
            STRING "FUNCTION MOD(FUNCTION MOD(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   FULL-TXT DELIMITED BY SPACE
                   "), FUNCTION MOD(" DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   FULL-TXT DELIMITED BY SPACE "))" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
        WHEN "ashr"
            *> FUNCTION INTEGER is floor(), which is exactly what an
            *> arithmetic right shift of a negative number does.
            STRING "FUNCTION INTEGER(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE " / " DELIMITED BY SIZE
                   P2-TXT DELIMITED BY "  " ")" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
        WHEN "lshr"
            STRING "FUNCTION INTEGER(FUNCTION MOD(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   FULL-TXT DELIMITED BY SPACE
                   ") / " DELIMITED BY SIZE
                   P2-TXT DELIMITED BY "  " ")" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
    END-EVALUATE
    *> fast paths (milestone 18), for add/sub/mul/shl:
    *>  - nsw: signed overflow is undefined behavior, so no wrap at all.
    *>  - i8/i16/i32: the exact result fits in 64 bits (|a|,|b| < 2^31, so
    *>    even a product is < 2^62); wrap by taking its low bytes, which is
    *>    what two's complement *means*. (Little-endian punning, like loads.)
    IF OP = "add" OR OP = "sub" OR OP = "mul" OR OP = "shl"
        EVALUATE TRUE
            WHEN INS-NSW = "Y" AND TW > 1 AND TW <= 64
                MOVE SPACES TO E-LINE
                STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       " = " DELIMITED BY SIZE EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
                       "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                EXIT PARAGRAPH
            WHEN TW = 8 OR TW = 16 OR TW = 32
                MOVE SPACES TO E-LINE
                STRING "    COMPUTE T64 = " DELIMITED BY SIZE
                       EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
                       "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE TW TO LOWB-W
                PERFORM EMIT-LOW-BYTES-T64
                EXIT PARAGRAPH
        END-EVALUATE
    END-IF
    MOVE SPACES TO E-LINE
    IF TW > 60
        *> a 38-digit TBIG can overflow on i64*i64-ish products of wide
        *> types: never silently
        STRING "    COMPUTE TBIG = " DELIMITED BY SIZE
               EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        PERFORM EMIT-SIZE-ERROR
    ELSE
        STRING "    COMPUTE TBIG = " DELIMITED BY SIZE
               EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    PERFORM EMIT-WRAP-TBIG.

*> DX = TBIG wrapped into the signed range of width TW.
*> A shift by a whole number of bytes, done with bytes. The value is
*> sign-extended into T64 (little-endian), and the bytes move:
*>   ashr: high bytes down, sign-filled  (floor, as two's complement does)
*>   lshr: high bytes of the w-bit value down, zero-filled
*>   shl:  low bytes up, zero-filled, then the low w bits read as signed
*> No COMPUTE, so no GMP: DOOM's fixed point is mostly >> 16.
EMIT-BYTE-SHIFT.
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    COMPUTE BS-KB = BS-K / 8
    COMPUTE BS-NB = TW / 8
    *> narrow: straight from the source slot's bytes to the result's
    IF OPX(1:2) = "V(" AND DX(1:2) = "V("
        MOVE "Y" TO NV-WANT
    ELSE
        MOVE "N" TO NV-WANT
    END-IF
    PERFORM NARROW-START
    IF NV-ON = "Y"
        PERFORM EMIT-BYTE-SHIFT-N
    END-IF
    PERFORM NARROW-ELSE
    PERFORM EMIT-BYTE-SHIFT-W
    PERFORM NARROW-END.

*>   lshr: the high bytes down into a zeroed slot (the result is < 2^(w-8))
*>   ashr: all 8 sign-extended bytes down, the top ones filled with the sign
*>   shl:  the low bytes up over zeros, then sign-filled from byte w/8
EMIT-BYTE-SHIFT-N.
    MOVE OPX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO SF-VX
    MOVE DX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO VXD
    MOVE SF-VX TO VXS
    IF OP = "ashr"
        COMPUTE BS-LEN = 8 - BS-KB
    ELSE
        COMPUTE BS-LEN = BS-NB - BS-KB
    END-IF
    MOVE BS-LEN TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO BS-LEN-TXT
    COMPUTE NUM-VAL = BS-KB + 1
    PERFORM ED-NUM
    MOVE NUM-TXT TO SF-REST-TXT
    MOVE BS-KB TO NUM-VAL
    PERFORM ED-NUM
    EVALUATE OP
        WHEN "lshr"
            MOVE SPACES TO E-LINE
            STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE SF-REST-TXT DELIMITED BY SPACE
                   ":" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
                   ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN "ashr"
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE SF-REST-TXT DELIMITED BY SPACE
                   ":" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
                   ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            COMPUTE NUM-VAL = BS-LEN + 1
            PERFORM ED-NUM
            MOVE NUM-TXT TO SF-TXT
            MOVE BS-KB TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    IF " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   ' < 0 MOVE ALL X"FF" TO ' DELIMITED BY SIZE VXD DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                   ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")" DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "        ELSE MOVE LOW-VALUES TO " DELIMITED BY SIZE
                   VXD DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                   ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ") END-IF." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN OTHER
            MOVE SPACES TO E-LINE
            STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
                   ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE SF-REST-TXT DELIMITED BY SPACE
                   ":" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            IF TW < 64
                MOVE VXD TO SF-VX
                MOVE BS-NB TO SF-NB
                PERFORM EMIT-SIGN-FILL
            END-IF
    END-EVALUATE.

EMIT-BYTE-SHIFT-W.
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
           " TO T64." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    COMPUTE BS-KB = BS-K / 8
    COMPUTE BS-NB = TW / 8
    IF OP = "ashr"
        MOVE "    IF T64 < 0 MOVE ALL X""FF"" TO T64XB ELSE MOVE LOW-VALUES TO T64XB END-IF." TO E-LINE
    ELSE
        MOVE "    MOVE LOW-VALUES TO T64XB." TO E-LINE
    END-IF
    PERFORM EMIT
    *> ashr works on all 8 sign-extended bytes; lshr and shl on the w-bit value's
    IF OP = "ashr"
        COMPUTE BS-LEN = 8 - BS-KB
    ELSE
        COMPUTE BS-LEN = BS-NB - BS-KB
    END-IF
    MOVE BS-LEN TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO BS-LEN-TXT
    COMPUTE NUM-VAL = BS-KB + 1
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    IF OP = "shl"
        STRING "    MOVE T64B(1:" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
               ") TO T64XB(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ":" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
    ELSE
        STRING "    MOVE T64B(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ":" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
               ") TO T64XB(1:" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT
    IF OP = "shl" AND TW < 64
        MOVE "    MOVE T64X TO T64." TO E-LINE
        PERFORM EMIT
        MOVE TW TO LOWB-W
        PERFORM EMIT-LOW-BYTES-T64
    ELSE
        MOVE SPACES TO E-LINE
        STRING "    MOVE T64X TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

*> DX = the low LOWB-W (8/16/32) bits of T64, as a signed number
EMIT-LOW-BYTES-T64.
    IF DX(1:2) = "V("
        MOVE "Y" TO NV-WANT
    ELSE
        MOVE "N" TO NV-WANT
    END-IF
    PERFORM NARROW-START
    IF NV-ON = "Y"
        MOVE DX TO MS-SRC
        PERFORM MAKE-VX
        COMPUTE SF-NB = LOWB-W / 8
        MOVE SF-NB TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE T64B(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ") TO " DELIMITED BY SIZE VXS DELIMITED BY SPACE
               "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE VXS TO SF-VX
        PERFORM EMIT-SIGN-FILL
    END-IF
    PERFORM NARROW-ELSE
    PERFORM EMIT-LOW-BYTES-T64-W
    PERFORM NARROW-END.

EMIT-LOW-BYTES-T64-W.
    EVALUATE LOWB-W
        WHEN 8  MOVE "    MOVE T64B(1:1) TO T8B." TO E-LINE
        WHEN 16 MOVE "    MOVE T64B(1:2) TO T16B." TO E-LINE
        WHEN 32 MOVE "    MOVE T64B(1:4) TO T32B." TO E-LINE
    END-EVALUATE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    EVALUATE LOWB-W
        WHEN 8  STRING "    MOVE T8 TO " DELIMITED BY SIZE
                    DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
        WHEN 16 STRING "    MOVE T16 TO " DELIMITED BY SIZE
                    DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
        WHEN 32 STRING "    MOVE T32 TO " DELIMITED BY SIZE
                    DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
    END-EVALUATE
    PERFORM EMIT.

EMIT-WRAP-TBIG.
    MOVE SPACES TO E-LINE
    IF TW = 1
        STRING "    COMPUTE " DELIMITED BY SIZE
               DX DELIMITED BY SPACE
               " = FUNCTION MOD(TBIG, 2)." DELIMITED BY SIZE
               INTO E-LINE
    ELSE
        STRING "    COMPUTE " DELIMITED BY SIZE
               DX DELIMITED BY SPACE
               " = FUNCTION MOD(TBIG + " DELIMITED BY SIZE
               HALF-TXT DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ") - " DELIMITED BY SIZE
               HALF-TXT DELIMITED BY SPACE "." DELIMITED BY SIZE
               INTO E-LINE
    END-IF
    PERFORM EMIT.

*> ------------------------------------------------------- narrow code
*> In a function whose slots are BINARY-DOUBLE (FN-WIDE = "N"), V(n) has a
*> byte view, VX(n). cobc compiles a MOVE between alphanumeric items, or
*> between binary items of the same size, to memcpy, but a MOVE between
*> binary items of different sizes, or of a literal into one, to
*> cob_move: a general conversion routine, and 22% of DOOM's frame time
*> (every i32 load went T32 -> V). Narrow code moves bytes instead.
*> FN-WIDE can still turn "Y" further down the function (an i128 at the
*> end), so a narrow sequence is always followed by the general one for
*> the same instruction: NARROW-START, NARROW-ELSE and NARROW-END tag
*> them, and END-FUNCTION keeps one. They don't nest.
*> The caller sets NV-WANT ("Y": a narrow variant makes sense here) and
*> always performs all three. Nested inside another pair (a helper called
*> while emitting a variant), a pair emits only the general code, which
*> is right in either variant.
NARROW-START.
    ADD 1 TO NV-DEPTH
    IF NV-DEPTH = 1 AND FN-WIDE = "N" AND NV-WANT = "Y"
        MOVE "Y" TO NV-ON
        MOVE "N" TO EMIT-TAG
    ELSE
        MOVE "N" TO NV-ON
    END-IF
    MOVE "N" TO NV-WANT.

NARROW-ELSE.
    IF NV-DEPTH = 1 AND EMIT-TAG = "N"
        MOVE "W" TO EMIT-TAG
    END-IF
    MOVE "N" TO NV-ON.

NARROW-END.
    SUBTRACT 1 FROM NV-DEPTH
    IF NV-DEPTH = 0
        MOVE SPACE TO EMIT-TAG
    END-IF
    MOVE "N" TO NV-ON.

*> MS-SRC "V(12)" -> VXS "VX(12)" (spaces if MS-SRC is not a slot)
MAKE-VX.
    MOVE SPACES TO VXS
    IF MS-SRC(1:2) = "V("
        STRING "VX" DELIMITED BY SIZE MS-SRC(2:) DELIMITED BY SPACE
               INTO VXS
    END-IF.

*> SF-VX (a slot's bytes, "VX(12)") already holds a SF-NB-byte value in
*> its low bytes: sign-extend it to 8, by its top byte. The compare of one
*> byte with X"80" is a C comparison, and the fill a memset.
EMIT-SIGN-FILL.
    MOVE SF-NB TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO SF-TXT
    COMPUTE NUM-VAL = SF-NB + 1
    PERFORM ED-NUM
    MOVE NUM-TXT TO SF-REST-TXT
    COMPUTE NUM-VAL = 8 - SF-NB
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE SF-VX DELIMITED BY SPACE
           "(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
           ':1) >= X"80" MOVE ALL X"FF" TO ' DELIMITED BY SIZE
           SF-VX DELIMITED BY SPACE
           "(" DELIMITED BY SIZE SF-REST-TXT DELIMITED BY SPACE
           ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")" DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        ELSE MOVE LOW-VALUES TO " DELIMITED BY SIZE
           SF-VX DELIMITED BY SPACE
           "(" DELIMITED BY SIZE SF-REST-TXT DELIMITED BY SPACE
           ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ") END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> LH-SRC (a decimal literal, within 64 bits either signed or not) ->
*> LH-TXT: its LH-NB low bytes, little-endian two's complement, as an
*> X"..." literal. MOVE X"..." TO a byte view is a memcpy of a constant.
LIT-HEX.
    COMPUTE LH-V = FUNCTION NUMVAL(LH-SRC)
    IF LH-V < 0
        ADD 18446744073709551616 TO LH-V
    END-IF
    MOVE SPACES TO LH-TXT
    MOVE 'X"' TO LH-TXT(1:2)
    MOVE 3 TO LH-P
    PERFORM VARYING LH-I FROM 1 BY 1 UNTIL LH-I > LH-NB
        DIVIDE LH-V BY 256 GIVING LH-Q REMAINDER LH-R
        MOVE LH-Q TO LH-V
        DIVIDE LH-R BY 16 GIVING LH-H REMAINDER LH-L
        MOVE HEXD(LH-H + 1:1) TO LH-TXT(LH-P:1)
        MOVE HEXD(LH-L + 1:1) TO LH-TXT(LH-P + 1:1)
        ADD 2 TO LH-P
    END-PERFORM
    MOVE '"' TO LH-TXT(LH-P:1).

*> MS-SRC (an operand: a slot or a literal) -> MS-TXT, the statement
*> "MOVE <it> TO MS-DST" without its period. 0, 1 and -1 become ZERO (a
*> store), CC-ONE and CC-MONE (memcpy) instead of cob_move. Valid
*> whatever the slots are, so it needs no narrow variant.
MOVE-SRC-TXT.
    MOVE SPACES TO MS-TXT
    EVALUATE MS-SRC
        WHEN "0"
            STRING "MOVE ZERO TO " DELIMITED BY SIZE MS-DST DELIMITED BY SPACE
                   INTO MS-TXT
        WHEN "1"
            STRING "MOVE CC-ONE TO " DELIMITED BY SIZE MS-DST DELIMITED BY SPACE
                   INTO MS-TXT
        WHEN "-1"
            STRING "MOVE CC-MONE TO " DELIMITED BY SIZE MS-DST DELIMITED BY SPACE
                   INTO MS-TXT
        WHEN OTHER
            *> in a narrow variant (MS-NARROW), a constant goes in as bytes
            MOVE "N" TO MS-LIT
            IF MS-NARROW = "Y" AND MS-DST(1:2) = "V("
                PERFORM IS-LITERAL
            END-IF
            IF MS-LIT = "Y"
                MOVE MS-SRC TO LH-SRC
                MOVE 8 TO LH-NB
                PERFORM LIT-HEX
                STRING "MOVE " DELIMITED BY SIZE LH-TXT DELIMITED BY SPACE
                       " TO VX" DELIMITED BY SIZE MS-DST(2:) DELIMITED BY SPACE
                       INTO MS-TXT
            ELSE
                STRING "MOVE " DELIMITED BY SIZE MS-SRC DELIMITED BY SPACE
                       " TO " DELIMITED BY SIZE MS-DST DELIMITED BY SPACE
                       INTO MS-TXT
            END-IF
    END-EVALUATE.

*> MS-SRC is a literal (not a slot, not a register name)?  -> MS-LIT
IS-LITERAL.
    MOVE "N" TO MS-LIT
    IF MS-SRC NOT = SPACES AND MS-SRC(1:2) NOT = "V(" AND MS-SRC(1:3) NOT = "CC-"
        IF FUNCTION TEST-NUMVAL(MS-SRC) = 0
            MOVE "Y" TO MS-LIT
        END-IF
    END-IF.

*> MS-SRC (an operand) -> the BINARY-DOUBLE register MS-DST, whose bytes
*> are VXD: a literal as X"..." into the bytes (a memcpy, not cob_move).
*> The registers are in the ABI, so this is right whatever the slots are.
EMIT-MOVE-TO-REG.
    PERFORM IS-LITERAL
    MOVE SPACES TO E-LINE
    IF MS-LIT = "Y"
        MOVE MS-SRC TO LH-SRC
        MOVE 8 TO LH-NB
        PERFORM LIT-HEX
        STRING "    MOVE " DELIMITED BY SIZE LH-TXT DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    ELSE
        STRING "    MOVE " DELIMITED BY SIZE MS-SRC DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE MS-DST DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT.

*> --------------------------------------------- native arithmetic
*> GnuCOBOL 3.1 sends every COMPUTE through GMP decimals. Three things
*> it does compile to plain C, and they are enough for most of an i32
*> ALU (measured in the generated C):
*>   SET index TO x               an int assignment: wraps mod 2^32
*>   ADD/SUBTRACT int TO/FROM v   v += n, when n fits an int (a literal,
*>                                an INDEX item, a BINARY-LONG)
*>   CC-ID(expr + 1:1)            reference modification: the offset is
*>                                C arithmetic, / and * included. CC-ID
*>                                (in the ABI) holds the bytes 0..255, so
*>                                this reads back any expr in 0..255.
*> So: add/sub are ADD/SUBTRACT (a value through CC-XI); multiplying by a
*> constant is doubling and adding (SET CC-XI TO v, ADD CC-XI TO v); and
*> a right shift by a constant writes each result byte from the quotient
*> CC-ID computes. Results are wrapped to the width by EMIT-SIGN-FILL.

*> -> NV-WANT "Y" and NA-KIND when the binop in OP/TW/NA-A/NA-B has a
*> native form (only for FN-WIDE = "N" and an SSA destination).
NATIVE-PLAN.
    MOVE "N" TO NV-WANT
    MOVE SPACES TO NA-KIND
    IF FN-WIDE NOT = "N" OR DX(1:2) NOT = "V("
        EXIT PARAGRAPH
    END-IF
    MOVE NA-A TO MS-SRC
    PERFORM IS-LITERAL
    MOVE MS-LIT TO NA-ALIT
    MOVE NA-B TO MS-SRC
    PERFORM IS-LITERAL
    MOVE MS-LIT TO NA-BLIT
    IF NA-ALIT = "Y" AND NA-BLIT = "Y"
        EXIT PARAGRAPH
    END-IF
    IF NA-ALIT = "N" AND NA-A(1:2) NOT = "V("
        EXIT PARAGRAPH
    END-IF
    IF NA-BLIT = "N" AND NA-B(1:2) NOT = "V("
        EXIT PARAGRAPH
    END-IF
    *> a literal operand -> NA-C
    MOVE 0 TO NA-C
    IF NA-ALIT = "Y"
        COMPUTE NA-C = FUNCTION NUMVAL(NA-A)
    END-IF
    IF NA-BLIT = "Y"
        COMPUTE NA-C = FUNCTION NUMVAL(NA-B)
    END-IF
    EVALUATE TRUE
        WHEN (OP = "add" OR OP = "sub")
             AND (TW = 8 OR TW = 16 OR TW = 32)
            MOVE "ADD" TO NA-KIND
        WHEN (OP = "add" AND TW = 64 AND (NA-ALIT = "Y" OR NA-BLIT = "Y"))
          OR (OP = "sub" AND TW = 64 AND NA-BLIT = "Y")
            *> i64 plus a constant that fits an int: v += n
            IF NA-C >= -2147483648 AND NA-C <= 2147483647
                MOVE "ADD" TO NA-KIND
            ELSE
                MOVE "ADD64" TO NA-KIND
            END-IF
        WHEN (OP = "add" OR OP = "sub") AND TW = 64
            MOVE "ADD64" TO NA-KIND
        WHEN OP = "mul" AND (TW = 8 OR TW = 16 OR TW = 32)
             AND (NA-ALIT = "Y" OR NA-BLIT = "Y")
             AND NA-C > -65536 AND NA-C < 65536
            MOVE "MUL" TO NA-KIND
        WHEN OP = "mul" AND (TW = 8 OR TW = 16 OR TW = 32)
            MOVE "MULV" TO NA-KIND
        WHEN OP = "mul" AND TW = 64
            MOVE "MUL64" TO NA-KIND
        WHEN OP = "shl" AND (TW = 8 OR TW = 16 OR TW = 32) AND NA-BLIT = "Y"
             AND NA-ALIT = "N"
            IF NA-C > 0 AND NA-C < TW
                MOVE "SHL" TO NA-KIND
            END-IF
        WHEN OP = "shl" AND (TW = 8 OR TW = 16 OR TW = 32) AND NA-BLIT = "N"
            *> a variable amount, which DO-BINOP's guard put in [0, w)
            MOVE "SHLV" TO NA-KIND
        WHEN (OP = "lshr" OR OP = "ashr") AND (TW = 8 OR TW = 16 OR TW = 32)
             AND NA-ALIT = "N" AND NA-BLIT = "Y"
            IF NA-C > 0 AND NA-C < TW
                MOVE "SHR" TO NA-KIND
            END-IF
        WHEN (OP = "lshr" OR OP = "ashr") AND (TW = 8 OR TW = 16 OR TW = 32)
             AND NA-ALIT = "N" AND NA-BLIT = "N"
            MOVE "SHRV" TO NA-KIND
        WHEN (OP = "sdiv" OR OP = "udiv" OR OP = "srem" OR OP = "urem")
             AND (TW = 8 OR TW = 16 OR TW = 32)
            *> (never a literal 0 divisor: that would be a C compile error;
            *> and a literal goes into a reference modification, which
            *> takes none outside +-(2^31 - 1))
            IF (NA-BLIT = "N" OR NA-C NOT = 0)
               AND NA-C >= -2147483647 AND NA-C <= 2147483647
                MOVE "DIV" TO NA-KIND
            END-IF
        WHEN OP = "sdiv" AND TW = 64
            IF NA-BLIT = "N" OR NA-C NOT = 0
                MOVE "DIV64" TO NA-KIND
            END-IF
    END-EVALUATE
    IF NA-KIND NOT = SPACES
        MOVE "Y" TO NV-WANT
    END-IF.

EMIT-NATIVE-ARITH.
    COMPUTE NA-NB = TW / 8
    MOVE DX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO VXD
    EVALUATE NA-KIND
        WHEN "ADD"  PERFORM EMIT-NATIVE-ADD
        WHEN "MUL"  PERFORM EMIT-NATIVE-MUL
        WHEN "SHL"  PERFORM EMIT-NATIVE-SHL
        WHEN "SHLV" PERFORM EMIT-NATIVE-SHLV
        WHEN "SHR"  PERFORM EMIT-NATIVE-SHR
        WHEN "SHRV" PERFORM EMIT-NATIVE-SHRV
        WHEN "MULV" PERFORM EMIT-NATIVE-MULV
        WHEN "DIV"  PERFORM EMIT-NATIVE-DIV
        WHEN "ADD64" PERFORM EMIT-NATIVE-ADD64
        WHEN "MUL64" PERFORM EMIT-NATIVE-MUL64
        WHEN "DIV64" PERFORM EMIT-NATIVE-WIDE
        WHEN OTHER
            *> a plan with no emitter would drop the instruction silently
            MOVE SPACES TO FATAL-MSG
            STRING "internal: no native emitter for " DELIMITED BY SIZE
                   NA-KIND DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> add/sub: DX = a, then ADD/SUBTRACT b (a literal, or a slot via CC-XI)
EMIT-NATIVE-ADD.
    IF OP = "add" AND NA-ALIT = "Y"
        MOVE NA-A TO NA-T
        MOVE NA-B TO NA-A
        MOVE NA-T TO NA-B
        MOVE "N" TO NA-ALIT
        MOVE "Y" TO NA-BLIT
    END-IF
    IF NA-ALIT = "Y"
        *> a constant minus a slot
        MOVE NA-A TO LH-SRC
        MOVE 8 TO LH-NB
        PERFORM LIT-HEX
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE LH-TXT DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    ELSE
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE NA-A DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    IF NA-BLIT = "N"
        MOVE SPACES TO E-LINE
        STRING "    SET CC-XI TO " DELIMITED BY SIZE NA-B DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE "CC-XI" TO NA-T
    ELSE
        MOVE NA-B TO NA-T
    END-IF
    MOVE SPACES TO E-LINE
    IF OP = "add"
        STRING "    ADD " DELIMITED BY SIZE NA-T DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    ELSE
        STRING "    SUBTRACT " DELIMITED BY SIZE NA-T DELIMITED BY SPACE
               " FROM " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT
    *> nsw: no signed wrap, so the exact sum is the value
    IF INS-NSW = "N" AND TW < 64
        MOVE VXD TO SF-VX
        MOVE NA-NB TO SF-NB
        PERFORM EMIT-SIGN-FILL
    END-IF.

*> mul by a constant c: |c| by doubling and adding, then the sign
EMIT-NATIVE-MUL.
    IF NA-ALIT = "Y"
        MOVE NA-B TO MC-X
    ELSE
        MOVE NA-A TO MC-X
    END-IF
    IF NA-C = 0
        MOVE SPACES TO E-LINE
        STRING "    MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    MOVE DX TO MC-ACC
    IF NA-C < 0
        COMPUTE MC-C = 0 - NA-C
    ELSE
        MOVE NA-C TO MC-C
    END-IF
    PERFORM EMIT-MUL-CONST
    IF NA-C < 0
        MOVE SPACES TO E-LINE
        STRING "    SET CC-XI TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "    MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "    SUBTRACT CC-XI FROM " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    MOVE VXD TO SF-VX
    MOVE NA-NB TO SF-NB
    PERFORM EMIT-SIGN-FILL.

*> MC-ACC := MC-X * MC-C (MC-C >= 1), mod 2^32, |MC-ACC| < 2^37: Horner
*> over MC-C's bits. MC-X goes through CC-XJ, so it is first wrapped to
*> 32 bits (right for i32 and for address arithmetic, which is 32-bit).
*> Each doubling wraps the accumulator again: SET CC-XI TO acc, ADD CC-XI
*> TO acc is acc + (acc mod 2^32), which is 2*acc mod 2^32.
EMIT-MUL-CONST.
    MOVE 0 TO MC-NBITS
    MOVE MC-C TO MC-Q
    PERFORM UNTIL MC-Q = 0
        ADD 1 TO MC-NBITS
        DIVIDE MC-Q BY 2 GIVING MC-Q2 REMAINDER MC-BIT(MC-NBITS)
        MOVE MC-Q2 TO MC-Q
    END-PERFORM
    MOVE SPACES TO E-LINE
    STRING "    SET CC-XJ TO " DELIMITED BY SIZE MC-X DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE ZERO TO " DELIMITED BY SIZE MC-ACC DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    ADD CC-XJ TO " DELIMITED BY SIZE MC-ACC DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM VARYING MC-I FROM MC-NBITS BY -1 UNTIL MC-I < 2
        PERFORM EMIT-DOUBLE-ACC
        IF MC-BIT(MC-I - 1) = 1
            MOVE SPACES TO E-LINE
            STRING "    ADD CC-XJ TO " DELIMITED BY SIZE MC-ACC DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        END-IF
    END-PERFORM.

*> MC-ACC := 2 * MC-ACC mod 2^32 (see EMIT-MUL-CONST)
EMIT-DOUBLE-ACC.
    MOVE SPACES TO E-LINE
    STRING "    SET CC-XI TO " DELIMITED BY SIZE MC-ACC DELIMITED BY SPACE
           ". ADD CC-XI TO " DELIMITED BY SIZE MC-ACC DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> shl by a constant k = 8*kb + kr: kb whole bytes moved up (zero-filled,
*> then sign-extended so the slot is a proper number again), then kr
*> doublings, then wrapped to the width.
EMIT-NATIVE-SHL.
    MOVE NA-C TO NA-K
    MOVE NA-A TO MS-SRC
    PERFORM MAKE-VX
    DIVIDE NA-K BY 8 GIVING BS-KB REMAINDER BS-K
    IF BS-KB > 0
        MOVE BS-KB TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
               "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        COMPUTE BS-LEN = NA-NB - BS-KB
        MOVE BS-LEN TO NUM-VAL
        PERFORM ED-NUM
        MOVE NUM-TXT TO BS-LEN-TXT
        COMPUTE NUM-VAL = BS-KB + 1
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
               "(1:" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
               ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
               "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ":" DELIMITED BY SIZE BS-LEN-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE VXD TO SF-VX
        MOVE NA-NB TO SF-NB
        PERFORM EMIT-SIGN-FILL
    ELSE
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE NA-A DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    IF BS-K > 0
        MOVE DX TO MC-ACC
        PERFORM BS-K TIMES
            PERFORM EMIT-DOUBLE-ACC
        END-PERFORM
        MOVE VXD TO SF-VX
        MOVE NA-NB TO SF-NB
        PERFORM EMIT-SIGN-FILL
    END-IF.

*> shl by a slot's amount s (in [0, w): DO-BINOP's guard): 2^s from the
*> CC-P2 table (subscripted by an INDEX item: plain C), and the bytes of
*> zext(x) * 2^s (< 2^63) read back through CC-ID
EMIT-NATIVE-SHLV.
    PERFORM EMIT-P2-OF-B
    MOVE NA-A TO ZX-SRC
    MOVE NA-NB TO ZX-NB
    MOVE "T64X" TO ZX-DST
    PERFORM EMIT-ZEXT-TO
    MOVE "(T64X * T64Y)" TO CB-Q
    MOVE NA-NB TO CB-NB
    MOVE VXD TO CB-DST
    PERFORM EMIT-CCID-BYTES
    MOVE VXD TO SF-VX
    MOVE NA-NB TO SF-NB
    PERFORM EMIT-SIGN-FILL.

*> T64Y := 2^NA-B (NA-B a slot holding a shift amount in [0, 63))
EMIT-P2-OF-B.
    MOVE SPACES TO E-LINE
    STRING "    SET CC-XJ TO " DELIMITED BY SIZE NA-B DELIMITED BY SPACE
           ". SET CC-XJ UP BY 1. MOVE CC-P2(CC-XJ) TO T64Y." DELIMITED BY SIZE
           INTO E-LINE
    PERFORM EMIT.

*> lshr/ashr by a slot's amount s: lshr is zext(x) / 2^s; ashr shifts the
*> range up by B = 2^(w-1) first: floor((x + B) / 2^s) - B / 2^s + B is
*> in [0, 2^w), and taking B off again leaves floor(x / 2^s)
EMIT-NATIVE-SHRV.
    PERFORM EMIT-P2-OF-B
    MOVE SPACES TO E-LINE
    STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    IF OP = "lshr"
        MOVE NA-A TO ZX-SRC
        MOVE NA-NB TO ZX-NB
        MOVE "T64X" TO ZX-DST
        PERFORM EMIT-ZEXT-TO
        MOVE "(T64X / T64Y)" TO CB-Q
    ELSE
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE NA-A DELIMITED BY SPACE
               " TO T64X." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        PERFORM EMIT-ADD-HALF-T64X
        MOVE TW TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO CB-Q
        STRING "(T64X / T64Y - CC-P2(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ") / T64Y + CC-P2(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               "))" DELIMITED BY SIZE INTO CB-Q
    END-IF
    MOVE NA-NB TO CB-NB
    MOVE VXD TO CB-DST
    PERFORM EMIT-CCID-BYTES
    IF OP = "lshr"
        MOVE VXD TO SF-VX
        MOVE NA-NB TO SF-NB
        PERFORM EMIT-SIGN-FILL
    ELSE
        PERFORM EMIT-SUB-HALF-DX
    END-IF.

*> T64X += 2^(TW-1);  DX -= 2^(TW-1)  (2^31 is two steps: ADD takes ints)
EMIT-ADD-HALF-T64X.
    EVALUATE TW
        WHEN 8  MOVE "    ADD 128 TO T64X." TO E-LINE
        WHEN 16 MOVE "    ADD 32768 TO T64X." TO E-LINE
        WHEN OTHER MOVE "    ADD 2147483647 TO T64X. ADD 1 TO T64X." TO E-LINE
    END-EVALUATE
    PERFORM EMIT.

EMIT-SUB-HALF-DX.
    MOVE SPACES TO E-LINE
    EVALUATE TW
        WHEN 8
            STRING "    SUBTRACT 128 FROM " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
        WHEN 16
            STRING "    SUBTRACT 32768 FROM " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
        WHEN OTHER
            STRING "    SUBTRACT 2147483647 FROM " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE ". SUBTRACT 1 FROM " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
    END-EVALUATE
    PERFORM EMIT.

*> mul of two slots, mod 2^32: with x = zext(a) and zext(b) = yh*2^16 + yl,
*> x*yl + (x*yh mod 2^16)*2^16 is < 2^49 and the product mod 2^32: no
*> overflow anywhere in C's 64 bits, nsw or not
EMIT-NATIVE-MULV.
    MOVE NA-A TO ZX-SRC
    MOVE NA-NB TO ZX-NB
    MOVE "T64X" TO ZX-DST
    PERFORM EMIT-ZEXT-TO
    MOVE NA-B TO ZX-SRC
    MOVE "T64" TO ZX-DST
    IF NA-NB > 2
        MOVE 2 TO ZX-NB
    END-IF
    PERFORM EMIT-ZEXT-TO
    MOVE "    MOVE LOW-VALUES TO T64YB." TO E-LINE
    PERFORM EMIT
    IF NA-NB = 4
        MOVE NA-B TO MS-SRC
        PERFORM IS-LITERAL
        IF MS-LIT = "Y"
            MOVE NA-B TO LH-SRC
            MOVE 4 TO LH-NB
            PERFORM LIT-HEX
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE LH-TXT DELIMITED BY SPACE
                   " TO T64YB(1:4)." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE "    MOVE T64YB(3:2) TO T64YB(1:2). MOVE LOW-VALUES TO T64YB(3:2)."
                TO E-LINE
        ELSE
            MOVE NA-B TO MS-SRC
            PERFORM MAKE-VX
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(3:2) TO T64YB(1:2)." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-IF
    MOVE "(T64X * T64 + (T64X * T64Y - T64X * T64Y / 65536 * 65536) * 65536)"
        TO CB-Q
    MOVE NA-NB TO CB-NB
    MOVE VXD TO CB-DST
    PERFORM EMIT-CCID-BYTES
    MOVE VXD TO SF-VX
    MOVE NA-NB TO SF-NB
    PERFORM EMIT-SIGN-FILL.

*> sdiv/srem: C's / truncates toward zero, like LLVM, and its % is x -
*> x / y * y; + 2^31 makes the result nonnegative for CC-ID. udiv/urem
*> divide the zero-extended values. (A zero divisor traps, as in C.)
EMIT-NATIVE-DIV.
    MOVE SPACES TO E-LINE
    STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO CB-Q
    EVALUATE OP
        WHEN "sdiv"
            STRING "(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " / " DELIMITED BY SIZE X2 DELIMITED BY SPACE
                   " + CC-P2(32))" DELIMITED BY SIZE INTO CB-Q
        WHEN "srem"
            STRING "(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " - " DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " / " DELIMITED BY SIZE X2 DELIMITED BY SPACE
                   " * " DELIMITED BY SIZE X2 DELIMITED BY SPACE
                   " + CC-P2(32))" DELIMITED BY SIZE INTO CB-Q
        WHEN OTHER
            MOVE NA-A TO ZX-SRC
            MOVE NA-NB TO ZX-NB
            MOVE "T64X" TO ZX-DST
            PERFORM EMIT-ZEXT-TO
            MOVE NA-B TO ZX-SRC
            MOVE "T64Y" TO ZX-DST
            PERFORM EMIT-ZEXT-TO
            IF OP = "udiv"
                MOVE "(T64X / T64Y)" TO CB-Q
            ELSE
                MOVE "(T64X - T64X / T64Y * T64Y)" TO CB-Q
            END-IF
    END-EVALUATE
    MOVE 4 TO CB-NB
    MOVE VXD TO CB-DST
    PERFORM EMIT-CCID-BYTES
    IF OP = "sdiv" OR OP = "srem"
        MOVE SPACES TO E-LINE
        STRING "    SUBTRACT 2147483647 FROM " DELIMITED BY SIZE
               DX DELIMITED BY SPACE ". SUBTRACT 1 FROM " DELIMITED BY SIZE
               DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    ELSE
        MOVE VXD TO SF-VX
        MOVE NA-NB TO SF-NB
        PERFORM EMIT-SIGN-FILL
    END-IF.

*> i64 sdiv, when the operands are under 2^62 at run time (FixedDiv's
*> a << 16): |a| / |b| on magnitudes, then the sign (CBL_NOT, + 1). Anything
*> else jumps to the general COMPUTE (DO-BINOP-GENERAL) below it.
EMIT-NATIVE-WIDE.
    ADD 1 TO SH-SEQ
    MOVE SH-SEQ TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO NA-SEQ-TXT
    MOVE X1 TO NA-X1
    MOVE X2 TO NA-X2
    MOVE SPACES TO NA-CHK
    MOVE "4611686018427387904" TO NUM-TXT
    *> the range test: each slot operand within +-NUM-TXT
    MOVE 1 TO EXPR-PTR
    IF NA-ALIT = "N"
        STRING NA-X1 DELIMITED BY SPACE " < -" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE " OR " DELIMITED BY SIZE
               NA-X1 DELIMITED BY SPACE " > " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE INTO NA-CHK WITH POINTER EXPR-PTR
    END-IF
    IF NA-BLIT = "N"
        IF EXPR-PTR > 1
            STRING " OR " DELIMITED BY SIZE INTO NA-CHK WITH POINTER EXPR-PTR
        END-IF
        STRING NA-X2 DELIMITED BY SPACE " < -" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE " OR " DELIMITED BY SIZE
               NA-X2 DELIMITED BY SPACE " > " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE INTO NA-CHK WITH POINTER EXPR-PTR
        IF NA-KIND = "DIV64"
            STRING " OR " DELIMITED BY SIZE NA-X2 DELIMITED BY SPACE
                   " = 0" DELIMITED BY SIZE INTO NA-CHK WITH POINTER EXPR-PTR
        END-IF
    END-IF
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE NA-CHK DELIMITED BY "  " INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        GO TO NM-" DELIMITED BY SIZE NA-SEQ-TXT DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    *> magnitudes into T64X, T64Y
    MOVE NA-A TO MS-SRC
    MOVE "T64X" TO MS-DST
    MOVE "T64XB" TO VXD
    PERFORM EMIT-MOVE-TO-REG
    MOVE NA-B TO MS-SRC
    MOVE "T64Y" TO MS-DST
    MOVE "T64YB" TO VXD
    PERFORM EMIT-MOVE-TO-REG
    MOVE '    IF T64X < 0 CALL "CBL_NOT" USING T64XB BY VALUE 8 END-CALL ADD 1 TO T64X END-IF.'
        TO E-LINE
    PERFORM EMIT
    MOVE '    IF T64Y < 0 CALL "CBL_NOT" USING T64YB BY VALUE 8 END-CALL ADD 1 TO T64Y END-IF.'
        TO E-LINE
    PERFORM EMIT
    MOVE DX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO VXD
    MOVE "(T64X / T64Y)" TO CB-Q
    MOVE 8 TO CB-NB
    MOVE VXD TO CB-DST
    PERFORM EMIT-CCID-BYTES
    MOVE SPACES TO E-LINE
    STRING "    IF (" DELIMITED BY SIZE NA-X1 DELIMITED BY SPACE
           " < 0 AND " DELIMITED BY SIZE NA-X2 DELIMITED BY SPACE
           " > 0) OR (" DELIMITED BY SIZE NA-X1 DELIMITED BY SPACE
           " > 0 AND " DELIMITED BY SIZE NA-X2 DELIMITED BY SPACE
           " < 0)" DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING '        CALL "CBL_NOT" USING ' DELIMITED BY SIZE VXD DELIMITED BY SPACE
           " BY VALUE 8 END-CALL ADD 1 TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    GO TO NM-" DELIMITED BY SIZE NA-SEQ-TXT DELIMITED BY SPACE
           "-E." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "NM-" DELIMITED BY SIZE NA-SEQ-TXT DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM DO-BINOP-GENERAL
    MOVE SPACES TO E-LINE
    STRING "NM-" DELIMITED BY SIZE NA-SEQ-TXT DELIMITED BY SPACE
           "-E." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> i64 add/sub of anything, mod 2^64: in 32-bit halves. a = T64Y:T64X and
*> b = BOP-B:BOP-A, unsigned; the low half's carry (or borrow) goes into
*> the high half's expression, and each half's four bytes come out of
*> CC-ID. Nothing in C passes 2^34.
EMIT-NATIVE-ADD64.
    MOVE NA-A TO ZX-SRC
    MOVE "T64X" TO ZX-DST
    MOVE "T64Y" TO NA-T
    PERFORM EMIT-SPLIT-HALVES
    MOVE NA-B TO ZX-SRC
    MOVE "BOP-A" TO ZX-DST
    MOVE "BOP-B" TO NA-T
    PERFORM EMIT-SPLIT-HALVES
    MOVE 4 TO CB-NB
    MOVE VXD TO CB-DST
    IF OP = "add"
        MOVE "(T64X + BOP-A)" TO CB-Q
        PERFORM EMIT-CCID-BYTES
        MOVE "(T64Y + BOP-B + (T64X + BOP-A) / CC-P2(33))" TO CB-Q
    ELSE
        MOVE "(T64X - BOP-A + CC-P2(33))" TO CB-Q
        PERFORM EMIT-CCID-BYTES
        MOVE "(T64Y - BOP-B + CC-P2(33) - 1 + (T64X - BOP-A + CC-P2(33)) / CC-P2(33))"
            TO CB-Q
    END-IF
    MOVE 4 TO CB-OFF
    PERFORM EMIT-CCID-BYTES
    MOVE 0 TO CB-OFF.

*> ZX-SRC (a slot or a constant, 64 bits) -> its low 32 bits in ZX-DST and
*> its high 32 bits in NA-T, both unsigned (8-byte fields with byte
*> views <name>B, as T64X/T64XB; BOP-A's view is BOP-AB)
EMIT-SPLIT-HALVES.
    MOVE ZX-SRC TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "Y"
        MOVE ZX-SRC TO LH-SRC
        MOVE 8 TO LH-NB
        PERFORM LIT-HEX
        MOVE LH-TXT(3:16) TO BM-HEX
    ELSE
        PERFORM MAKE-VX
    END-IF
    PERFORM VARYING SR-J FROM 0 BY 1 UNTIL SR-J > 1
        MOVE SPACES TO CB-D1
        IF SR-J = 0
            STRING ZX-DST DELIMITED BY SPACE "B" DELIMITED BY SIZE INTO CB-D1
        ELSE
            STRING NA-T DELIMITED BY SPACE "B" DELIMITED BY SIZE INTO CB-D1
        END-IF
        MOVE SPACES TO E-LINE
        STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE CB-D1 DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        IF MS-LIT = "Y"
            STRING '    MOVE X"' DELIMITED BY SIZE BM-HEX(SR-J * 8 + 1:8) DELIMITED BY SIZE
                   '" TO ' DELIMITED BY SIZE CB-D1 DELIMITED BY SPACE
                   "(1:4)." DELIMITED BY SIZE INTO E-LINE
        ELSE
            COMPUTE NUM-VAL = SR-J * 4 + 1
            PERFORM ED-NUM
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ":4) TO " DELIMITED BY SIZE CB-D1 DELIMITED BY SPACE
                   "(1:4)." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-PERFORM.

*> i64 mul, mod 2^64, of anything: schoolbook on 16-bit limbs. a's limbs
*> are CC-L(1..4), b's CC-L(5..8), low limb first; result limb k is the
*> column sum k plus the carry from column k - 1, whose bytes go into
*> CC-L(9) and CC-L(10) by turns (an expression can't read the field it
*> is writing). Columns stay under 2^35.
EMIT-NATIVE-MUL64.
    MOVE NA-A TO ZX-SRC
    MOVE 0 TO GN-I
    PERFORM EMIT-SPLIT-LIMBS
    MOVE NA-B TO ZX-SRC
    MOVE 4 TO GN-I
    PERFORM EMIT-SPLIT-LIMBS
    MOVE "    MOVE LOW-VALUES TO CC-LB(9). MOVE LOW-VALUES TO CC-LB(10)." TO E-LINE
    PERFORM EMIT
    PERFORM VARYING SR-J FROM 0 BY 1 UNTIL SR-J > 3
        *> column SR-J: sum of a(i) * b(SR-J - i), plus the last carry
        MOVE SPACES TO CB-Q
        MOVE 1 TO EXPR-PTR
        STRING "(" DELIMITED BY SIZE INTO CB-Q WITH POINTER EXPR-PTR
        PERFORM VARYING SR-E FROM 0 BY 1 UNTIL SR-E > SR-J
            IF SR-E > 0
                STRING " + " DELIMITED BY SIZE INTO CB-Q WITH POINTER EXPR-PTR
            END-IF
            COMPUTE NUM-VAL = SR-E + 1
            PERFORM ED-NUM
            STRING "CC-L(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ") * CC-L(" DELIMITED BY SIZE INTO CB-Q WITH POINTER EXPR-PTR
            COMPUTE NUM-VAL = SR-J - SR-E + 5
            PERFORM ED-NUM
            STRING NUM-TXT DELIMITED BY SPACE ")" DELIMITED BY SIZE
                   INTO CB-Q WITH POINTER EXPR-PTR
        END-PERFORM
        IF SR-J > 0
            IF FUNCTION MOD(SR-J, 2) = 1
                STRING " + CC-L(9)" DELIMITED BY SIZE INTO CB-Q WITH POINTER EXPR-PTR
            ELSE
                STRING " + CC-L(10)" DELIMITED BY SIZE INTO CB-Q WITH POINTER EXPR-PTR
            END-IF
        END-IF
        STRING ")" DELIMITED BY SIZE INTO CB-Q WITH POINTER EXPR-PTR
        *> its low 16 bits are the result's bytes 2*SR-J + 1, + 2
        MOVE CB-Q TO SR-EXPR
        MOVE 2 TO CB-NB
        MOVE VXD TO CB-DST
        COMPUTE CB-OFF = SR-J * 2
        PERFORM EMIT-CCID-BYTES
        MOVE 0 TO CB-OFF
        *> the rest is the next column's carry (under 2^19: three bytes)
        IF SR-J < 3
            MOVE SPACES TO CB-Q
            STRING SR-EXPR DELIMITED BY "  " " / 65536" DELIMITED BY SIZE
                   INTO CB-Q
            MOVE CB-Q TO SR-EXPR
            MOVE SPACES TO CB-Q
            STRING "(" DELIMITED BY SIZE SR-EXPR DELIMITED BY "  "
                   ")" DELIMITED BY SIZE INTO CB-Q
            MOVE 3 TO CB-NB
            IF FUNCTION MOD(SR-J, 2) = 0
                MOVE "CC-LB(9)" TO CB-DST
            ELSE
                MOVE "CC-LB(10)" TO CB-DST
            END-IF
            PERFORM EMIT-CCID-BYTES
        END-IF
    END-PERFORM.

*> ZX-SRC (64 bits) -> its four 16-bit limbs, unsigned, in CC-L(GN-I + 1..4)
EMIT-SPLIT-LIMBS.
    MOVE ZX-SRC TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "Y"
        MOVE ZX-SRC TO LH-SRC
        MOVE 8 TO LH-NB
        PERFORM LIT-HEX
        MOVE LH-TXT(3:16) TO BM-HEX
    ELSE
        PERFORM MAKE-VX
    END-IF
    PERFORM VARYING SR-J FROM 0 BY 1 UNTIL SR-J > 3
        COMPUTE NUM-VAL = GN-I + SR-J + 1
        PERFORM ED-NUM
        MOVE NUM-TXT TO SF-TXT
        MOVE SPACES TO E-LINE
        STRING "    MOVE LOW-VALUES TO CC-LB(" DELIMITED BY SIZE
               SF-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        IF MS-LIT = "Y"
            STRING '    MOVE X"' DELIMITED BY SIZE BM-HEX(SR-J * 4 + 1:4) DELIMITED BY SIZE
                   '" TO CC-LB(' DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                   ")(1:2)." DELIMITED BY SIZE INTO E-LINE
        ELSE
            COMPUTE NUM-VAL = SR-J * 2 + 1
            PERFORM ED-NUM
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ":2) TO CC-LB(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                   ")(1:2)." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-PERFORM.

*> ZX-DST (T64X, T64Y or T64) := ZX-SRC zero-extended from ZX-NB bytes
EMIT-ZEXT-TO.
    MOVE SPACES TO E-LINE
    STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE ZX-DST DELIMITED BY SPACE
           "B." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE ZX-NB TO NUM-VAL
    PERFORM ED-NUM
    MOVE ZX-SRC TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "Y"
        MOVE ZX-SRC TO LH-SRC
        MOVE ZX-NB TO LH-NB
        PERFORM LIT-HEX
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE LH-TXT DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE ZX-DST DELIMITED BY SPACE
               "B(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
    ELSE
        PERFORM MAKE-VX
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
               "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ") TO " DELIMITED BY SIZE ZX-DST DELIMITED BY SPACE
               "B(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT.

*> CB-DST bytes CB-OFF+1..CB-OFF+CB-NB := bytes 0..CB-NB-1 of CB-Q (CB-OFF is
*> normally 0; set it, then put it back), a parenthesized C-able
*> expression whose value is in [0, 2^63): byte j is Q / 2^8j - Q / 2^(8j+8)
*> * 256, read back through CC-ID. Two lines a byte: Q can be long.
EMIT-CCID-BYTES.
    PERFORM VARYING CB-J FROM 0 BY 1 UNTIL CB-J >= CB-NB
        COMPUTE CB-E = 8 * CB-J
        PERFORM CB-DIVISOR
        MOVE CB-D2 TO CB-D1
        COMPUTE CB-E = 8 * CB-J + 8
        PERFORM CB-DIVISOR
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-ID(" DELIMITED BY SIZE CB-Q DELIMITED BY "  "
               CB-D1 DELIMITED BY "  " INTO E-LINE
        PERFORM EMIT
        COMPUTE NUM-VAL = CB-OFF + CB-J + 1
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        IF CB-E < 64
            STRING "        - " DELIMITED BY SIZE CB-Q DELIMITED BY "  "
                   CB-D2 DELIMITED BY "  " " * 256" DELIMITED BY SIZE
                   " + 1:1) TO " DELIMITED BY SIZE CB-DST DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ":1)." DELIMITED BY SIZE INTO E-LINE
        ELSE
            STRING "        + 1:1) TO " DELIMITED BY SIZE CB-DST DELIMITED BY SPACE
                   "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ":1)." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-PERFORM.

*> CB-E -> CB-D2: " / 2^CB-E" as text (empty for 2^0; cobc takes no
*> literal past 2^31 - 1 in a reference modification, so CC-P2 past 2^24)
CB-DIVISOR.
    MOVE SPACES TO CB-D2
    EVALUATE TRUE
        WHEN CB-E = 0
            CONTINUE
        WHEN CB-E <= 24
            COMPUTE NUM-VAL = TP2(CB-E + 1)
            PERFORM ED-NUM
            STRING " / " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   INTO CB-D2
        WHEN OTHER
            COMPUTE NUM-VAL = CB-E + 1
            PERFORM ED-NUM
            STRING " / CC-P2(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")" DELIMITED BY SIZE INTO CB-D2
    END-EVALUATE.

*> lshr/ashr by a constant k, for w = 8/16/32. T64X := the w-bit value
*> as unsigned (lshr), or the value + 2^(w-1) (ashr: shifts the range to
*> [0, 2^w), and floor(x / 2^k) = floor((x + 2^(w-1)) / 2^k) - 2^(w-1-k)).
*> Byte j of the quotient is T64X / 2^k / 2^8j mod 256, which CC-ID reads.
EMIT-NATIVE-SHR.
    MOVE NA-C TO NA-K
    MOVE NA-A TO MS-SRC
    PERFORM MAKE-VX
    IF OP = "lshr"
        MOVE "    MOVE LOW-VALUES TO T64XB." TO E-LINE
        PERFORM EMIT
        MOVE NA-NB TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
               "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ") TO T64XB(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    ELSE
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE NA-A DELIMITED BY SPACE
               " TO T64X." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EVALUATE TW
            WHEN 8  MOVE "    ADD 128 TO T64X." TO E-LINE
            WHEN 16 MOVE "    ADD 32768 TO T64X." TO E-LINE
            WHEN 32 MOVE "    ADD 2147483647 TO T64X. ADD 1 TO T64X." TO E-LINE
        END-EVALUATE
        PERFORM EMIT
    END-IF
    MOVE SPACES TO E-LINE
    STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    *> the quotient's bytes: every one mod 256, so even a slot that is not
    *> canonical (an nsw op that overflowed) can't index outside CC-ID
    MOVE NA-K TO SR-E
    PERFORM SR-QUOTIENT
    MOVE SPACES TO CB-Q
    STRING "(" DELIMITED BY SIZE SR-EXPR DELIMITED BY "  "
           ")" DELIMITED BY SIZE INTO CB-Q
    COMPUTE CB-NB = (TW - NA-K + 7) / 8
    MOVE VXD TO CB-DST
    PERFORM EMIT-CCID-BYTES
    IF OP = "ashr"
        COMPUTE NUM-VAL = TP2(TW - NA-K)
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               " FROM " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

*> SR-E -> SR-EXPR, the C-able text for T64X / 2^SR-E (cobc allows no
*> literal past 2^31 - 1 in a reference modification: 2^31 is two steps)
SR-QUOTIENT.
    MOVE SPACES TO SR-EXPR
    EVALUATE TRUE
        WHEN SR-E = 0
            MOVE "T64X" TO SR-EXPR
        WHEN SR-E <= 30
            COMPUTE NUM-VAL = TP2(SR-E + 1)
            PERFORM ED-NUM
            STRING "T64X / " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   INTO SR-EXPR
        WHEN OTHER
            MOVE "T64X / 1073741824 / 2" TO SR-EXPR
    END-EVALUATE.

*> --------------------------------------------- and / or / xor
*> COBOL has no bitwise operators on numbers. i1 gets IF statements,
*> "xor x, -1" (bitwise NOT) is -1 - x, and everything else is a call to
*> GnuCOBOL's byte-buffer routines. (Until milestone 17 it was cobolc_bitop,
*> which peeled bits off with DIVIDE BY 2 like it was 1959.)
DO-BITOP.
    MOVE A(1) TO TY
    PERFORM TYPE-WIDTH
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M1
    MOVE OPE TO X1
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M2
    MOVE OPE TO X2
    MOVE SPACES TO E-LINE
    EVALUATE TRUE
        WHEN TW = 1 AND OP = "and"
            STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " NOT = 0 AND " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                   " NOT = 0 MOVE CC-ONE TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " ELSE MOVE ZERO TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN TW = 1 AND OP = "or"
            STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " NOT = 0 OR " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                   " NOT = 0 MOVE CC-ONE TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " ELSE MOVE ZERO TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN TW = 1 AND OP = "xor"
            STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " NOT = " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                   " MOVE CC-ONE TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " ELSE MOVE ZERO TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN OP = "xor" AND M2 = "-1"
            STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   " = -1 - " DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN TW > 64
            PERFORM EMIT-WIDE-BITOP
        WHEN OTHER
            *> narrow: and/or with a mask of whole bytes (x & 255, x | 0xFF00)
            *> is byte moves
            PERFORM BYTE-MASK-PLAN
            PERFORM NARROW-START
            IF NV-ON = "Y"
                PERFORM EMIT-BYTE-MASK
            END-IF
            PERFORM NARROW-ELSE
            *> GnuCOBOL's CBL_AND / CBL_OR / CBL_XOR combine byte buffers:
            *> target := source op target. Both values are canonical
            *> (sign-extended to 64 bits), and and/or/xor of sign-extended
            *> values is sign-extended, so the result needs no wrap. 8.6x
            *> faster than peeling bits with MOD 2 (bench/fnv).
            MOVE M1 TO MS-SRC
            MOVE "BOP-A" TO MS-DST
            MOVE "BOP-AB" TO VXD
            PERFORM EMIT-MOVE-TO-REG
            MOVE M2 TO MS-SRC
            MOVE "BOP-B" TO MS-DST
            MOVE "BOP-BB" TO VXD
            PERFORM EMIT-MOVE-TO-REG
            EVALUATE OP
                WHEN "and"
                    MOVE '    CALL "CBL_AND" USING BOP-A BOP-B BY VALUE 8.' TO E-LINE
                WHEN "or"
                    MOVE '    CALL "CBL_OR" USING BOP-A BOP-B BY VALUE 8.' TO E-LINE
                WHEN "xor"
                    MOVE '    CALL "CBL_XOR" USING BOP-A BOP-B BY VALUE 8.' TO E-LINE
            END-EVALUATE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE BOP-B TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            PERFORM NARROW-END
    END-EVALUATE.

*> -> NV-WANT: and/or of a slot (BM-SRC) with a constant whose eight
*> (sign-extended) bytes are each 00 or FF (BM-HEX, from LIT-HEX)
BYTE-MASK-PLAN.
    MOVE "N" TO NV-WANT
    IF (OP NOT = "and" AND OP NOT = "or") OR DX(1:2) NOT = "V("
        EXIT PARAGRAPH
    END-IF
    MOVE M2 TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "Y" AND M1(1:2) = "V("
        MOVE M1 TO BM-SRC
        MOVE M2 TO LH-SRC
    ELSE
        MOVE M1 TO MS-SRC
        PERFORM IS-LITERAL
        IF MS-LIT = "Y" AND M2(1:2) = "V("
            MOVE M2 TO BM-SRC
            MOVE M1 TO LH-SRC
        ELSE
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE 8 TO LH-NB
    PERFORM LIT-HEX
    MOVE LH-TXT(3:16) TO BM-HEX
    PERFORM VARYING BM-I FROM 1 BY 1 UNTIL BM-I > 8
        IF BM-HEX(2 * BM-I - 1:2) NOT = "00" AND BM-HEX(2 * BM-I - 1:2) NOT = "FF"
            EXIT PARAGRAPH
        END-IF
    END-PERFORM
    MOVE "Y" TO NV-WANT.

*> and: zero, then copy the source's bytes under each run of FF;
*> or: copy, then FF over each run of FF
EMIT-BYTE-MASK.
    MOVE DX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO VXD
    MOVE BM-SRC TO MS-SRC
    PERFORM MAKE-VX
    MOVE SPACES TO E-LINE
    IF OP = "and"
        STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    ELSE
        STRING "    MOVE " DELIMITED BY SIZE BM-SRC DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT
    MOVE 1 TO BM-I
    PERFORM UNTIL BM-I > 8
        IF BM-HEX(2 * BM-I - 1:2) = "FF"
            MOVE BM-I TO BM-J
            PERFORM UNTIL BM-J > 8
                IF BM-HEX(2 * BM-J - 1:2) NOT = "FF"
                    EXIT PERFORM
                END-IF
                ADD 1 TO BM-J
            END-PERFORM
            *> bytes BM-I .. BM-J - 1
            MOVE BM-I TO NUM-VAL
            PERFORM ED-NUM
            MOVE NUM-TXT TO SF-TXT
            COMPUTE NUM-VAL = BM-J - BM-I
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            IF OP = "and"
                STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                       "(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                       ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                       "(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                       ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ")." DELIMITED BY SIZE INTO E-LINE
            ELSE
                STRING '    MOVE ALL X"FF" TO ' DELIMITED BY SIZE
                       VXD DELIMITED BY SPACE
                       "(" DELIMITED BY SIZE SF-TXT DELIMITED BY SPACE
                       ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ")." DELIMITED BY SIZE INTO E-LINE
            END-IF
            PERFORM EMIT
            MOVE BM-J TO BM-I
        ELSE
            ADD 1 TO BM-I
        END-IF
    END-PERFORM.

*> and/or/xor on i65..i120: split each operand (unsigned, mod 2^w) into a
*> low 64 bits (as a signed int64, so it fits BINARY-DOUBLE) and a high
*> part (< 2^56), run the byte routine on each half, and put it back
*> together. Uses TBIG, T64, BOP-A, BOP-B and BOP-R.
EMIT-WIDE-BITOP.
    EVALUATE OP
        WHEN "and" MOVE "CBL_AND" TO WB-RTN
        WHEN "or"  MOVE "CBL_OR"  TO WB-RTN
        WHEN "xor" MOVE "CBL_XOR" TO WB-RTN
    END-EVALUATE
    MOVE X1 TO WB-X
    MOVE "BOP-A" TO WB-LO
    MOVE "BOP-R" TO WB-HI
    PERFORM EMIT-WIDE-SPLIT
    MOVE X2 TO WB-X
    MOVE "BOP-B" TO WB-LO
    MOVE "T64" TO WB-HI
    PERFORM EMIT-WIDE-SPLIT
    MOVE SPACES TO E-LINE
    STRING '    CALL "' DELIMITED BY SIZE WB-RTN DELIMITED BY SPACE
           '" USING BOP-A BOP-B BY VALUE 8.' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING '    CALL "' DELIMITED BY SIZE WB-RTN DELIMITED BY SPACE
           '" USING BOP-R T64 BY VALUE 8.' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE TBIG = T64 * 18446744073709551616" TO E-LINE
    PERFORM EMIT
    MOVE "        + FUNCTION MOD(BOP-B, 18446744073709551616)." TO E-LINE
    PERFORM EMIT
    PERFORM EMIT-WRAP-TBIG.

*> WB-X (a wide value) -> WB-LO (low 64 bits, signed) and WB-HI (the rest)
EMIT-WIDE-SPLIT.
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE TBIG = FUNCTION MOD(" DELIMITED BY SIZE
           WB-X DELIMITED BY SPACE ", " DELIMITED BY SIZE
           FULL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE " DELIMITED BY SIZE WB-HI DELIMITED BY SPACE
           " = (TBIG - FUNCTION MOD(TBIG, 18446744073709551616))"
           DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "        / 18446744073709551616." TO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE " DELIMITED BY SIZE WB-LO DELIMITED BY SPACE
           " = FUNCTION MOD(TBIG + 9223372036854775808, 18446744073709551616)"
           DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "        - 9223372036854775808." TO E-LINE
    PERFORM EMIT.

*> ---------------------------------------------------------------- icmp
*> A(1)=pred A(2)=type A(3)=lhs A(4)=rhs
DO-ICMP.
    MOVE A(2) TO TY
    PERFORM TYPE-WIDTH
    MOVE "N" TO UNSIGNED-CMP
    EVALUATE A(1)
        WHEN "eq"  MOVE "="     TO COP
        WHEN "ne"  MOVE "NOT =" TO COP
        WHEN "slt" MOVE "<"     TO COP
        WHEN "sle" MOVE "<="    TO COP
        WHEN "sgt" MOVE ">"     TO COP
        WHEN "sge" MOVE ">="    TO COP
        WHEN "ult" MOVE "<"     TO COP MOVE "Y" TO UNSIGNED-CMP
        WHEN "ule" MOVE "<="    TO COP MOVE "Y" TO UNSIGNED-CMP
        WHEN "ugt" MOVE ">"     TO COP MOVE "Y" TO UNSIGNED-CMP
        WHEN "uge" MOVE ">="    TO COP MOVE "Y" TO UNSIGNED-CMP
        WHEN OTHER
            MOVE "unknown icmp predicate" TO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE A(4) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X2
    MOVE SPACES TO E-LINE
    *> unsigned order on canonical signed values, with no FUNCTION MOD (a
    *> GMP division): a nonnegative value is below every negative one, and
    *> values of the same sign compare as they are. Any width, wide too.
    IF UNSIGNED-CMP = "Y" AND TW > 1
        MOVE SPACES TO UC-A
        MOVE SPACES TO UC-B
        IF A(1) = "ult" OR A(1) = "ule"
            STRING X1 DELIMITED BY SPACE " >= 0 AND " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE " < 0" DELIMITED BY SIZE INTO UC-A
        ELSE
            STRING X1 DELIMITED BY SPACE " < 0 AND " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE " >= 0" DELIMITED BY SIZE INTO UC-A
        END-IF
        STRING X1 DELIMITED BY SPACE " >= 0 AND " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE " >= 0 OR " DELIMITED BY SIZE
               X1 DELIMITED BY SPACE " < 0 AND " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE " < 0" DELIMITED BY SIZE INTO UC-B
        STRING "    IF (" DELIMITED BY SIZE UC-A DELIMITED BY "  "
               ") OR ((" DELIMITED BY SIZE UC-B DELIMITED BY "  "
               ") AND " DELIMITED BY SIZE X1 DELIMITED BY SPACE " " DELIMITED BY SIZE
               COP DELIMITED BY "  " " " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE ")" DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        PERFORM EMIT-BOOL-TAIL
        EXIT PARAGRAPH
    END-IF
    IF UNSIGNED-CMP = "Y"
        STRING "    IF FUNCTION MOD(" DELIMITED BY SIZE
               X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ") " DELIMITED BY SIZE
               COP DELIMITED BY "  " " FUNCTION MOD(" DELIMITED BY SIZE
               X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ")" DELIMITED BY SIZE
               INTO E-LINE
    ELSE
        STRING "    IF " DELIMITED BY SIZE
               X1 DELIMITED BY SPACE " " DELIMITED BY SIZE
               COP DELIMITED BY "  " " " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE INTO E-LINE
    END-IF
    PERFORM EMIT
    PERFORM EMIT-BOOL-TAIL.

*> "  MOVE 1 TO DX ELSE MOVE 0 TO DX END-IF."  (closes an IF from above)
EMIT-BOOL-TAIL.
    MOVE SPACES TO E-LINE
    STRING "        MOVE CC-ONE TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> -------------------------------------------------------------- select
*> A = i1 c, T a, T b
DO-SELECT.
    MOVE A(3) TO FCTX
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO X1
    MOVE A(4) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M1
    MOVE A(6) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M2
    MOVE SPACES TO SEL-COND
    STRING X1 DELIMITED BY SPACE " NOT = 0" DELIMITED BY SIZE INTO SEL-COND
    PERFORM EMIT-SELECT-MOVES.

*> "IF SEL-COND, DX := M1, else DX := M2", with a narrow variant that puts
*> other constants than 0, 1 and -1 in as bytes (MOVE-SRC-TXT)
EMIT-SELECT-MOVES.
    MOVE "N" TO NV-WANT
    IF DX(1:2) = "V("
        MOVE M1 TO MS-SRC
        PERFORM IS-LITERAL
        IF MS-LIT = "Y" AND M1 NOT = "0" AND M1 NOT = "1" AND M1 NOT = "-1"
            MOVE "Y" TO NV-WANT
        END-IF
        MOVE M2 TO MS-SRC
        PERFORM IS-LITERAL
        IF MS-LIT = "Y" AND M2 NOT = "0" AND M2 NOT = "1" AND M2 NOT = "-1"
            MOVE "Y" TO NV-WANT
        END-IF
    END-IF
    PERFORM NARROW-START
    IF NV-ON = "Y"
        MOVE "Y" TO MS-NARROW
        PERFORM EMIT-SELECT-PAIR
        MOVE "N" TO MS-NARROW
    END-IF
    PERFORM NARROW-ELSE
    PERFORM EMIT-SELECT-PAIR
    PERFORM NARROW-END.

EMIT-SELECT-PAIR.
    MOVE DX TO MS-DST
    MOVE M1 TO MS-SRC
    PERFORM MOVE-SRC-TXT
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE SEL-COND DELIMITED BY "  "
           INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        " DELIMITED BY SIZE MS-TXT DELIMITED BY "  "
           INTO E-LINE
    PERFORM EMIT
    MOVE M2 TO MS-SRC
    PERFORM MOVE-SRC-TXT
    MOVE SPACES TO E-LINE
    STRING "        ELSE " DELIMITED BY SIZE MS-TXT DELIMITED BY "  "
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> -------------------------------------------------------------- floats
*> TY -> FW (32/64) and FHALF-TXT (the sign bit, as a number)
FTYPE-WIDTH.
    EVALUATE TY
        WHEN "float"
            MOVE 32 TO FW
            MOVE "2147483648" TO FHALF-TXT
        WHEN "double"
            MOVE 64 TO FW
            MOVE "9223372036854775808" TO FHALF-TXT
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported floating type: " DELIMITED BY SIZE
                   TY DELIMITED BY SPACE
                   " (only float and double)" DELIMITED BY SIZE
                   INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> CALL "cobolc_fop" with FO-OP, FO-PRED, FO-A, FO-B, FO-W, FO-W2; the
*> result lands in DX. Blank/zero inputs are not set.
EMIT-FOP.
    MOVE SPACES TO E-LINE
    STRING '    MOVE "' DELIMITED BY SIZE FO-OP DELIMITED BY SIZE
           '" TO FOP-OP.' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    IF FO-PRED NOT = SPACES
        MOVE SPACES TO E-LINE
        STRING '    MOVE "' DELIMITED BY SIZE FO-PRED DELIMITED BY SIZE
               '" TO FOP-PRED.' DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE FO-A DELIMITED BY SPACE
           " TO FOP-A." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    IF FO-B NOT = SPACES
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE FO-B DELIMITED BY SPACE
               " TO FOP-B." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    MOVE FO-W TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " TO FOP-W." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    IF FO-W2 NOT = 0
        MOVE FO-W2 TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               " TO FOP-W2." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    MOVE '    CALL "cobolc_fop" USING FOP-BLOCK.' TO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE FOP-R TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> fadd/fsub/fmul/fdiv/frem T a, b
DO-FBINOP.
    MOVE A(1) TO TY FCTX
    PERFORM FTYPE-WIDTH
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO FO-A
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO FO-B
    EVALUATE OP
        WHEN "fadd" MOVE "ADD" TO FO-OP
        WHEN "fsub" MOVE "SUB" TO FO-OP
        WHEN "fmul" MOVE "MUL" TO FO-OP
        WHEN "fdiv" MOVE "DIV" TO FO-OP
        WHEN "frem" MOVE "REM" TO FO-OP
    END-EVALUATE
    MOVE SPACES TO FO-PRED
    MOVE FW TO FO-W
    MOVE 0 TO FO-W2
    PERFORM EMIT-FOP.

*> fneg flips the sign bit. With canonical signed bits that is +/- 2^(w-1).
DO-FNEG.
    MOVE A(1) TO TY FCTX
    PERFORM FTYPE-WIDTH
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE OPE DELIMITED BY SPACE
           " < 0 COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " = " DELIMITED BY SIZE OPE DELIMITED BY SPACE
           " + " DELIMITED BY SIZE FHALF-TXT DELIMITED BY SPACE
           " ELSE COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " = " DELIMITED BY SIZE OPE DELIMITED BY SPACE
           " - " DELIMITED BY SIZE FHALF-TXT DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> fcmp pred T a, b
DO-FCMP.
    MOVE A(2) TO TY FCTX
    PERFORM FTYPE-WIDTH
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO FO-A
    MOVE A(4) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO FO-B
    MOVE "CMP" TO FO-OP
    MOVE A(1)(1:3) TO FO-PRED
    MOVE FW TO FO-W
    MOVE 0 TO FO-W2
    PERFORM EMIT-FOP.

*> sitofp/uitofp/fptosi/fptoui/fpext/fptrunc fromT v to toT
DO-FCAST.
    MOVE A(1) TO FCTX
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO FO-A
    MOVE SPACES TO FO-B FO-PRED
    EVALUATE OP
        WHEN "sitofp" WHEN "uitofp"
            IF OP = "sitofp" MOVE "S2F" TO FO-OP ELSE MOVE "U2F" TO FO-OP END-IF
            MOVE A(4) TO TY
            PERFORM FTYPE-WIDTH
            MOVE FW TO FO-W
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            MOVE TW TO FO-W2
        WHEN "fptosi" WHEN "fptoui"
            IF OP = "fptosi" MOVE "F2S" TO FO-OP ELSE MOVE "F2U" TO FO-OP END-IF
            MOVE A(1) TO TY
            PERFORM FTYPE-WIDTH
            MOVE FW TO FO-W
            MOVE A(4) TO TY
            PERFORM TYPE-WIDTH
            MOVE TW TO FO-W2
        WHEN OTHER
            MOVE "CNV" TO FO-OP
            MOVE A(1) TO TY
            PERFORM FTYPE-WIDTH
            MOVE FW TO FO-W
            MOVE A(4) TO TY
            PERFORM FTYPE-WIDTH
            MOVE FW TO FO-W2
    END-EVALUATE
    PERFORM EMIT-FOP.

*> ------------------------------------------------- aggregates of two
*> {T, i1} results (overflow intrinsics, cmpxchg) live in two slots:
*> element 0 in the value's own slot, element k in "%name#k".
COMPANION-SLOT.
    MOVE SPACES TO LK-NAME
    STRING DST DELIMITED BY SPACE "#1" DELIMITED BY SIZE INTO LK-NAME
    PERFORM FIND-LOCAL
    MOVE LK-VAL TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO X3
    STRING "V(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")" DELIMITED BY SIZE INTO X3.

*> cmpxchg ptr p, T cmp, T new ...: single-threaded, so just do it.
DO-CMPXCHG.
    MOVE A(3) TO TS-TY
    PERFORM TYPE-SIZE
    PERFORM SET-PUN-REGS
    MOVE M1 TO PN1
    MOVE M2 TO PN2
    MOVE SZ-TXT TO PSZ
    PERFORM COMPANION-SLOT
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE A(4) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X2
    MOVE A(6) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M1
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE PSZ DELIMITED BY SPACE
           ") TO " DELIMITED BY SIZE PN2 DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE PN1 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " = " DELIMITED BY SIZE X2 DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE PN1 DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        MOVE " DELIMITED BY SIZE PN2 DELIMITED BY SPACE
           " TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE PSZ DELIMITED BY SPACE
           ")" DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        MOVE CC-ONE TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> llvm.{s,u}{add,sub,mul}.with.overflow.iN -> result and overflow bit
DO-OVERFLOW.
    MOVE SPLIT-TY(1) TO HG-TY
    PERFORM HUGE-OF
    IF HG-W > 0
        PERFORM HUGE-OVERFLOW
        EXIT PARAGRAPH
    END-IF
    MOVE SPLIT-TY(1) TO TY
    PERFORM TYPE-WIDTH
    PERFORM COMPANION-SLOT
    MOVE SPLIT-VAL(1) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE SPLIT-VAL(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X2
    EVALUATE CALLEE(7:3)
        WHEN "add" MOVE " + " TO COP
        WHEN "sub" MOVE " - " TO COP
        WHEN "mul" MOVE " * " TO COP
    END-EVALUATE
    MOVE SPACES TO E-LINE
    IF CALLEE(6:1) = "u" AND CALLEE(7:3) = "mul" AND TW >= 32
        *> ua * ub can reach 2^(2w): past 38 digits for w = 64. Overflow
        *> iff ua > 0 and ub > (2^w - 1) / ua; the low w bits are those of
        *> the signed product, which fits (|a*b| <= 2^126).
        MOVE TP2(TW + 1) TO P2-ED
        COMPUTE P2-K = 0
        MOVE FUNCTION TRIM(P2-ED) TO UM-MAX
        *> 2^w - 1, as text, computed here (cobc would fold "2^w - 1" in 64 bits)
        PERFORM DEC-TEXT
        STRING "    IF FUNCTION MOD(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
               ", " DELIMITED BY SIZE FULL-TXT DELIMITED BY SPACE
               ") NOT = 0 AND FUNCTION MOD(" DELIMITED BY SIZE
               X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ") >" DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "        FUNCTION INTEGER(" DELIMITED BY SIZE
               UM-MAX DELIMITED BY SPACE " / FUNCTION MOD(" DELIMITED BY SIZE
               X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE "))" DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "        MOVE CC-ONE TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
               " ELSE MOVE ZERO TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
               " END-IF." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "    COMPUTE TBIG = " DELIMITED BY SIZE X1 DELIMITED BY SPACE
               " * " DELIMITED BY SIZE X2 DELIMITED BY SPACE INTO E-LINE
        PERFORM EMIT
        PERFORM EMIT-SIZE-ERROR
        PERFORM EMIT-WRAP-TBIG
        EXIT PARAGRAPH
    END-IF
    IF CALLEE(6:1) = "u"
        STRING "    COMPUTE TBIG = FUNCTION MOD(" DELIMITED BY SIZE
               X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ")" DELIMITED BY SIZE
               COP DELIMITED BY SIZE "FUNCTION MOD(" DELIMITED BY SIZE
               X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
               INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "    IF TBIG < 0 OR TBIG >= " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE INTO E-LINE
    ELSE
        *> a wide signed product can pass 38 digits: loudly, never silently
        STRING "    COMPUTE TBIG = " DELIMITED BY SIZE
               X1 DELIMITED BY SPACE COP DELIMITED BY SIZE
               X2 DELIMITED BY SPACE INTO E-LINE
        PERFORM EMIT
        PERFORM EMIT-SIZE-ERROR
        MOVE SPACES TO E-LINE
        STRING "    IF TBIG < -" DELIMITED BY SIZE
               HALF-TXT DELIMITED BY SPACE " OR TBIG >= " DELIMITED BY SIZE
               HALF-TXT DELIMITED BY SPACE INTO E-LINE
    END-IF
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        MOVE CC-ONE TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM EMIT-WRAP-TBIG.

*> ends the COMPUTE in E-LINE's predecessor: a TBIG overflow stops the
*> program, naming the function (the C name, as far as 40 characters go)
EMIT-SIZE-ERROR.
    MOVE SPACES TO E-LINE
    STRING '        ON SIZE ERROR DISPLAY "cobolc: >38-digit intermediate in '
           DELIMITED BY SIZE FN-NAME(1:40) DELIMITED BY SPACE
           '"' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "            UPON SYSERR STOP RUN END-COMPUTE." TO E-LINE
    PERFORM EMIT.

*> UM-MAX (decimal digits of a power of two, no sign) -> the number minus 1
DEC-TEXT.
    MOVE FUNCTION LENGTH(FUNCTION TRIM(UM-MAX)) TO P2-K
    PERFORM UNTIL P2-K < 1
        IF UM-MAX(P2-K:1) = "0"
            MOVE "9" TO UM-MAX(P2-K:1)
            SUBTRACT 1 FROM P2-K
        ELSE
            MOVE FUNCTION CHAR(FUNCTION ORD(UM-MAX(P2-K:1)) - 1) TO UM-MAX(P2-K:1)
            EXIT PERFORM
        END-IF
    END-PERFORM.

*> --------------------------------------------------------------- casts
*> A = fromT v "to" toT
DO-CAST.
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M1
    MOVE OPE TO X1
    EVALUATE OP
        WHEN "zext"
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            IF TW = 1
                PERFORM EMIT-MOVE-M1-DX
            ELSE IF FN-WIDE = "N" AND (TW = 8 OR TW = 16 OR TW = 32)
                *> the low bytes into a zeroed 8-byte field: memcpy, no GMP.
                *> Narrow: straight into the zeroed slot.
                IF M1(1:2) = "V(" AND DX(1:2) = "V("
                    MOVE "Y" TO NV-WANT
                ELSE
                    MOVE "N" TO NV-WANT
                END-IF
                PERFORM NARROW-START
                IF NV-ON = "Y"
                    MOVE DX TO MS-SRC
                    PERFORM MAKE-VX
                    MOVE VXS TO VXD
                    MOVE M1 TO MS-SRC
                    PERFORM MAKE-VX
                    COMPUTE NUM-VAL = TW / 8
                    PERFORM ED-NUM
                    MOVE SPACES TO E-LINE
                    STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE
                           VXD DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
                    PERFORM EMIT
                    MOVE SPACES TO E-LINE
                    STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ")." DELIMITED BY SIZE INTO E-LINE
                    PERFORM EMIT
                END-IF
                PERFORM NARROW-ELSE
                MOVE SPACES TO E-LINE
                STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                       " TO T64." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE "    MOVE LOW-VALUES TO T64XB." TO E-LINE
                PERFORM EMIT
                COMPUTE NUM-VAL = TW / 8
                PERFORM ED-NUM
                MOVE SPACES TO E-LINE
                STRING "    MOVE T64B(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ") TO T64XB(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ")." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE SPACES TO E-LINE
                STRING "    MOVE T64X TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                PERFORM NARROW-END
            ELSE
                MOVE SPACES TO E-LINE
                STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       " = FUNCTION MOD(" DELIMITED BY SIZE
                       X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                       FULL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
            END-IF END-IF
        WHEN "sext"
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            IF TW = 1
                MOVE SPACES TO E-LINE
                STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                       " NOT = 0 MOVE CC-MONE TO " DELIMITED BY SIZE
                       DX DELIMITED BY SPACE " ELSE MOVE ZERO TO " DELIMITED BY SIZE
                       DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
            ELSE
                PERFORM EMIT-MOVE-M1-DX
            END-IF
        WHEN "trunc"
            MOVE A(4) TO TY
            PERFORM TYPE-WIDTH
            IF FN-WIDE = "N" AND (TW = 8 OR TW = 16 OR TW = 32)
                *> the low bytes, read back as signed: two's complement.
                *> Narrow: the low bytes of the slot, sign-extended.
                IF M1(1:2) = "V(" AND DX(1:2) = "V("
                    MOVE "Y" TO NV-WANT
                ELSE
                    MOVE "N" TO NV-WANT
                END-IF
                PERFORM NARROW-START
                IF NV-ON = "Y"
                    MOVE DX TO MS-SRC
                    PERFORM MAKE-VX
                    MOVE VXS TO VXD
                    MOVE M1 TO MS-SRC
                    PERFORM MAKE-VX
                    COMPUTE SF-NB = TW / 8
                    MOVE SF-NB TO NUM-VAL
                    PERFORM ED-NUM
                    MOVE SPACES TO E-LINE
                    STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ") TO " DELIMITED BY SIZE VXD DELIMITED BY SPACE
                           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ")." DELIMITED BY SIZE INTO E-LINE
                    PERFORM EMIT
                    MOVE VXD TO SF-VX
                    PERFORM EMIT-SIGN-FILL
                END-IF
                PERFORM NARROW-ELSE
                MOVE SPACES TO E-LINE
                STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                       " TO T64." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE TW TO LOWB-W
                PERFORM EMIT-LOW-BYTES-T64
                PERFORM NARROW-END
                EXIT PARAGRAPH
            END-IF
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " TO TBIG." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            PERFORM EMIT-WRAP-TBIG
        WHEN OTHER
            PERFORM EMIT-MOVE-M1-DX
    END-EVALUATE.

EMIT-MOVE-M1-DX.
    MOVE M1 TO MS-SRC
    MOVE DX TO MS-DST
    PERFORM MOVE-SRC-TXT
    MOVE SPACES TO E-LINE
    STRING "    " DELIMITED BY SIZE MS-TXT DELIMITED BY "  "
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> -------------------------------------------------------------- memory
*> alloca T [, align N]  -> carve TS-SIZE bytes off the emulated stack
*> alloca T [, iN count] [, align A]. A count (a VLA, or alloca(n) in C)
*> multiplies the size; the frame restores CC-SP on return, and clang
*> brackets loop-scoped VLAs with llvm.stacksave/stackrestore.
DO-ALLOCA.
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    MOVE TS-SIZE TO AC-ESIZE
    MOVE SPACES TO AC-COUNT
    IF AN >= 3 AND A(2) NOT = "align"
        MOVE A(3) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE OPE TO AC-COUNT
        MOVE AC-ESIZE TO TS-SIZE
    END-IF
    MOVE 8 TO ALIGN-N
    PERFORM VARYING K FROM 1 BY 1 UNTIL K >= AN
        IF A(K) = "align"
            MOVE FUNCTION NUMVAL(A(K + 1)) TO ALIGN-N
        END-IF
    END-PERFORM
    *> CC-SP is 16-byte aligned whenever a function is entered, and stays
    *> so: everything below keeps it that way. So the run of allocas at the
    *> top of a function is laid out now, at compile time, as offsets from
    *> that aligned entry SP: no FUNCTION MOD (which goes through GMP) on
    *> every call. Those MODs were 10,213 of DOOM's 13,307.
    IF AP-ACTIVE = "Y" AND AC-COUNT = SPACES AND ALIGN-N <= 16
        COMPUTE AP-NEW = AP-OFF + TS-SIZE + ALIGN-N - 1
        COMPUTE AP-NEW = AP-NEW - FUNCTION MOD(AP-NEW, ALIGN-N)
        IF AP-NEW > AP-OFF
            COMPUTE NUM-VAL = AP-NEW - AP-OFF
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        END-IF
        MOVE AP-NEW TO AP-OFF
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-SP TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    IF AP-ACTIVE = "Y"
        PERFORM END-ALLOCA-PROLOGUE
    END-IF
    *> anywhere else: align at run time, to at least 16
    IF ALIGN-N < 16
        MOVE 16 TO ALIGN-N
    END-IF
    MOVE TS-SIZE TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO SZ-TXT
    MOVE ALIGN-N TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO AL-TXT
    MOVE SPACES TO E-LINE
    IF AC-COUNT = SPACES
        STRING "    SUBTRACT " DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
               " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    ELSE
        STRING "    COMPUTE CC-SP = CC-SP - " DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
               " * " DELIMITED BY SIZE AC-COUNT DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE CC-SP = CC-SP - FUNCTION MOD(CC-SP, " DELIMITED BY SIZE
           AL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-SP TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> the first instruction that isn't an alloca: round the frame to 16 bytes,
*> so whatever this function calls is entered with an aligned CC-SP
END-ALLOCA-PROLOGUE.
    MOVE "N" TO AP-ACTIVE
    COMPUTE AP-NEW = AP-OFF + 15 - FUNCTION MOD(AP-OFF + 15, 16)
    IF AP-NEW > AP-OFF
        COMPUTE NUM-VAL = AP-NEW - AP-OFF
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

*> load T, ptr p
DO-LOAD.
    MOVE A(1) TO TY
    IF TY(1:1) = "{" OR TY(1:1) = "%" OR TY(1:1) = "[" OR TY(1:2) = "<{"
       OR (TY(1:1) = "<" AND TY(2:1) IS NUMERIC)
        PERFORM DO-AGG-LOAD
        EXIT PARAGRAPH
    END-IF
    PERFORM REJECT-AGGREGATE
    *> resolve first: a constant-GEP operand runs TYPE-SIZE itself
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    PERFORM SET-PUN-REGS
    IF M1 = "WIDE"
        PERFORM EMIT-WIDE-LOAD
        EXIT PARAGRAPH
    END-IF
    PERFORM ODD-WIDTH
    IF OW-SB > 0
        *> an odd-width integer (i24, i40, ...: clang's bitfield
        *> containers) reads only its store size, ceil(N/8) bytes, not
        *> its allocation size, then sign-extends from bit N-1. Reading 8
        *> bytes for an i40 picked up the next array element (Csmith).
        MOVE "    MOVE LOW-VALUES TO T64B." TO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
               " + 1:" DELIMITED BY SIZE OW-SB-TXT DELIMITED BY SPACE
               ") TO T64B(1:" DELIMITED BY SIZE OW-SB-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE "    MOVE T64 TO TBIG." TO E-LINE
        PERFORM EMIT
        PERFORM EMIT-WRAP-TBIG
        EXIT PARAGRAPH
    END-IF
    *> narrow: the bytes straight into the slot, then sign-extended
    IF DX(1:2) = "V("
        MOVE "Y" TO NV-WANT
    ELSE
        MOVE "N" TO NV-WANT
    END-IF
    PERFORM NARROW-START
    IF NV-ON = "Y"
        MOVE DX TO MS-SRC
        PERFORM MAKE-VX
        MOVE SPACES TO E-LINE
        IF SZ-TXT = "8"
            STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " + 1:8) TO " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        ELSE
            STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
                   ") TO " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            EVALUATE SZ-TXT
                WHEN "1" MOVE 1 TO SF-NB
                WHEN "2" MOVE 2 TO SF-NB
                WHEN OTHER MOVE 4 TO SF-NB
            END-EVALUATE
            MOVE VXS TO SF-VX
            PERFORM EMIT-SIGN-FILL
        END-IF
    END-IF
    PERFORM NARROW-ELSE
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
           ") TO " DELIMITED BY SIZE M2 DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM NARROW-END.

*> store T v, ptr p
DO-STORE.
    MOVE A(1) TO TY
    IF TY(1:1) = "{" OR TY(1:1) = "%" OR TY(1:1) = "[" OR TY(1:2) = "<{"
       OR (TY(1:1) = "<" AND TY(2:1) IS NUMERIC)
        PERFORM DO-AGG-STORE
        EXIT PARAGRAPH
    END-IF
    PERFORM REJECT-AGGREGATE
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    PERFORM SET-PUN-REGS
    MOVE A(1) TO FCTX
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO X3
    MOVE A(4) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    IF M1 = "WIDE"
        PERFORM EMIT-WIDE-STORE
        EXIT PARAGRAPH
    END-IF
    PERFORM ODD-WIDTH
    IF OW-SB > 0
        *> write only the store size: the rest belongs to someone else
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE X3 DELIMITED BY SPACE
               " TO T64." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "    MOVE T64B(1:" DELIMITED BY SIZE OW-SB-TXT DELIMITED BY SPACE
               ") TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
               " + 1:" DELIMITED BY SIZE OW-SB-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    PERFORM EMIT-STORE-X3.

*> CC-MEM(X1 + 1:SZ-TXT) := X3 (a slot or a constant; X1 may hold spaces,
*> "CC-SP + 8"), M1/M2 the punning
*> registers for the size (SET-PUN-REGS)
EMIT-STORE-X3.
    *> a constant: its bytes, as an X"..." literal (any slots)
    MOVE X3 TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "Y"
        MOVE X3 TO LH-SRC
        EVALUATE SZ-TXT
            WHEN "1" MOVE 1 TO LH-NB
            WHEN "2" MOVE 2 TO LH-NB
            WHEN "4" MOVE 4 TO LH-NB
            WHEN OTHER MOVE 8 TO LH-NB
        END-EVALUATE
        PERFORM LIT-HEX
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE LH-TXT DELIMITED BY SPACE
               " TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY "  "
               " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    *> narrow: the slot's low bytes are the value's bytes
    IF X3(1:2) = "V("
        MOVE "Y" TO NV-WANT
    ELSE
        MOVE "N" TO NV-WANT
    END-IF
    PERFORM NARROW-START
    IF NV-ON = "Y"
        PERFORM MAKE-VX
        MOVE SPACES TO E-LINE
        IF SZ-TXT = "8"
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   " TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY "  "
                   " + 1:8)." DELIMITED BY SIZE INTO E-LINE
        ELSE
            STRING "    MOVE " DELIMITED BY SIZE VXS DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
                   ") TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY "  "
                   " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-IF
    PERFORM NARROW-ELSE
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
           " TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY "  "
           " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM NARROW-END.

*> i65..i120 live in 16 bytes: low 64 bits, then the (signed) rest.
EMIT-WIDE-LOAD.
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:8) TO T64B." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE TBIG = FUNCTION MOD(T64, 18446744073709551616)." TO E-LINE
    PERFORM EMIT
    *> the high part: only the store size's remaining ceil(N/8) - 8 bytes.
    *> Reading all 8 picked up the next global's bytes, and T64 * 2^64 then
    *> overflowed TBIG's 38 digits, silently (Csmith, an i72 bitfield).
    MOVE A(1) TO TY
    PERFORM TYPE-WIDTH
    COMPUTE OW-SB = (TW + 7) / 8 - 8
    MOVE OW-SB TO NUM-VAL
    PERFORM ED-NUM
    MOVE "    MOVE LOW-VALUES TO T64B." TO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 9:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ") TO T64B(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE TBIG = TBIG + T64 * 18446744073709551616." TO E-LINE
    PERFORM EMIT
    PERFORM EMIT-WRAP-TBIG.

EMIT-WIDE-STORE.
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " TO TBIG." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE T64 = FUNCTION MOD(TBIG + 9223372036854775808," TO E-LINE
    PERFORM EMIT
    MOVE "        18446744073709551616) - 9223372036854775808." TO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE T64B TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:8)." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE T64 = (TBIG - FUNCTION MOD(TBIG, 18446744073709551616))"
        TO E-LINE
    PERFORM EMIT
    MOVE "        / 18446744073709551616." TO E-LINE
    PERFORM EMIT
    *> the high part: only up to the store size (an i72 is 9 bytes, not 16)
    MOVE A(1) TO TY
    PERFORM TYPE-WIDTH
    COMPUTE OW-SB = (TW + 7) / 8 - 8
    MOVE OW-SB TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE T64B(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ") TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 9:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> A(1) an integer type of odd width (not i1/i8/i16/i32/i64) up to i64
*> -> OW-SB (its store size, ceil(N/8) bytes) and OW-SB-TXT; else 0.
*> Leaves TW/HALF-TXT/FULL-TXT set for EMIT-WRAP-TBIG.
ODD-WIDTH.
    MOVE 0 TO OW-SB
    MOVE A(1) TO TY
    IF TY(1:1) NOT = "i" OR TY = "i1" OR TY = "i8" OR TY = "i16" OR TY = "i32"
       OR TY = "i64" OR FUNCTION TEST-NUMVAL(TY(2:)) NOT = 0
        EXIT PARAGRAPH
    END-IF
    PERFORM TYPE-WIDTH
    IF TW > 64
        EXIT PARAGRAPH
    END-IF
    COMPUTE OW-SB = (TW + 7) / 8
    MOVE OW-SB TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO OW-SB-TXT.

*> ------------------------------------------- aggregates as SSA values
*> A struct or array value lives in one slot per scalar LEAF, in layout
*> order, nested structs and arrays flattened: leaf 0 in %v itself, leaf k
*> in "%v#k" (so an overflow intrinsic's {T, i1} is just a two-leaf
*> aggregate). An i128 leaf has a VH slot, like any huge value.
*> extractvalue/insertvalue pick ranges of leaves; load/store move each
*> leaf to or from its offset; a by-value aggregate argument or result
*> travels through memory (a copy on the stack, its address in a register).

*> FL-IN (a type) -> FL-COUNT leaves; FL-MODE "S" also fills LF-*.
*> Iterative (paragraphs can't recurse): a stack of open structs/arrays.
FLATTEN.
    MOVE 0 TO FL-COUNT
    MOVE 1 TO FL-D
    MOVE FL-IN TO FL-TY(1)
    MOVE 0 TO FL-BASE(1)
    MOVE SPACE TO FL-KIND(1)
    PERFORM UNTIL FL-D = 0
        IF FL-KIND(FL-D) = SPACE
            PERFORM FL-OPEN
        ELSE
            IF FL-I(FL-D) < FL-N(FL-D)
                ADD 1 TO FL-I(FL-D)
                IF FL-D >= 32
                    MOVE "cobolc: an aggregate nested over 32 deep" TO FATAL-MSG
                    PERFORM FATAL
                END-IF
                IF FL-KIND(FL-D) = "S"
                    MOVE ST-FTY(FL-SIDX(FL-D), FL-I(FL-D)) TO FL-TY(FL-D + 1)
                    COMPUTE FL-BASE(FL-D + 1) = FL-BASE(FL-D)
                        + ST-FOFF(FL-SIDX(FL-D), FL-I(FL-D))
                ELSE
                    MOVE FL-ETY(FL-D) TO FL-TY(FL-D + 1)
                    COMPUTE FL-BASE(FL-D + 1) = FL-BASE(FL-D)
                        + (FL-I(FL-D) - 1) * FL-ESZ(FL-D)
                END-IF
                ADD 1 TO FL-D
                MOVE SPACE TO FL-KIND(FL-D)
            ELSE
                SUBTRACT 1 FROM FL-D
            END-IF
        END-IF
    END-PERFORM
    IF FL-MODE = "S"
        MOVE FL-COUNT TO LF-N
    END-IF.

FL-OPEN.
    MOVE FL-TY(FL-D) TO FL-T
    EVALUATE TRUE
        WHEN FL-T(1:1) = "{" OR FL-T(1:1) = "%" OR FL-T(1:2) = "<{"
            MOVE FL-T TO TS-TY
            PERFORM TYPE-SIZE
            MOVE FL-T TO FS-NAME
            PERFORM FIND-STRUCT
            IF FS-IDX = 0
                MOVE "cobolc: an aggregate value of an unknown struct type" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE "S" TO FL-KIND(FL-D)
            MOVE FS-IDX TO FL-SIDX(FL-D)
            MOVE ST-NF(FS-IDX) TO FL-N(FL-D)
            MOVE 0 TO FL-I(FL-D)
        WHEN FL-T(1:1) = "["
            MOVE FL-T TO TS-TY
            PERFORM ARRAY-ELEM
            MOVE "A" TO FL-KIND(FL-D)
            MOVE TS-N TO FL-N(FL-D)
            MOVE TS-ELEM TO FL-ETY(FL-D)
            MOVE TS-ELEM TO TS-TY
            PERFORM TYPE-SIZE
            MOVE TS-SIZE TO FL-ESZ(FL-D)
            MOVE 0 TO FL-I(FL-D)
        WHEN FL-T(1:1) = "<" AND FL-T(2:1) IS NUMERIC
            *> a vector: an array of its elements, packed
            MOVE FL-T TO TS-TY
            PERFORM ARRAY-ELEM
            MOVE "A" TO FL-KIND(FL-D)
            MOVE TS-N TO FL-N(FL-D)
            MOVE TS-ELEM TO FL-ETY(FL-D)
            IF TS-ELEM = "i1"
                MOVE 1 TO FL-ESZ(FL-D)
            ELSE
                MOVE TS-ELEM TO TS-TY
                PERFORM TYPE-SIZE
                MOVE TS-SIZE TO FL-ESZ(FL-D)
            END-IF
            MOVE 0 TO FL-I(FL-D)
        WHEN OTHER
            ADD 1 TO FL-COUNT
            IF FL-COUNT > 512
                MOVE "cobolc: an aggregate value with over 512 scalar leaves" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            IF FL-MODE = "S"
                MOVE FL-T TO LF-TY(FL-COUNT)
                MOVE FL-BASE(FL-D) TO LF-OFF(FL-COUNT)
                MOVE FL-T TO HG-TY
                PERFORM HUGE-OF
                IF HG-W > 0
                    MOVE "H" TO LF-CLS(FL-COUNT)
                ELSE
                    MOVE FL-T TO IW-TY
                    PERFORM IS-WIDE-TY
                    IF IW = "Y"
                        MOVE "W" TO LF-CLS(FL-COUNT)
                    ELSE
                        MOVE "N" TO LF-CLS(FL-COUNT)
                    END-IF
                END-IF
            END-IF
            SUBTRACT 1 FROM FL-D
    END-EVALUATE.

*> LR-CUR (an aggregate type) and the indices A(LR-K0 .. AN) -> the leaves
*> they select: LR-START (0-based), LR-CNT, and LR-CUR := their type
LEAF-RANGE.
    MOVE 0 TO LR-START
    PERFORM VARYING LR-K FROM LR-K0 BY 1 UNTIL LR-K > AN
        COMPUTE LR-IDX = FUNCTION NUMVAL(A(LR-K))
        IF LR-CUR(1:1) = "[" OR (LR-CUR(1:1) = "<" AND LR-CUR(2:1) IS NUMERIC)
            MOVE LR-CUR TO TS-TY
            PERFORM ARRAY-ELEM
            MOVE TS-ELEM TO LR-ELEM
            MOVE LR-ELEM TO FL-IN
            MOVE "C" TO FL-MODE
            PERFORM FLATTEN
            COMPUTE LR-START = LR-START + LR-IDX * FL-COUNT
            MOVE LR-ELEM TO LR-CUR
        ELSE
            MOVE LR-CUR TO TS-TY
            PERFORM TYPE-SIZE
            MOVE LR-CUR TO FS-NAME
            PERFORM FIND-STRUCT
            IF FS-IDX = 0 OR LR-IDX >= ST-NF(FS-IDX)
                MOVE "cobolc: extractvalue/insertvalue index out of range" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE FS-IDX TO LR-S
            PERFORM VARYING LR-J FROM 1 BY 1 UNTIL LR-J > LR-IDX
                MOVE ST-FTY(LR-S, LR-J) TO FL-IN
                MOVE "C" TO FL-MODE
                PERFORM FLATTEN
                ADD FL-COUNT TO LR-START
            END-PERFORM
            MOVE ST-FTY(LR-S, LR-IDX + 1) TO LR-CUR
        END-IF
    END-PERFORM
    MOVE LR-CUR TO FL-IN
    MOVE "C" TO FL-MODE
    PERFORM FLATTEN
    MOVE FL-COUNT TO LR-CNT.

*> name AG-SRC/AG-DST and leaf k -> OPND ("%v" or "%v#k")
LEAF-NAME-SRC.
    MOVE SPACES TO OPND
    IF AG-SK = 0
        MOVE AG-SRC TO OPND
    ELSE
        MOVE AG-SK TO NUM-VAL
        PERFORM ED-NUM
        STRING AG-SRC DELIMITED BY SPACE "#" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE INTO OPND
    END-IF.

LEAF-NAME-DST.
    MOVE SPACES TO OPND
    IF AG-DK = 0
        MOVE AG-DST TO OPND
    ELSE
        MOVE AG-DK TO NUM-VAL
        PERFORM ED-NUM
        STRING AG-DST DELIMITED BY SPACE "#" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE INTO OPND
    END-IF.

*> Leaf AG-LF of LF-* (its class and type): AGM-D := slot of AG-DST's leaf
*> AG-DK; AGM-S := AG-SRC's leaf AG-SK, or zeros for undef/poison/
*> zeroinitializer, or (AG-SCALAR = "Y") AG-SRC itself as a scalar value.
*> A literal i128 is emitted into CC-H1 first.
AG-LEAF-TEXTS.
    IF LF-CLS(AG-LF) = "H"
        MOVE "Y" TO FN-HUGE
    END-IF
    PERFORM LEAF-NAME-DST
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO AGM-D
    IF LF-CLS(AG-LF) = "H"
        MOVE OPX TO MS-SRC
        PERFORM HUGE-OPERAND
        MOVE HG-VS TO AGM-D
    END-IF
    EVALUATE TRUE
        WHEN AG-SRC = "undef" OR AG-SRC = "poison" OR AG-SRC = "zeroinitializer"
            IF LF-CLS(AG-LF) = "H"
                MOVE "LOW-VALUES" TO AGM-S
            ELSE
                MOVE "ZERO" TO AGM-S
            END-IF
        WHEN AG-SRC(1:1) = "%" OR AG-SCALAR = "Y"
            IF AG-SCALAR = "Y"
                MOVE AG-SRC TO OPND
            ELSE
                PERFORM LEAF-NAME-SRC
            END-IF
            IF LF-CLS(AG-LF) = "H"
                PERFORM HUGE-RESOLVE
                MOVE OPX TO MS-SRC
                PERFORM HUGE-OPERAND
                MOVE HG-VS TO AGM-S
            ELSE
                MOVE LF-TY(AG-LF) TO FCTX
                PERFORM RESOLVE-OPERAND
                MOVE OPX TO AGM-S
            END-IF
        WHEN AG-SRC(1:1) = "<" AND AG-SRC(2:1) NOT = "{"
            PERFORM VEC-CONST-AGMS
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "cobolc: an aggregate constant (" DELIMITED BY SIZE
                   AG-SRC DELIMITED BY SPACE
                   ") as a value; only undef, poison and zeroinitializer (ROADMAP: aggregates)"
                   DELIMITED BY SIZE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> element AG-SK of vector constant AG-SRC, as leaf AG-LF's source -> AGM-S
VEC-CONST-AGMS.
    PERFORM VEC-CONST-LEAF
    IF LF-CLS(AG-LF) = "H"
        MOVE "Y" TO FN-HUGE
        PERFORM HUGE-RESOLVE
        MOVE OPX TO MS-SRC
        PERFORM HUGE-OPERAND
        MOVE HG-VS TO AGM-S
    ELSE
        MOVE LF-TY(AG-LF) TO FCTX
        PERFORM RESOLVE-OPERAND
        MOVE OPX TO AGM-S
    END-IF.

*> AG-SRC "<i32 1, i32 -2, ...>", element AG-SK (from 0) -> OPND, its value
VEC-CONST-LEAF.
    COMPUTE VC-L = FUNCTION LENGTH(FUNCTION TRIM(AG-SRC TRAILING))
    IF AG-SRC(VC-L:1) NOT = ">"
        MOVE "a vector constant longer than 1 KB (ROADMAP 27)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE 0 TO VC-K VC-D
    MOVE "N" TO VC-Q
    MOVE 2 TO VC-S
    MOVE SPACES TO VC-E
    PERFORM VARYING VC-I FROM 2 BY 1 UNTIL VC-I > VC-L
        MOVE AG-SRC(VC-I:1) TO VC-C
        IF VC-I = VC-L OR (VC-C = "," AND VC-D = 0 AND VC-Q = "N")
            IF VC-K = AG-SK
                MOVE AG-SRC(VC-S:VC-I - VC-S) TO VC-E
                EXIT PERFORM
            END-IF
            ADD 1 TO VC-K
            COMPUTE VC-S = VC-I + 1
        ELSE
            EVALUATE TRUE
                WHEN VC-Q = "Y"
                    IF VC-C = '"'
                        MOVE "N" TO VC-Q
                    END-IF
                WHEN VC-C = '"'
                    MOVE "Y" TO VC-Q
                WHEN VC-C = "(" OR VC-C = "[" OR VC-C = "{" OR VC-C = "<"
                    ADD 1 TO VC-D
                WHEN VC-C = ")" OR VC-C = "]" OR VC-C = "}" OR VC-C = ">"
                    SUBTRACT 1 FROM VC-D
            END-EVALUATE
        END-IF
    END-PERFORM
    IF VC-E = SPACES
        MOVE "a vector constant with fewer elements than its type (ROADMAP 27)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    *> "T value": the value follows the type's first space at depth 0
    MOVE FUNCTION TRIM(VC-E) TO VC-E
    MOVE 0 TO VC-D
    MOVE SPACES TO OPND
    PERFORM VARYING VC-I FROM 1 BY 1 UNTIL VC-I > 1024
        MOVE VC-E(VC-I:1) TO VC-C
        EVALUATE TRUE
            WHEN VC-C = "(" OR VC-C = "[" OR VC-C = "{" OR VC-C = "<"
                ADD 1 TO VC-D
            WHEN VC-C = ")" OR VC-C = "]" OR VC-C = "}" OR VC-C = ">"
                SUBTRACT 1 FROM VC-D
            WHEN VC-C = SPACE AND VC-D = 0
                MOVE FUNCTION TRIM(VC-E(VC-I:)) TO OPND
                EXIT PERFORM
        END-EVALUATE
    END-PERFORM.

AG-MOVE-LEAF.
    PERFORM AG-LEAF-TEXTS
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE AGM-S DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE AGM-D DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> extractvalue AGG %v, i, j...: leaves [LR-START, +LR-CNT) of %v are the
*> result's leaves 0.. (one leaf: a scalar in DST's own slot)
DO-EXTRACTVALUE.
    MOVE A(1) TO FL-IN
    MOVE "S" TO FL-MODE
    PERFORM FLATTEN
    MOVE A(1) TO LR-CUR
    MOVE 3 TO LR-K0
    PERFORM LEAF-RANGE
    MOVE A(2) TO AG-SRC
    MOVE DST TO AG-DST
    MOVE "N" TO AG-SCALAR
    PERFORM VARYING AG-DK FROM 0 BY 1 UNTIL AG-DK >= LR-CNT
        COMPUTE AG-SK = LR-START + AG-DK
        COMPUTE AG-LF = AG-SK + 1
        PERFORM AG-MOVE-LEAF
    END-PERFORM.

*> Vectors (ROADMAP 27) are leaves like arrays, and opt's scalarizer has
*> turned element-wise operations, shuffles and variable indices into scalar
*> code before we see them; what's left is constant-index element access.
*> extractelement <N x T> %v, iK k  ==  extractvalue <N x T> %v, k
DO-EXTRACTELEMENT.
    IF AN < 4 OR FUNCTION TEST-NUMVAL(A(4)) NOT = 0
        MOVE "extractelement with a variable index (opt's scalarizer removes those: ROADMAP 27)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE A(4) TO A(3)
    MOVE 3 TO AN
    PERFORM DO-EXTRACTVALUE.

*> insertelement <N x T> %v, T %e, iK k  ==  insertvalue <N x T> %v, T %e, k
DO-INSERTELEMENT.
    IF AN < 6 OR FUNCTION TEST-NUMVAL(A(6)) NOT = 0
        MOVE "insertelement with a variable index (opt's scalarizer removes those: ROADMAP 27)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE A(6) TO A(5)
    MOVE 5 TO AN
    PERFORM DO-INSERTVALUE.

*> bitcast between a vector and an integer, or two vector shapes: store the
*> leaves, load them back as the other type, in the free space just below
*> CC-SP (nothing lives there between one instruction and the next call)
DO-VEC-BITCAST.
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    COMPUTE NUM-VAL = TS-SIZE + 15
    COMPUTE NUM-VAL = NUM-VAL - FUNCTION MOD(NUM-VAL, 16)
    PERFORM ED-NUM
    MOVE SPACES TO VB-ADDR
    STRING "CC-SP - " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE INTO VB-ADDR
    MOVE VB-ADDR TO AG-ADDR
    MOVE A(2) TO AG-VAL
    MOVE A(1) TO FL-IN
    MOVE "S" TO AG-DIR
    PERFORM AGG-MEM
    MOVE VB-ADDR TO AG-ADDR
    MOVE DST TO AG-VAL
    MOVE A(4) TO FL-IN
    MOVE "L" TO AG-DIR
    PERFORM AGG-MEM.

*> insertvalue AGG %base, T %elt, i, j...: every leaf of %base, except the
*> range the indices pick, which comes from %elt
DO-INSERTVALUE.
    MOVE A(1) TO FL-IN
    MOVE "S" TO FL-MODE
    PERFORM FLATTEN
    MOVE LF-N TO AG-NL
    MOVE A(1) TO LR-CUR
    MOVE 5 TO LR-K0
    PERFORM LEAF-RANGE
    MOVE DST TO AG-DST
    PERFORM VARYING AG-DK FROM 0 BY 1 UNTIL AG-DK >= AG-NL
        COMPUTE AG-LF = AG-DK + 1
        IF AG-DK >= LR-START AND AG-DK < LR-START + LR-CNT
            MOVE A(4) TO AG-SRC
            COMPUTE AG-SK = AG-DK - LR-START
            MOVE "N" TO AG-SCALAR
            IF A(3)(1:1) NOT = "{" AND A(3)(1:1) NOT = "%" AND A(3)(1:1) NOT = "["
               AND A(3)(1:1) NOT = "<"
                MOVE "Y" TO AG-SCALAR
            END-IF
            IF A(4) = "undef" OR A(4) = "poison" OR A(4) = "zeroinitializer"
                MOVE "N" TO AG-SCALAR
            END-IF
        ELSE
            MOVE A(2) TO AG-SRC
            MOVE AG-DK TO AG-SK
            MOVE "N" TO AG-SCALAR
        END-IF
        PERFORM AG-MOVE-LEAF
    END-PERFORM.

*> select i1 %c, AGG %a, AGG %b (or freeze AGG %a: AG-SRC2 spaces)
DO-AGG-SELECT.
    MOVE A(3) TO FL-IN
    MOVE "S" TO FL-MODE
    PERFORM FLATTEN
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO AG-COND
    MOVE DST TO AG-DST
    MOVE "N" TO AG-SCALAR
    PERFORM VARYING AG-DK FROM 0 BY 1 UNTIL AG-DK >= LF-N
        COMPUTE AG-LF = AG-DK + 1
        MOVE AG-DK TO AG-SK
        MOVE A(6) TO AG-SRC
        PERFORM AG-LEAF-TEXTS
        MOVE AGM-S TO AGM-S2
        MOVE A(4) TO AG-SRC
        PERFORM AG-LEAF-TEXTS
        MOVE SPACES TO E-LINE
        STRING "    IF " DELIMITED BY SIZE AG-COND DELIMITED BY "  "
               " NOT = 0 MOVE " DELIMITED BY SIZE AGM-S DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE AGM-D DELIMITED BY SPACE
               " ELSE MOVE " DELIMITED BY SIZE AGM-S2 DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE AGM-D DELIMITED BY SPACE
               " END-IF." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-PERFORM.

DO-AGG-FREEZE.
    MOVE A(1) TO FL-IN
    MOVE "S" TO FL-MODE
    PERFORM FLATTEN
    MOVE A(2) TO AG-SRC
    MOVE DST TO AG-DST
    MOVE "N" TO AG-SCALAR
    PERFORM VARYING AG-DK FROM 0 BY 1 UNTIL AG-DK >= LF-N
        COMPUTE AG-LF = AG-DK + 1
        MOVE AG-DK TO AG-SK
        PERFORM AG-MOVE-LEAF
    END-PERFORM.

*> Move every leaf of value AG-VAL (type FL-IN) between its slots and
*> memory at AG-ADDR (an address expression): AG-DIR "L" loads, "S" stores.
AGG-MEM.
    MOVE "S" TO FL-MODE
    PERFORM FLATTEN
    IF AG-DIR = "S" AND AG-VAL(1:1) NOT = "%" AND AG-VAL NOT = "undef"
       AND AG-VAL NOT = "poison" AND AG-VAL NOT = "zeroinitializer"
       AND NOT (AG-VAL(1:1) = "<" AND AG-VAL(2:1) NOT = "{")
        MOVE "cobolc: storing an aggregate constant literal (ROADMAP: aggregates)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE AG-VAL TO AG-SRC AG-DST
    MOVE "N" TO AG-SCALAR
    PERFORM VARYING AG-LF FROM 1 BY 1 UNTIL AG-LF > LF-N
        COMPUTE AG-SK = AG-LF - 1
        MOVE AG-SK TO AG-DK
        IF LF-CLS(AG-LF) = "W"
            MOVE SPACES TO FATAL-MSG
            STRING "cobolc: a " DELIMITED BY SIZE LF-TY(AG-LF) DELIMITED BY SPACE
                   " (65-120 bits) inside an aggregate in memory (ROADMAP 19b)"
                   DELIMITED BY SIZE INTO FATAL-MSG
            PERFORM FATAL
        END-IF
        IF AG-DIR = "S" AND AG-VAL(1:1) = "<" AND AG-VAL(2:1) NOT = "{"
            *> a vector constant (a call argument, say)
            PERFORM VEC-CONST-AGMS
        ELSE IF AG-DIR = "S" AND AG-VAL(1:1) NOT = "%"
            IF LF-CLS(AG-LF) = "H"
                MOVE "LOW-VALUES" TO AGM-S
            ELSE
                MOVE "ZERO" TO AGM-S
            END-IF
            IF LF-CLS(AG-LF) = "H"
                MOVE "Y" TO FN-HUGE
            END-IF
        ELSE
            PERFORM AG-LEAF-TEXTS
        END-IF END-IF
        *> AGM-D is the leaf's slot (AG-DST = AG-VAL)
        MOVE LF-OFF(AG-LF) TO NUM-VAL
        PERFORM ED-NUM
        MOVE NUM-TXT TO AG-OFF-TXT
        IF LF-CLS(AG-LF) = "H"
            MOVE LF-TY(AG-LF) TO HG-TY
            PERFORM HUGE-OF
            COMPUTE NUM-VAL = HG-W / 8
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            IF AG-DIR = "L"
                STRING "    MOVE CC-MEM(" DELIMITED BY SIZE AG-ADDR DELIMITED BY "  "
                       " + " DELIMITED BY SIZE AG-OFF-TXT DELIMITED BY SPACE
                       " + 1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ") TO " DELIMITED BY SIZE AGM-D DELIMITED BY SPACE
                       "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ")." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE AGM-D TO HG-VD
                COMPUTE HG-MB = HG-W / 8
                PERFORM EMIT-HUGE-FILL
            ELSE
                IF AGM-S = "LOW-VALUES"
                    STRING "    MOVE LOW-VALUES TO CC-MEM(" DELIMITED BY SIZE
                           AG-ADDR DELIMITED BY "  "
                           " + " DELIMITED BY SIZE AG-OFF-TXT DELIMITED BY SPACE
                           " + 1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ")." DELIMITED BY SIZE INTO E-LINE
                ELSE
                    STRING "    MOVE " DELIMITED BY SIZE AGM-D DELIMITED BY SPACE
                           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ") TO CC-MEM(" DELIMITED BY SIZE AG-ADDR DELIMITED BY "  "
                           " + " DELIMITED BY SIZE AG-OFF-TXT DELIMITED BY SPACE
                           " + 1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                           ")." DELIMITED BY SIZE INTO E-LINE
                END-IF
                PERFORM EMIT
            END-IF
        ELSE
            MOVE LF-TY(AG-LF) TO TS-TY
            PERFORM TYPE-SIZE
            PERFORM SET-PUN-REGS
            MOVE SPACES TO E-LINE
            IF AG-DIR = "L"
                STRING "    MOVE CC-MEM(" DELIMITED BY SIZE AG-ADDR DELIMITED BY "  "
                       " + " DELIMITED BY SIZE AG-OFF-TXT DELIMITED BY SPACE
                       " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
                       ") TO " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE SPACES TO E-LINE
                STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                       " TO " DELIMITED BY SIZE AGM-D DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
            ELSE
                IF AG-VAL(1:1) = "%"
                    MOVE AGM-D TO AGM-S
                END-IF
                STRING "    MOVE " DELIMITED BY SIZE AGM-S DELIMITED BY SPACE
                       " TO " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE SPACES TO E-LINE
                STRING "    MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                       " TO CC-MEM(" DELIMITED BY SIZE AG-ADDR DELIMITED BY "  "
                       " + " DELIMITED BY SIZE AG-OFF-TXT DELIMITED BY SPACE
                       " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
                       ")." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
            END-IF
        END-IF
    END-PERFORM.

DO-AGG-LOAD.
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO AG-ADDR
    MOVE DST TO AG-VAL
    MOVE A(1) TO FL-IN
    MOVE "L" TO AG-DIR
    PERFORM AGG-MEM.

DO-AGG-STORE.
    MOVE A(4) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO AG-ADDR
    MOVE A(2) TO AG-VAL
    MOVE A(1) TO FL-IN
    MOVE "S" TO AG-DIR
    PERFORM AGG-MEM.

*> A whole struct/array as one SSA value (clang -O1 mostly uses memcpy
*> instead, but it can happen).
REJECT-AGGREGATE.
    IF TY(1:1) = "%" OR TY(1:1) = "{" OR TY(1:1) = "<" OR TY(1:1) = "["
        MOVE "cobolc: load/store of a vector (ROADMAP: vectors)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF.

*> TS-SIZE -> M1 (integer view), M2 (byte view), SZ-TXT
SET-PUN-REGS.
    EVALUATE TS-SIZE
        WHEN 1 MOVE "T8"  TO M1 MOVE "T8B"  TO M2 MOVE "1" TO SZ-TXT
        WHEN 2 MOVE "T16" TO M1 MOVE "T16B" TO M2 MOVE "2" TO SZ-TXT
        WHEN 4 MOVE "T32" TO M1 MOVE "T32B" TO M2 MOVE "4" TO SZ-TXT
        WHEN 8 MOVE "T64" TO M1 MOVE "T64B" TO M2 MOVE "8" TO SZ-TXT
        WHEN 16 MOVE "WIDE" TO M1 MOVE "WIDE" TO M2 MOVE "16" TO SZ-TXT
        WHEN OTHER
            MOVE "load/store of a non-scalar type (ROADMAP: aggregates)"
                TO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> getelementptr T, ptr base, (ty idx)...   -> address arithmetic
*> The first index steps over whole T's; later ones walk into arrays
*> (index * element size) and structs (constant index -> field offset).
DO-GEP.
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE SPACES TO EXPR
    MOVE 1 TO EXPR-PTR
    STRING OPE DELIMITED BY SPACE INTO EXPR WITH POINTER EXPR-PTR
    *> the narrow form (GEP-NATIVE) collects the same sum as base + GN-K +
    *> the GN-N terms index * size
    MOVE "Y" TO GN-OK
    MOVE OPX TO GN-BASE
    MOVE 0 TO GN-K GN-N
    MOVE A(1) TO CUR-TY
    PERFORM VARYING K FROM 5 BY 2 UNTIL K > AN
        IF K > 5 AND CUR-TY(1:1) NOT = "["
           AND NOT (CUR-TY(1:1) = "<" AND CUR-TY(2:1) IS NUMERIC)
            *> into a struct: the index must be a constant
            IF FUNCTION TEST-NUMVAL(A(K)) NOT = 0
                MOVE "getelementptr: non-constant struct field index"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE CUR-TY TO TS-TY
            PERFORM TYPE-SIZE
            MOVE CUR-TY TO FS-NAME
            PERFORM FIND-STRUCT
            IF FS-IDX = 0
                MOVE "getelementptr into something that is not an aggregate"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            COMPUTE GEP-FIELD = FUNCTION NUMVAL(A(K)) + 1
            IF GEP-FIELD < 1 OR GEP-FIELD > ST-NF(FS-IDX)
                MOVE "getelementptr: struct field index out of range"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            IF ST-FOFF(FS-IDX, GEP-FIELD) NOT = 0
                MOVE ST-FOFF(FS-IDX, GEP-FIELD) TO NUM-VAL
                PERFORM ED-NUM
                STRING " + " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       INTO EXPR WITH POINTER EXPR-PTR
                ADD ST-FOFF(FS-IDX, GEP-FIELD) TO GN-K
            END-IF
            MOVE ST-FTY(FS-IDX, GEP-FIELD) TO CUR-TY
        ELSE
            IF K > 5
                MOVE CUR-TY TO TS-TY
                PERFORM ARRAY-ELEM
                MOVE TS-ELEM TO CUR-TY
            END-IF
            MOVE A(K) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE CUR-TY TO TS-TY
            PERFORM TYPE-SIZE
            IF OPX NOT = "0"
                MOVE TS-SIZE TO NUM-VAL
                PERFORM ED-NUM
                STRING " + (" DELIMITED BY SIZE OPE DELIMITED BY SPACE
                       " * " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ")" DELIMITED BY SIZE INTO EXPR WITH POINTER EXPR-PTR
                MOVE OPX TO MS-SRC
                PERFORM IS-LITERAL
                EVALUATE TRUE
                    WHEN MS-LIT = "Y"
                        COMPUTE GN-K = GN-K + FUNCTION NUMVAL(OPX) * TS-SIZE
                            ON SIZE ERROR MOVE "N" TO GN-OK
                        END-COMPUTE
                    WHEN OPX(1:2) = "V(" AND GN-N < 16
                         AND TS-SIZE > 0 AND TS-SIZE < 65536
                        ADD 1 TO GN-N
                        MOVE OPX TO GN-IDX(GN-N)
                        MOVE TS-SIZE TO GN-SZ(GN-N)
                    WHEN OTHER
                        MOVE "N" TO GN-OK
                END-EVALUATE
            END-IF
        END-IF
    END-PERFORM
    MOVE GN-BASE TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "Y"
        COMPUTE GN-K = GN-K + FUNCTION NUMVAL(GN-BASE)
            ON SIZE ERROR MOVE "N" TO GN-OK
        END-COMPUTE
        MOVE SPACES TO GN-BASE
    ELSE
        IF GN-BASE(1:2) NOT = "V("
            MOVE "N" TO GN-OK
        END-IF
    END-IF
    IF GN-K < -2147483648 OR GN-K > 2147483647 OR DX(1:2) NOT = "V("
        MOVE "N" TO GN-OK
    END-IF
    MOVE GN-OK TO NV-WANT
    PERFORM NARROW-START
    IF NV-ON = "Y"
        PERFORM GEP-NATIVE
    END-IF
    PERFORM NARROW-ELSE
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " = " DELIMITED BY SIZE EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM NARROW-END.

*> DX := GN-BASE + GN-K + sum of GN-IDX(i) * GN-SZ(i), mod 2^32 (wasm32
*> addresses), with native adds (EMIT-NATIVE-ARITH's notes): each
*> index * size is made in T64X by EMIT-MUL-CONST, or goes straight
*> through CC-XI when the size is 1.
GEP-NATIVE.
    MOVE DX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO VXD
    MOVE SPACES TO E-LINE
    IF GN-BASE = SPACES
        STRING "    MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    ELSE
        STRING "    MOVE " DELIMITED BY SIZE GN-BASE DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
    END-IF
    PERFORM EMIT
    PERFORM VARYING GN-I FROM 1 BY 1 UNTIL GN-I > GN-N
        IF GN-SZ(GN-I) = 1
            MOVE SPACES TO E-LINE
            STRING "    SET CC-XI TO " DELIMITED BY SIZE
                   GN-IDX(GN-I) DELIMITED BY SPACE
                   ". ADD CC-XI TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        ELSE
            MOVE GN-IDX(GN-I) TO MC-X
            MOVE GN-SZ(GN-I) TO MC-C
            MOVE "T64X" TO MC-ACC
            PERFORM EMIT-MUL-CONST
            MOVE SPACES TO E-LINE
            STRING "    SET CC-XI TO T64X. ADD CC-XI TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        END-IF
    END-PERFORM
    IF GN-K NOT = 0
        MOVE GN-K TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    ADD " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    MOVE VXD TO SF-VX
    MOVE 4 TO SF-NB
    PERFORM EMIT-SIGN-FILL.

*> ---------------------------------------------------------------- call
DO-CALL.
    MOVE A(1) TO CALL-RTY
    *> inline assembly: wasm, not COBOL. One idiom is honoured: reading
    *> the stack pointer, which IS CC-SP.
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > AN
        IF A(K) = "asm"
            MOVE 0 TO K2
            INSPECT A(K + 1) TALLYING K2 FOR ALL "global.get __stack_pointer"
            IF K2 > 0 AND DST NOT = SPACES
                MOVE "CC-SP" TO M1
                PERFORM EMIT-MOVE-M1-DX
                EXIT PARAGRAPH
            END-IF
            PERFORM DO-EMPTY-ASM
            IF AS-OK = "Y"
                EXIT PARAGRAPH
            END-IF
            MOVE "inline assembly (it is WebAssembly; we only speak COBOL)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
    END-PERFORM
    MOVE 0 TO K2
    *> the callee carries its arguments, "@f(...)": a result type such as
    *> %struct.Pt starts with "%" too, but has no "("
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > AN OR K2 > 0
        IF A(K)(1:1) = "@" OR A(K)(1:1) = "%"
            MOVE 0 TO PP
            INSPECT A(K) TALLYING PP FOR ALL "("
            IF PP > 0
                MOVE K TO K2
            END-IF
        END-IF
    END-PERFORM
    IF K2 = 0
        MOVE "call without a callee" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE A(K2) TO FN-SIG
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(FN-SIG TRAILING))
    MOVE 0 TO PP
    INSPECT FN-SIG TALLYING PP FOR CHARACTERS BEFORE INITIAL "("
    MOVE SPACES TO CALLEE CALLEE-VAR
    IF A(K2)(1:1) = "%"
        *> call through a pointer: %5(i32 6, i32 4)
        MOVE "Y" TO INDIRECT
        MOVE FN-SIG(1:PP) TO CALLEE-VAR
    ELSE
        MOVE "N" TO INDIRECT
        MOVE FN-SIG(2:PP - 1) TO CALLEE
    END-IF
    MOVE SPACES TO PARGS
    COMPUTE PARGS-LEN = L - PP - 2
    IF PARGS-LEN > 0
        MOVE FN-SIG(PP + 2:PARGS-LEN) TO PARGS
    END-IF
    PERFORM SPLIT-ARGS
    IF SPLIT-N > 64
        MOVE "call with more than 64 arguments (CC-ARG has 64 slots)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF INDIRECT = "N" AND (CALLEE = "setjmp" OR CALLEE = "_setjmp"
                           OR CALLEE = "sigsetjmp")
        PERFORM DO-SETJMP
        EXIT PARAGRAPH
    END-IF
    PERFORM DETECT-VARARGS
    IF INDIRECT = "Y"
        PERFORM EMIT-ARG-MOVES
        MOVE CALLEE-VAR TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " TO CC-FN." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE '    CALL "cobolc_dispatch".' TO E-LINE
        PERFORM EMIT
        PERFORM EMIT-LJ-PROBE
        PERFORM EMIT-BYVAL-RESTORE
        PERFORM EMIT-RET-MOVE
        EXIT PARAGRAPH
    END-IF
    IF CALLEE(1:5) = "llvm."
        MOVE "N" TO VA-MODE
        PERFORM DO-INTRINSIC
        EXIT PARAGRAPH
    END-IF
    PERFORM EMIT-ARG-MOVES
    MOVE SPACES TO LK-NAME
    STRING "@" DELIMITED BY SIZE CALLEE DELIMITED BY SPACE INTO LK-NAME
    PERFORM FIND-FUNC
    IF FN-T-IDX > 0
        MOVE FN-T-NAME(FN-T-IDX) TO CALLEE
    END-IF
    MOVE CALLEE TO MG-IN
    PERFORM MANGLE
    MOVE SPACES TO E-LINE
    STRING '    CALL "' DELIMITED BY SIZE MG-OUT DELIMITED BY SPACE
           '".' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM EMIT-LJ-PROBE
    PERFORM EMIT-BYVAL-RESTORE
    PERFORM EMIT-RET-MOVE.

*> ----------------------------------------------------- setjmp/longjmp
*> longjmp (runtime/core.cob) just raises CC-LJ-ACTIVE. After every CALL
*> we look; LJ-CHECK either catches the jump (it is ours) or GOBACKs,
*> unwinding one COBOL frame at a time, the way exceptions worked before
*> anyone had exceptions.
EMIT-LJ-PROBE.
    IF SJ-MODULE = "Y"
        MOVE "    IF CC-LJ-ACTIVE NOT = 0 GO TO LJ-CHECK END-IF." TO E-LINE
        PERFORM EMIT
    END-IF.

*> setjmp(buf): record (frame, site, stack pointer) in the jmp_buf,
*> answer 0, and open the paragraph a longjmp will resume at.
DO-SETJMP.
    IF SJ-N >= 256
        MOVE "more than 256 setjmp calls in one function" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO SJ-N
    MOVE DX TO SJ-DEST(SJ-N)
    MOVE SPLIT-VAL(1) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE "    MOVE FRAME-ID TO T64." TO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE T64B TO CC-MEM(" DELIMITED BY SIZE OPE DELIMITED BY SPACE
           " + 1:8)." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SJ-N TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " TO T64." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE T64B TO CC-MEM(" DELIMITED BY SIZE OPE DELIMITED BY SPACE
           " + 9:8)." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    MOVE CC-SP TO T64." TO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE T64B TO CC-MEM(" DELIMITED BY SIZE OPE DELIMITED BY SPACE
           " + 17:8)." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    IF DX NOT = SPACES
        MOVE "0" TO M1
        PERFORM EMIT-MOVE-M1-DX
    END-IF
    MOVE SJ-N TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "SJ-RESUME-" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

WRITE-LJ-CHECK.
    MOVE "LJ-CHECK." TO E-LINE
    PERFORM WRITE-OUT
    IF SJ-N > 0
        MOVE "    EVALUATE TRUE" TO E-LINE
        PERFORM WRITE-OUT
        PERFORM VARYING SJ-I FROM 1 BY 1 UNTIL SJ-I > SJ-N
            MOVE SJ-I TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "        WHEN CC-LJ-FRAME = FRAME-ID AND CC-LJ-SITE = "
                   DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE INTO E-LINE
            PERFORM WRITE-OUT
            MOVE "            MOVE 0 TO CC-LJ-ACTIVE" TO E-LINE
            PERFORM WRITE-OUT
            MOVE "            MOVE CC-LJ-SP TO CC-SP" TO E-LINE
            PERFORM WRITE-OUT
            IF SJ-DEST(SJ-I) NOT = SPACES
                MOVE SPACES TO E-LINE
                STRING "            MOVE CC-LJ-VAL TO " DELIMITED BY SIZE
                       SJ-DEST(SJ-I) DELIMITED BY SPACE INTO E-LINE
                PERFORM WRITE-OUT
            END-IF
            MOVE SPACES TO E-LINE
            STRING "            GO TO SJ-RESUME-" DELIMITED BY SIZE
                   NUM-TXT DELIMITED BY SPACE INTO E-LINE
            PERFORM WRITE-OUT
        END-PERFORM
        MOVE "    END-EVALUATE." TO E-LINE
        PERFORM WRITE-OUT
    END-IF
    *> not ours: unwind this frame
    MOVE "    MOVE FRAME-SP TO CC-SP." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    GOBACK." TO E-LINE
    PERFORM WRITE-OUT.

*> byval arguments: the callee must get its OWN copy. Copy each into a
*> fresh slot on the emulated stack first (CC-SP is saved, and restored
*> after the call by EMIT-BYVAL-RESTORE), then load the CC-ARGs.
*> A call whose function type has "..." passes varargs in a buffer if the
*> callee is ours (defined here, or reached through a pointer). Calls to
*> libcobolc's own printf etc. keep passing them in CC-ARG.
DETECT-VARARGS.
    MOVE "N" TO VA-MODE
    PERFORM VARYING K FROM 1 BY 1 UNTIL K >= K2
        IF A(K)(1:1) = "("
            MOVE 0 TO VA-DOTS
            INSPECT A(K) TALLYING VA-DOTS FOR ALL "..."
            IF VA-DOTS > 0
                COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(A(K) TRAILING))
                MOVE SPACES TO S2-SRC
                COMPUTE S2-LEN = L - 2
                MOVE A(K)(2:S2-LEN) TO S2-SRC
                PERFORM SPLIT2
                COMPUTE VA-NFIX = S2-N - 1
                IF INDIRECT = "Y"
                    MOVE "Y" TO VA-MODE
                ELSE
                    MOVE SPACES TO LK-NAME
                    STRING "@" DELIMITED BY SIZE CALLEE DELIMITED BY SPACE
                           INTO LK-NAME
                    PERFORM FIND-FUNC
                    IF FN-T-IDX > 0
                        IF FN-T-DEF(FN-T-IDX) = "Y"
                            MOVE "Y" TO VA-MODE
                        END-IF
                    END-IF
                END-IF
            END-IF
        END-IF
    END-PERFORM.

EMIT-ARG-MOVES.
    MOVE "N" TO BV-ANY
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        MOVE SPACES TO BV-REF(SJ)
        MOVE 0 TO BV-POS
        INSPECT SPLIT-FULL(SJ) TALLYING BV-POS
            FOR CHARACTERS BEFORE INITIAL "byval("
        IF BV-POS < 8192
            PERFORM EMIT-BYVAL-COPY
        ELSE
            IF SPLIT-TY(SJ)(1:1) = "{" OR SPLIT-TY(SJ)(1:1) = "%"
               OR SPLIT-TY(SJ)(1:1) = "[" OR SPLIT-TY(SJ)(1:2) = "<{"
                  OR (SPLIT-TY(SJ)(1:1) = "<" AND SPLIT-TY(SJ)(2:1) IS NUMERIC)
                PERFORM EMIT-AGG-ARG
            END-IF
        END-IF
    END-PERFORM
    IF VA-MODE = "Y"
        PERFORM EMIT-VA-BUFFER
    END-IF
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        IF VA-MODE = "Y" AND SJ > VA-NFIX
            EXIT PERFORM CYCLE
        END-IF
        MOVE SPLIT-TY(SJ) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0 AND BV-REF(SJ) = SPACES
            *> 32 bytes in CC-HARG(n)
            MOVE "Y" TO FN-HUGE
            MOVE SPLIT-VAL(SJ) TO OPND
            PERFORM HUGE-RESOLVE
            MOVE OPX TO MS-SRC
            PERFORM HUGE-OPERAND
            MOVE SJ TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   " TO CC-HARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            EXIT PERFORM CYCLE
        END-IF
        IF BV-REF(SJ) NOT = SPACES
            MOVE BV-REF(SJ) TO OPX
        ELSE
            MOVE SPLIT-TY(SJ) TO FCTX
            MOVE SPLIT-VAL(SJ) TO OPND
            PERFORM RESOLVE-OPERAND
        END-IF
        MOVE SPLIT-TY(SJ) TO IW-TY
        PERFORM IS-WIDE-TY
        MOVE SJ TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        IF IW = "Y"
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO CC-WARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        ELSE
            MOVE OPX TO MS-SRC
            MOVE SPACES TO MS-DST VXD
            STRING "CC-ARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")" DELIMITED BY SIZE INTO MS-DST
            STRING "CC-ARGX(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")" DELIMITED BY SIZE INTO VXD
            PERFORM EMIT-MOVE-TO-REG
        END-IF
    END-PERFORM
    IF VA-MODE = "Y"
        COMPUTE NUM-VAL = VA-NFIX + 1
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-SP TO CC-ARG(" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

*> Lay the variadic arguments out like wasm32 does (each at its natural
*> alignment), carve the buffer off the stack, and store them into it.
EMIT-VA-BUFFER.
    PERFORM SAVE-SP-ONCE
    COMPUTE VA-FIRST = VA-NFIX + 1
    MOVE 0 TO VA-OFF
    PERFORM VARYING SJ FROM VA-FIRST BY 1 UNTIL SJ > SPLIT-N
        PERFORM VA-SLOT
        ADD VA-STEP TO VA-OFF
    END-PERFORM
    COMPUTE VA-TOTAL = VA-OFF + 16 - FUNCTION MOD(VA-OFF, 16)
    MOVE VA-TOTAL TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    *> (VA-TOTAL is a multiple of 16, so CC-SP stays aligned)
    MOVE 0 TO VA-OFF
    PERFORM VARYING SJ FROM VA-FIRST BY 1 UNTIL SJ > SPLIT-N
        PERFORM VA-SLOT
        *> width first: resolving a constant GEP would clobber TS-SIZE
        MOVE SPLIT-TY(SJ) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0
            MOVE "Y" TO FN-HUGE
            MOVE SPLIT-VAL(SJ) TO OPND
            PERFORM HUGE-RESOLVE
            MOVE OPX TO MS-SRC
            PERFORM HUGE-OPERAND
            MOVE VA-OFF TO NUM-VAL
            PERFORM ED-NUM
            MOVE NUM-TXT TO HG-T1
            COMPUTE NUM-VAL = HG-W / 8
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ") TO CC-MEM(CC-SP + " DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
                   " + 1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            ADD VA-STEP TO VA-OFF
            EXIT PERFORM CYCLE
        END-IF
        MOVE VA-SIZE TO TS-SIZE
        PERFORM SET-PUN-REGS
        MOVE SPLIT-TY(SJ) TO FCTX
        MOVE SPLIT-VAL(SJ) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE OPX TO X3
        MOVE VA-OFF TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO X1
        STRING "CC-SP + " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               INTO X1
        PERFORM EMIT-STORE-X3
        ADD VA-STEP TO VA-OFF
    END-PERFORM.

*> size/alignment of vararg SJ; VA-OFF aligned up for it
VA-SLOT.
    MOVE SPLIT-TY(SJ) TO TS-TY
    PERFORM TYPE-SIZE
    MOVE TS-SIZE TO VA-SIZE
    MOVE SA-ALIGN TO VA-ALIGN
    MOVE SPLIT-TY(SJ) TO HG-TY
    PERFORM HUGE-OF
    IF HG-W > 0
        *> __int128 through ...: va_arg rounds the pointer up to 16
        MOVE 16 TO VA-ALIGN
    END-IF
    IF VA-SIZE > 8 AND HG-W = 0
        MOVE "aggregate passed through ... (not supported)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    *> wasm32's va_arg steps at least 4 bytes, 4-aligned: an i8/i16 (a small
    *> struct, coerced; C's promotions never make one) takes a whole slot
    *> (gcc torture 931004-4)
    MOVE VA-SIZE TO VA-STEP
    IF VA-STEP < 4
        MOVE 4 TO VA-STEP
    END-IF
    IF VA-ALIGN < 4
        MOVE 4 TO VA-ALIGN
    END-IF
    IF FUNCTION MOD(VA-OFF, VA-ALIGN) NOT = 0
        COMPUTE VA-OFF = VA-OFF + VA-ALIGN - FUNCTION MOD(VA-OFF, VA-ALIGN)
    END-IF.

*> asm "" — no instructions at all, the optimization barrier gcc's tests
*> love (asm ("" : "+r" (x))). It does nothing, so: no output, nothing to
*> emit; an output tied to input k ("=r,0"), the result is that input.
*> An untied output would be undefined, and any real instruction is
*> wasm, so those stay FATAL. Read from LN: the asm text and constraints
*> are quoted, and the arguments follow in ( ). AS-OK "Y" when handled.
DO-EMPTY-ASM.
    MOVE "N" TO AS-OK
    MOVE 0 TO AS-P AS-QN
    PERFORM VARYING AS-I FROM 1 BY 1 UNTIL AS-I > LN-LEN - 5 OR AS-P > 0
        IF LN(AS-I:5) = " asm "
            COMPUTE AS-P = AS-I + 5
        END-IF
    END-PERFORM
    IF AS-P = 0
        EXIT PARAGRAPH
    END-IF
    *> the four quotes around the asm text and the constraint string
    PERFORM VARYING AS-I FROM AS-P BY 1 UNTIL AS-I > LN-LEN OR AS-QN = 4
        IF LN(AS-I:1) = '"'
            ADD 1 TO AS-QN
            MOVE AS-I TO AS-Q(AS-QN)
        END-IF
    END-PERFORM
    IF AS-QN < 4 OR AS-Q(2) NOT = AS-Q(1) + 1
        *> not empty: real assembly
        EXIT PARAGRAPH
    END-IF
    MOVE SPACES TO AS-CON
    IF AS-Q(4) > AS-Q(3) + 1
        MOVE LN(AS-Q(3) + 1:AS-Q(4) - AS-Q(3) - 1) TO AS-CON
    END-IF
    *> the arguments: from the "(" after the constraints to its ")"
    COMPUTE AS-P = AS-Q(4) + 1
    IF LN(AS-P:1) NOT = "("
        EXIT PARAGRAPH
    END-IF
    MOVE 0 TO AS-D
    PERFORM VARYING AS-I FROM AS-P BY 1 UNTIL AS-I > LN-LEN
        IF LN(AS-I:1) = "(" ADD 1 TO AS-D END-IF
        IF LN(AS-I:1) = ")"
            SUBTRACT 1 FROM AS-D
            IF AS-D = 0
                EXIT PERFORM
            END-IF
        END-IF
    END-PERFORM
    COMPUTE PARGS-LEN = AS-I - AS-P - 1
    MOVE SPACES TO PARGS
    IF PARGS-LEN > 0
        MOVE LN(AS-P + 1:PARGS-LEN) TO PARGS
    END-IF
    PERFORM SPLIT-ARGS
    *> constraints: "~{...}" clobbers take no argument; "=r" is a direct
    *> output (the call's result); everything else ("r", "imr", "0",
    *> "=*m": an output through a pointer) takes the next argument
    MOVE SPACES TO AS-C(1)
    MOVE 0 TO AS-NC
    UNSTRING AS-CON DELIMITED BY "," INTO AS-C(1) AS-C(2) AS-C(3) AS-C(4) AS-C(5) AS-C(6)
        AS-C(7) AS-C(8) AS-C(9) AS-C(10) AS-C(11) AS-C(12) AS-C(13) AS-C(14) AS-C(15) AS-C(16)
        TALLYING IN AS-NC
    MOVE 0 TO AS-OUTS AS-ARGI AS-TIE
    PERFORM VARYING AS-I FROM 1 BY 1 UNTIL AS-I > AS-NC
        EVALUATE TRUE
            WHEN AS-C(AS-I) = SPACES OR AS-C(AS-I)(1:1) = "~"
                CONTINUE
            WHEN AS-C(AS-I)(1:1) = "=" AND AS-C(AS-I)(2:1) NOT = "*"
                ADD 1 TO AS-OUTS
            WHEN OTHER
                ADD 1 TO AS-ARGI
                IF AS-C(AS-I) = "0"
                    MOVE AS-ARGI TO AS-TIE
                END-IF
        END-EVALUATE
    END-PERFORM
    IF AS-OUTS = 0
        MOVE "Y" TO AS-OK
        EXIT PARAGRAPH
    END-IF
    IF AS-OUTS > 1 OR AS-TIE = 0 OR DST = SPACES OR AS-TIE > SPLIT-N
        MOVE "cobolc: an empty asm whose output is not tied to an input (its value would be undefined)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE SPLIT-TY(AS-TIE) TO HG-TY
    PERFORM HUGE-OF
    IF HG-W > 0
        MOVE "cobolc: an empty asm on a value wider than 120 bits (ROADMAP 24)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE SPLIT-TY(AS-TIE) TO FCTX
    MOVE SPLIT-VAL(AS-TIE) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M1
    PERFORM EMIT-MOVE-M1-DX
    MOVE "Y" TO AS-OK.

*> save CC-SP (once per call) so EMIT-BYVAL-RESTORE can pop everything
SAVE-SP-ONCE.
    IF BV-ANY = "N"
        MOVE "Y" TO BV-ANY
        MOVE LINE-NO TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO LK-NAME
        STRING "%__byval.sp." DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               INTO LK-NAME
        PERFORM FIND-LOCAL
        MOVE LK-VAL TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO BV-SAVE
        STRING "V(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")" DELIMITED BY SIZE INTO BV-SAVE
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-SP TO " DELIMITED BY SIZE BV-SAVE DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

EMIT-BYVAL-COPY.
    PERFORM SAVE-SP-ONCE
    MOVE SPACES TO BV-TY
    UNSTRING SPLIT-FULL(SJ)(BV-POS + 7:) DELIMITED BY ")" INTO BV-TY
    MOVE SPLIT-VAL(SJ) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO BV-SRC
    MOVE BV-TY TO TS-TY
    PERFORM TYPE-SIZE
    IF TS-SIZE = 0
        EXIT PARAGRAPH
    END-IF
    MOVE TS-SIZE TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO BV-SIZE-TXT
    *> CC-SP is always 16-byte aligned (DO-ALLOCA), so taking the size
    *> rounded up to 16 keeps it so: no FUNCTION MOD at run time
    COMPUTE NUM-VAL = TS-SIZE + 15
    COMPUTE NUM-VAL = NUM-VAL - FUNCTION MOD(NUM-VAL, 16)
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-MEM(" DELIMITED BY SIZE BV-SRC DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE BV-SIZE-TXT DELIMITED BY SPACE
           ") TO CC-MEM(CC-SP + 1:" DELIMITED BY SIZE
           BV-SIZE-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
           INTO E-LINE
    PERFORM EMIT
    *> the copy's address gets its own SSA slot
    MOVE LINE-NO TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO BV-NAME
    STRING "%__byval.arg." DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO BV-NAME
    MOVE SJ TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO LK-NAME
    STRING BV-NAME DELIMITED BY SPACE NUM-TXT DELIMITED BY SPACE
           INTO LK-NAME
    PERFORM FIND-LOCAL
    MOVE LK-VAL TO NUM-VAL
    PERFORM ED-NUM
    STRING "V(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")" DELIMITED BY SIZE INTO BV-REF(SJ)
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-SP TO " DELIMITED BY SIZE BV-REF(SJ) DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> An aggregate passed by value (IR from other front ends): its leaves go
*> to a fresh stack slot, as for byval, and the callee gets the address.
EMIT-AGG-ARG.
    PERFORM SAVE-SP-ONCE
    MOVE SPLIT-TY(SJ) TO TS-TY
    PERFORM TYPE-SIZE
    COMPUTE NUM-VAL = TS-SIZE + 15
    COMPUTE NUM-VAL = NUM-VAL - FUNCTION MOD(NUM-VAL, 16)
    IF NUM-VAL = 0
        MOVE 16 TO NUM-VAL
    END-IF
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "CC-SP" TO AG-ADDR
    MOVE SPLIT-VAL(SJ) TO AG-VAL
    MOVE SPLIT-TY(SJ) TO FL-IN
    MOVE "S" TO AG-DIR
    PERFORM AGG-MEM
    MOVE LINE-NO TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO BV-NAME
    STRING "%__aggval.arg." DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO BV-NAME
    MOVE SJ TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO LK-NAME
    STRING BV-NAME DELIMITED BY SPACE NUM-TXT DELIMITED BY SPACE
           INTO LK-NAME
    PERFORM FIND-LOCAL
    MOVE LK-VAL TO NUM-VAL
    PERFORM ED-NUM
    STRING "V(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")" DELIMITED BY SIZE INTO BV-REF(SJ)
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-SP TO " DELIMITED BY SIZE BV-REF(SJ) DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

EMIT-BYVAL-RESTORE.
    IF BV-ANY = "Y"
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE BV-SAVE DELIMITED BY SPACE
               " TO CC-SP." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

EMIT-RET-MOVE.
    IF DST NOT = SPACES AND (CALL-RTY(1:1) = "{" OR CALL-RTY(1:1) = "%"
                             OR CALL-RTY(1:1) = "[" OR CALL-RTY(1:2) = "<{"
                                OR (CALL-RTY(1:1) = "<" AND CALL-RTY(2:1) IS NUMERIC))
        *> an aggregate result: the callee left it in memory at CC-RET
        MOVE "CC-RET" TO AG-ADDR
        MOVE DST TO AG-VAL
        MOVE CALL-RTY TO FL-IN
        MOVE "L" TO AG-DIR
        PERFORM AGG-MEM
        EXIT PARAGRAPH
    END-IF
    IF DST NOT = SPACES
        MOVE CALL-RTY TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0
            MOVE "Y" TO FN-HUGE
            PERFORM HUGE-DEST
            MOVE SPACES TO E-LINE
            STRING "    MOVE CC-HRET TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            EXIT PARAGRAPH
        END-IF
        MOVE CALL-RTY TO IW-TY
        PERFORM IS-WIDE-TY
        MOVE SPACES TO E-LINE
        IF IW = "Y"
            MOVE "Y" TO FN-WIDE
            STRING "    MOVE CC-WRET TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
        ELSE
            STRING "    MOVE CC-RET TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-IF.

DO-INTRINSIC.
    IF CALLEE(1:9) = "llvm.sin." OR CALLEE(1:9) = "llvm.cos." OR CALLEE(1:9) = "llvm.exp."
       OR CALLEE(1:10) = "llvm.exp2." OR CALLEE(1:9) = "llvm.log." OR CALLEE(1:10) = "llvm.log2."
       OR CALLEE(1:11) = "llvm.log10." OR CALLEE(1:9) = "llvm.pow."
        PERFORM DO-LIBM-INTRINSIC
        EXIT PARAGRAPH
    END-IF
    IF CALLEE = "llvm.fabs.f128" OR CALLEE = "llvm.copysign.f128"
       OR CALLEE = "llvm.fmuladd.f128" OR CALLEE = "llvm.fma.f128"
        PERFORM TF-INTRINSIC
        EXIT PARAGRAPH
    END-IF
    IF CALLEE(1:10) = "llvm.fshl." OR CALLEE(1:10) = "llvm.fshr."
        MOVE SPLIT-TY(1) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0
            PERFORM HUGE-FUNNEL
            EXIT PARAGRAPH
        END-IF
    END-IF
    IF CALLEE(1:10) = "llvm.smax." OR CALLEE(1:10) = "llvm.smin."
       OR CALLEE(1:10) = "llvm.umax." OR CALLEE(1:10) = "llvm.umin."
       OR CALLEE(1:9) = "llvm.abs."
        MOVE SPLIT-TY(1) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0
            PERFORM HUGE-MINMAX
            EXIT PARAGRAPH
        END-IF
    END-IF
    EVALUATE TRUE
        WHEN CALLEE(1:14) = "llvm.lifetime."
        WHEN CALLEE(1:9)  = "llvm.dbg."
        WHEN CALLEE(1:11) = "llvm.assume"
        WHEN CALLEE(1:18) = "llvm.experimental."
        WHEN CALLEE(1:15) = "llvm.invariant."
            CONTINUE
        WHEN CALLEE(1:12) = "llvm.memcpy."
        WHEN CALLEE(1:13) = "llvm.memmove."
            PERFORM EMIT-ARG-MOVES
            MOVE '    CALL "cobolc_memmove".' TO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:12) = "llvm.memset."
            PERFORM EMIT-ARG-MOVES
            MOVE '    CALL "cobolc_memset".' TO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:10) = "llvm.smax."
        WHEN CALLEE(1:10) = "llvm.smin."
        WHEN CALLEE(1:10) = "llvm.umax."
        WHEN CALLEE(1:10) = "llvm.umin."
            PERFORM DO-MINMAX
        WHEN CALLEE(1:9) = "llvm.abs."
            MOVE SPLIT-TY(1) TO TY
            PERFORM TYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    IF " DELIMITED BY SIZE OPE DELIMITED BY SPACE
                   " < 0 COMPUTE TBIG = 0 - " DELIMITED BY SIZE
                   OPE DELIMITED BY SPACE " ELSE MOVE " DELIMITED BY SIZE
                   OPX DELIMITED BY SPACE " TO TBIG END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
            PERFORM EMIT-WRAP-TBIG
        WHEN CALLEE(1:5) = "llvm." AND CALLEE(10:15) = ".with.overflow."
            PERFORM DO-OVERFLOW
        WHEN CALLEE(1:21) = "llvm.threadlocal.addr"
        WHEN CALLEE(1:12) = "llvm.expect."
            *> one thread: a thread-local is just a global
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO M1
            PERFORM EMIT-MOVE-M1-DX
        WHEN CALLEE = "llvm.trap" OR CALLEE = "llvm.debugtrap"
            MOVE '    DISPLAY "cobolc: llvm.trap (the C program crashed)"'
                TO E-LINE
            PERFORM EMIT
            MOVE "        UPON SYSERR." TO E-LINE
            PERFORM EMIT
            MOVE "    MOVE 134 TO RETURN-CODE." TO E-LINE
            PERFORM EMIT
            MOVE "    STOP RUN." TO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:22) = "llvm.wasm.memory.size."
            *> all of CC-MEM, in 64 KiB wasm pages
            COMPUTE NUM-VAL = MEM-SIZE / 65536
            PERFORM ED-NUM
            MOVE NUM-TXT TO M1
            PERFORM EMIT-MOVE-M1-DX
        WHEN CALLEE(1:22) = "llvm.wasm.memory.grow."
            *> no: the heap is the fixed region __heap_base..__heap_end
            MOVE "-1" TO M1
            PERFORM EMIT-MOVE-M1-DX
        WHEN CALLEE(1:14) = "llvm.stacksave"
            MOVE "CC-SP" TO M1
            PERFORM EMIT-MOVE-M1-DX
        WHEN CALLEE(1:17) = "llvm.stackrestore"
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO CC-SP." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:13) = "llvm.prefetch"
            CONTINUE
        WHEN CALLEE(1:11) = "llvm.bswap."
            *> byte swap = FUNCTION REVERSE on the punned bytes
            MOVE SPLIT-TY(1) TO TS-TY
            PERFORM TYPE-SIZE
            PERFORM SET-PUN-REGS
            MOVE M1 TO PN1
            MOVE M2 TO PN2
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE PN1 DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE FUNCTION REVERSE(" DELIMITED BY SIZE
                   PN2 DELIMITED BY SPACE ") TO " DELIMITED BY SIZE
                   PN2 DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE PN1 TO M1
            PERFORM EMIT-MOVE-M1-DX
        WHEN CALLEE(1:10) = "llvm.ctlz." OR CALLEE(1:10) = "llvm.cttz."
          OR CALLEE(1:11) = "llvm.ctpop." OR CALLEE(1:16) = "llvm.bitreverse."
            MOVE SPLIT-TY(1) TO TY
            PERFORM TYPE-WIDTH
            EVALUATE CALLEE(6:4)
                WHEN "ctlz" MOVE '    MOVE "L" TO BOP-OP.' TO E-LINE
                WHEN "cttz" MOVE '    MOVE "T" TO BOP-OP.' TO E-LINE
                WHEN "bitr" MOVE '    MOVE "R" TO BOP-OP.' TO E-LINE
                WHEN OTHER  MOVE '    MOVE "P" TO BOP-OP.' TO E-LINE
            END-EVALUATE
            PERFORM EMIT
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO BOP-A." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE TW TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   " TO BOP-W." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE '    CALL "cobolc_bitcount" USING BOP-OP BOP-A BOP-W BOP-R.'
                TO E-LINE
            PERFORM EMIT
            MOVE "BOP-R" TO M1
            PERFORM EMIT-MOVE-M1-DX
        WHEN CALLEE(1:5) = "llvm." AND CALLEE(10:5) = ".sat."
            *> saturating add/sub: clamp instead of wrapping
            MOVE SPLIT-TY(1) TO TY
            PERFORM TYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPE TO X1
            MOVE SPLIT-VAL(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPE TO X2
            IF CALLEE(7:3) = "add" MOVE " + " TO COP ELSE MOVE " - " TO COP END-IF
            MOVE SPACES TO E-LINE
            IF CALLEE(6:1) = "u"
                STRING "    COMPUTE TBIG = FUNCTION MOD(" DELIMITED BY SIZE
                       X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                       FULL-TXT DELIMITED BY SPACE ")" DELIMITED BY SIZE
                       COP DELIMITED BY SIZE "FUNCTION MOD(" DELIMITED BY SIZE
                       X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                       FULL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
                MOVE "    IF TBIG < 0 MOVE 0 TO TBIG END-IF." TO E-LINE
                PERFORM EMIT
                MOVE SPACES TO E-LINE
                STRING "    IF TBIG >= " DELIMITED BY SIZE FULL-TXT DELIMITED BY SPACE
                       " COMPUTE TBIG = " DELIMITED BY SIZE
                       FULL-TXT DELIMITED BY SPACE " - 1 END-IF." DELIMITED BY SIZE
                       INTO E-LINE
            ELSE
                STRING "    COMPUTE TBIG = " DELIMITED BY SIZE
                       X1 DELIMITED BY SPACE COP DELIMITED BY SIZE
                       X2 DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
                MOVE SPACES TO E-LINE
                STRING "    IF TBIG < -" DELIMITED BY SIZE HALF-TXT DELIMITED BY SPACE
                       " COMPUTE TBIG = 0 - " DELIMITED BY SIZE
                       HALF-TXT DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
                MOVE SPACES TO E-LINE
                STRING "    IF TBIG >= " DELIMITED BY SIZE HALF-TXT DELIMITED BY SPACE
                       " COMPUTE TBIG = " DELIMITED BY SIZE
                       HALF-TXT DELIMITED BY SPACE " - 1 END-IF." DELIMITED BY SIZE
                       INTO E-LINE
            END-IF
            PERFORM EMIT
            PERFORM EMIT-WRAP-TBIG
        WHEN CALLEE(1:10) = "llvm.fshl." OR CALLEE(1:10) = "llvm.fshr."
            *> narrow: an i32 funnel shift by a constant (SHA-1's rotates)
            PERFORM FSH-PLAN
            PERFORM NARROW-START
            IF NV-ON = "Y"
                PERFORM EMIT-NATIVE-FSH
            END-IF
            PERFORM NARROW-ELSE
            PERFORM DO-FSH-GENERAL
            PERFORM NARROW-END
        WHEN CALLEE(1:13) = "llvm.va_start"
            *> *ap = the hidden buffer pointer this function was given
            MOVE "%__va" TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO M1
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " TO T32." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE T32B TO CC-MEM(" DELIMITED BY SIZE
                   OPE DELIMITED BY SPACE " + 1:4)." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:13) = "llvm.ptrmask."
            *> p & mask (va_arg uses it to align for doubles)
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO BOP-A." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPLIT-VAL(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO BOP-B." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE '    CALL "CBL_AND" USING BOP-A BOP-B BY VALUE 8.' TO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE BOP-B TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:11) = "llvm.va_end"
            CONTINUE
        WHEN CALLEE(1:12) = "llvm.va_copy"
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPE TO X1
            MOVE SPLIT-VAL(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE CC-MEM(" DELIMITED BY SIZE OPE DELIMITED BY SPACE
                   " + 1:4) TO CC-MEM(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE " + 1:4)." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:10) = "llvm.fabs."
            MOVE SPLIT-TY(1) TO TY FCTX
            PERFORM FTYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    IF " DELIMITED BY SIZE OPE DELIMITED BY SPACE
                   " < 0 COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   " = " DELIMITED BY SIZE OPE DELIMITED BY SPACE
                   " + " DELIMITED BY SIZE FHALF-TXT DELIMITED BY SPACE
                   " ELSE MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   " END-IF." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:14) = "llvm.copysign."
            MOVE SPLIT-TY(1) TO TY FCTX
            PERFORM FTYPE-WIDTH
            MOVE SPLIT-VAL(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPE TO X2
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            *> |a| into TBIG, then give it b's sign
            MOVE SPACES TO E-LINE
            STRING "    IF " DELIMITED BY SIZE OPE DELIMITED BY SPACE
                   " < 0 COMPUTE TBIG = " DELIMITED BY SIZE
                   OPE DELIMITED BY SPACE " + " DELIMITED BY SIZE
                   FHALF-TXT DELIMITED BY SPACE " ELSE MOVE " DELIMITED BY SIZE
                   OPX DELIMITED BY SPACE " TO TBIG END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    IF " DELIMITED BY SIZE X2 DELIMITED BY SPACE
                   " < 0 COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   " = TBIG - " DELIMITED BY SIZE FHALF-TXT DELIMITED BY SPACE
                   " ELSE MOVE TBIG TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:11) = "llvm.floor." OR CALLEE(1:10) = "llvm.ceil."
          OR CALLEE(1:11) = "llvm.trunc." OR CALLEE(1:11) = "llvm.round."
          OR CALLEE(1:10) = "llvm.rint." OR CALLEE(1:15) = "llvm.nearbyint."
          OR CALLEE(1:15) = "llvm.roundeven."
            MOVE SPLIT-TY(1) TO TY FCTX
            PERFORM FTYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO FO-A
            MOVE SPACES TO FO-B FO-PRED
            EVALUATE TRUE
                WHEN CALLEE(6:5) = "floor" MOVE "FLR" TO FO-OP
                WHEN CALLEE(6:4) = "ceil"  MOVE "CEI" TO FO-OP
                WHEN CALLEE(6:5) = "trunc" MOVE "TRC" TO FO-OP
                WHEN CALLEE(6:6) = "round" AND CALLEE(11:1) = "."
                                           MOVE "RND" TO FO-OP
                WHEN OTHER                 MOVE "RNE" TO FO-OP
            END-EVALUATE
            MOVE FW TO FO-W
            MOVE 0 TO FO-W2
            PERFORM EMIT-FOP
        WHEN CALLEE(1:11) = "llvm.frexp."
            *> { mantissa in [0.5, 1), exponent }: a two-leaf aggregate
            MOVE SPLIT-TY(1) TO TY FCTX
            PERFORM FTYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO FO-A
            MOVE SPACES TO FO-B FO-PRED
            MOVE "FRX" TO FO-OP
            MOVE FW TO FO-W
            MOVE 0 TO FO-W2
            PERFORM EMIT-FOP
            PERFORM COMPANION-SLOT
            MOVE SPACES TO E-LINE
            STRING "    MOVE FOP-W2 TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN CALLEE(1:10) = "llvm.sqrt."
            MOVE SPLIT-TY(1) TO TY FCTX
            PERFORM FTYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO FO-A
            MOVE SPACES TO FO-B FO-PRED
            MOVE "SQR" TO FO-OP
            MOVE FW TO FO-W
            MOVE 0 TO FO-W2
            PERFORM EMIT-FOP
        WHEN CALLEE(1:13) = "llvm.fmuladd."
            *> "may be fused or not": we do not fuse (two roundings)
            MOVE SPLIT-TY(1) TO TY FCTX
            PERFORM FTYPE-WIDTH
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO FO-A
            MOVE SPLIT-VAL(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO FO-B
            MOVE SPLIT-VAL(3) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO X3
            MOVE "MUL" TO FO-OP
            MOVE SPACES TO FO-PRED
            MOVE FW TO FO-W
            MOVE 0 TO FO-W2
            PERFORM EMIT-FOP
            MOVE DX TO FO-A
            MOVE X3 TO FO-B
            MOVE "ADD" TO FO-OP
            PERFORM EMIT-FOP
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported intrinsic: " DELIMITED BY SIZE
                   CALLEE DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

DO-MINMAX.
    MOVE SPLIT-TY(1) TO TY
    PERFORM TYPE-WIDTH
    MOVE SPLIT-VAL(1) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M1
    MOVE OPE TO X1
    MOVE SPLIT-VAL(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO M2
    MOVE OPE TO X2
    IF CALLEE(6:3) = "sma" OR CALLEE(6:3) = "uma"
        MOVE ">" TO COP
    ELSE
        MOVE "<" TO COP
    END-IF
    MOVE SPACES TO SEL-COND
    IF CALLEE(6:1) = "u" AND TW > 1
        *> unsigned order on canonical values, as in DO-ICMP: no MOD
        IF COP = "<"
            STRING "(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " >= 0 AND " DELIMITED BY SIZE X2 DELIMITED BY SPACE
                   " < 0) OR ((" DELIMITED BY SIZE INTO SEL-COND
        ELSE
            STRING "(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   " < 0 AND " DELIMITED BY SIZE X2 DELIMITED BY SPACE
                   " >= 0) OR ((" DELIMITED BY SIZE INTO SEL-COND
        END-IF
        MOVE SPACES TO NA-CHK
        STRING SEL-COND DELIMITED BY "  "
               X1 DELIMITED BY SPACE " >= 0 AND " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE " >= 0 OR " DELIMITED BY SIZE
               X1 DELIMITED BY SPACE " < 0 AND " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE " < 0) AND " DELIMITED BY SIZE
               X1 DELIMITED BY SPACE " " DELIMITED BY SIZE
               COP DELIMITED BY SPACE " " DELIMITED BY SIZE
               X2 DELIMITED BY SPACE ")" DELIMITED BY SIZE INTO NA-CHK
        MOVE NA-CHK TO SEL-COND
    ELSE
        STRING X1 DELIMITED BY SPACE " " DELIMITED BY SIZE COP DELIMITED BY SPACE
               " " DELIMITED BY SIZE X2 DELIMITED BY SPACE INTO SEL-COND
    END-IF
    PERFORM EMIT-SELECT-MOVES.

*> funnel shift (a rotate when a = b): concatenate a:b, shift, keep one
*> word. Done with powers of two, naturally.
DO-FSH-GENERAL.
    MOVE SPLIT-TY(1) TO TY
    PERFORM TYPE-WIDTH
    MOVE SPLIT-VAL(1) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE SPLIT-VAL(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X2
    MOVE SPLIT-VAL(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE TW TO NUM-VAL
    PERFORM ED-NUM
    *> T64 = shift amount mod width (for fshr: width - that)
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE T64 = FUNCTION MOD(" DELIMITED BY SIZE
           OPE DELIMITED BY SPACE ", " DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
           INTO E-LINE
    PERFORM EMIT
    IF CALLEE(9:1) = "r"
        MOVE SPACES TO E-LINE
        STRING "    IF T64 NOT = 0 COMPUTE T64 = " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE " - T64 END-IF." DELIMITED BY SIZE
               INTO E-LINE
        PERFORM EMIT
    END-IF
    MOVE SPACES TO E-LINE
    *> (a mod 2^(w-k)) * 2^k, not (a mod 2^w) * 2^k: for an i64 the
    *> latter reaches 2^127, past TBIG's 38 digits, silently.
    STRING "    COMPUTE TBIG = FUNCTION MOD(" DELIMITED BY SIZE
           X1 DELIMITED BY SPACE ", (2 ** (" DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE " - T64))) * (2 ** T64)" DELIMITED BY SIZE
           INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        + FUNCTION INTEGER(FUNCTION MOD(" DELIMITED BY SIZE
           X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
           FULL-TXT DELIMITED BY SPACE ") / (2 ** (" DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE " - T64)))." DELIMITED BY SIZE
           INTO E-LINE
    PERFORM EMIT
    *> T64 = 0: the second term is b / 2^w = 0 (floor), as required
    PERFORM EMIT-WRAP-TBIG.

*> -> NV-WANT: an i32 fshl/fshr of two slots by a constant. NA-A, NA-B, NA-C
*> become a, b and s for (a << s) | (b >> (32 - s)); FS-K the amount mod 32.
FSH-PLAN.
    MOVE "N" TO NV-WANT
    MOVE SPLIT-TY(1) TO TY
    PERFORM TYPE-WIDTH
    IF TW NOT = 32 OR DX(1:2) NOT = "V("
        EXIT PARAGRAPH
    END-IF
    MOVE SPLIT-VAL(1) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO NA-A
    MOVE SPLIT-VAL(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO NA-B
    MOVE SPLIT-VAL(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "N" OR NA-A(1:2) NOT = "V(" OR NA-B(1:2) NOT = "V("
        EXIT PARAGRAPH
    END-IF
    COMPUTE FS-K = FUNCTION MOD(FUNCTION NUMVAL(OPX), 32)
    IF CALLEE(9:1) = "l"
        MOVE FS-K TO NA-C
    ELSE
        COMPUTE NA-C = 32 - FS-K
    END-IF
    MOVE "Y" TO NV-WANT.

*> The high part b >> (32 - s) (< 2^s) into T64 through CC-ID, a << s into
*> the slot (EMIT-NATIVE-SHL), then one into the other: the bits don't
*> overlap, so | is +.
EMIT-NATIVE-FSH.
    MOVE DX TO MS-SRC
    PERFORM MAKE-VX
    MOVE VXS TO VXD
    MOVE 4 TO NA-NB
    IF FS-K = 0
        MOVE SPACES TO E-LINE
        IF CALLEE(9:1) = "l"
            STRING "    MOVE " DELIMITED BY SIZE NA-A DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
        ELSE
            STRING "    MOVE " DELIMITED BY SIZE NA-B DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    MOVE NA-B TO ZX-SRC
    MOVE 4 TO ZX-NB
    MOVE "T64X" TO ZX-DST
    PERFORM EMIT-ZEXT-TO
    MOVE "    MOVE LOW-VALUES TO T64B." TO E-LINE
    PERFORM EMIT
    COMPUTE SR-E = 32 - NA-C
    PERFORM SR-QUOTIENT
    MOVE SPACES TO CB-Q
    STRING "(" DELIMITED BY SIZE SR-EXPR DELIMITED BY "  "
           ")" DELIMITED BY SIZE INTO CB-Q
    MOVE 4 TO CB-NB
    MOVE "T64B" TO CB-DST
    PERFORM EMIT-CCID-BYTES
    PERFORM EMIT-NATIVE-SHL
    MOVE SPACES TO E-LINE
    STRING "    SET CC-XI TO T64. ADD CC-XI TO " DELIMITED BY SIZE
           DX DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> ----------------------------------------------------- huge integers
*> COMP-3 stops at 38 digits, about i126. Wider integers are almost
*> always clang's containers for packed bitfields (a 162-bit struct is
*> one i168): loaded whole, cut up with shifts by constants and trunc,
*> put back together with zext, and, or, and stored whole. Those live in
*> VH(n), 32 bytes, little-endian two's complement, sign-extended to 256
*> bits (so a byte-wise compare is equality). VHN(n, k) is byte k as a
*> number, which a reference modification's C arithmetic can use: a
*> shift writes each result byte through CC-ID (see EMIT-NATIVE-ARITH).
*> Widths must be whole bytes up to 256 bits; arithmetic on them,
*> ordered compares and shifts by a variable are FATAL (ROADMAP 19b).

*> -> HG-DONE "Y" when the instruction was one with a huge operand
HUGE-DISPATCH.
    MOVE "N" TO HG-DONE
    EVALUATE OP
        WHEN "load" WHEN "store" WHEN "shl" WHEN "lshr" WHEN "ashr"
        WHEN "and" WHEN "or" WHEN "xor" WHEN "add" WHEN "sub" WHEN "mul"
        WHEN "sdiv" WHEN "udiv" WHEN "srem" WHEN "urem" WHEN "select"
        WHEN "freeze"
            MOVE A(1) TO HG-TY
            PERFORM HUGE-OF
            MOVE HG-W TO HG-W2
            IF OP = "select"
                MOVE A(3) TO HG-TY
                PERFORM HUGE-OF
            END-IF
        WHEN "icmp"
            MOVE A(2) TO HG-TY
            PERFORM HUGE-OF
        WHEN "fadd" WHEN "fsub" WHEN "fmul" WHEN "fdiv" WHEN "frem" WHEN "fneg"
            MOVE A(1) TO HG-TY
            PERFORM HUGE-OF
        WHEN "fcmp"
            MOVE A(2) TO HG-TY
            PERFORM HUGE-OF
        WHEN "fpext" WHEN "fptrunc" WHEN "fptosi" WHEN "fptoui" WHEN "sitofp"
        WHEN "uitofp" WHEN "bitcast"
            *> fp128 on either side (or i128 to i128)
            MOVE A(4) TO HG-TY
            PERFORM HUGE-OF
            MOVE HG-W TO HG-W2
            MOVE A(1) TO HG-TY
            PERFORM HUGE-OF
            IF HG-W2 > 0 AND HG-W = 0
                MOVE HG-W2 TO HG-W
            END-IF
        WHEN "zext" WHEN "sext" WHEN "trunc"
            MOVE A(4) TO HG-TY
            PERFORM HUGE-OF
            MOVE HG-W TO HG-W2
            MOVE A(1) TO HG-TY
            PERFORM HUGE-OF
            IF HG-W2 > 0 AND HG-W = 0
                MOVE HG-W2 TO HG-W
            END-IF
        WHEN OTHER
            EXIT PARAGRAPH
    END-EVALUATE
    IF HG-W = 0
        EXIT PARAGRAPH
    END-IF
    MOVE "Y" TO HG-DONE
    MOVE "Y" TO FN-HUGE
    EVALUATE OP
        WHEN "load"  PERFORM HUGE-LOAD
        WHEN "store" PERFORM HUGE-STORE
        WHEN "shl" WHEN "lshr" WHEN "ashr" PERFORM HUGE-SHIFT
        WHEN "and" WHEN "or" WHEN "xor" PERFORM HUGE-BITOP
        WHEN "add" WHEN "sub" WHEN "mul" WHEN "sdiv" WHEN "udiv" WHEN "srem" WHEN "urem"
            PERFORM HUGE-ARITH
        WHEN "select" PERFORM HUGE-SELECT
        WHEN "icmp"  PERFORM HUGE-ICMP
        WHEN "zext" WHEN "sext" WHEN "trunc" PERFORM HUGE-CAST
        WHEN "fadd" WHEN "fsub" WHEN "fmul" WHEN "fdiv" WHEN "frem" PERFORM TF-BINOP
        WHEN "fneg"  PERFORM TF-FNEG
        WHEN "fcmp"  PERFORM TF-FCMP
        WHEN "fpext" WHEN "fptrunc" WHEN "fptosi" WHEN "fptoui" WHEN "sitofp"
        WHEN "uitofp" WHEN "bitcast" PERFORM TF-CAST
        WHEN "freeze"
            MOVE A(2) TO OPND
            PERFORM HUGE-RESOLVE
            MOVE OPX TO MS-SRC
            PERFORM HUGE-OPERAND
            PERFORM HUGE-DEST
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING OP DELIMITED BY SPACE " on an integer wider than 120 bits ("
                   DELIMITED BY SIZE HG-TY DELIMITED BY SPACE
                   ") is not supported (ROADMAP 19b)" DELIMITED BY SIZE
                   INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE.

*> HG-TY -> HG-W: its width if it is an integer over 120 bits, else 0.
*> (A cheap test first: i121 and up have three digits.)
HUGE-OF.
    MOVE 0 TO HG-W
    IF HG-TY = "fp128"
        *> long double on wasm32: IEEE binary128, raw bits in a VH slot
        MOVE 128 TO HG-W
        EXIT PARAGRAPH
    END-IF
    IF HG-TY(1:1) NOT = "i" OR HG-TY(4:1) IS NOT NUMERIC
        EXIT PARAGRAPH
    END-IF
    IF FUNCTION TEST-NUMVAL(HG-TY(2:)) NOT = 0
        EXIT PARAGRAPH
    END-IF
    COMPUTE HG-W = FUNCTION NUMVAL(HG-TY(2:))
    IF HG-W <= 120
        MOVE 0 TO HG-W
        EXIT PARAGRAPH
    END-IF
    IF HG-W > 256 OR FUNCTION MOD(HG-W, 8) NOT = 0
        MOVE SPACES TO FATAL-MSG
        STRING "integer type " DELIMITED BY SIZE HG-TY DELIMITED BY SPACE
               ": past 120 bits only whole bytes up to 256 bits are supported (ROADMAP 19b)"
               DELIMITED BY SIZE INTO FATAL-MSG
        PERFORM FATAL
    END-IF.

*> RESOLVE-OPERAND, except that a decimal constant is taken as it is
*> (RESOLVE-OPERAND refuses one past 64 bits)
HUGE-RESOLVE.
    IF (OPND(1:1) IS NUMERIC) OR (OPND(1:1) = "-" AND OPND(2:1) IS NUMERIC)
       OR OPND(1:3) = "0xL"
        MOVE OPND TO OPX OPE
    ELSE
        PERFORM RESOLVE-OPERAND
    END-IF.

*> MS-SRC "V(12)" -> HG-VS "VH(12)" and HG-S "12"; a literal -> its 32
*> bytes in HG-LREG, CC-H1 unless set (emitted), HG-VS that, HG-S spaces
HUGE-OPERAND.
    MOVE SPACES TO HG-VS HG-S
    IF MS-SRC(1:2) = "V("
        UNSTRING MS-SRC(3:) DELIMITED BY ")" INTO HG-S
        STRING "VH(" DELIMITED BY SIZE HG-S DELIMITED BY SPACE ")" DELIMITED BY SIZE
               INTO HG-VS
    ELSE
        *> (not IS-LITERAL: TEST-NUMVAL gives up on 40-digit numbers)
        IF (MS-SRC(1:1) IS NUMERIC) OR (MS-SRC(1:1) = "-" AND MS-SRC(2:1) IS NUMERIC)
           OR MS-SRC(1:3) = "0xL"
            MOVE "Y" TO MS-LIT
        ELSE
            MOVE "N" TO MS-LIT
        END-IF
        IF MS-LIT = "N"
            MOVE "a huge-integer operand that is neither a value nor a constant (ROADMAP 19b)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE MS-SRC TO HL-SRC
        PERFORM HUGE-LIT
        MOVE SPACES TO E-LINE
        STRING '    MOVE X"' DELIMITED BY SIZE HL-HEX DELIMITED BY SIZE
               '" TO ' DELIMITED BY SIZE HG-LREG DELIMITED BY SPACE
               '.' DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE HG-LREG TO HG-VS
    END-IF.

*> DX -> HG-VD "VH(n)", HG-D "n"
HUGE-DEST.
    MOVE SPACES TO HG-VD HG-D
    UNSTRING DX(3:) DELIMITED BY ")" INTO HG-D
    STRING "VH(" DELIMITED BY SIZE HG-D DELIMITED BY SPACE ")" DELIMITED BY SIZE
           INTO HG-VD.

*> HL-SRC (a decimal integer of any length) -> HL-HEX, 32 bytes of two's
*> complement, little-endian, in hex: long division by 256, digit by digit
HUGE-LIT.
    IF HL-SRC(1:3) = "0xL"
        *> fp128: LLVM writes the low 64 bits, then the high 64, each in
        *> hex; memory wants bytes low to high, then the sign repeated
        MOVE SPACES TO HL-HEX
        PERFORM VARYING HL-I FROM 1 BY 1 UNTIL HL-I > 8
            MOVE HL-SRC(4 + 16 - 2 * HL-I:2) TO HL-HEX(2 * HL-I - 1:2)
            MOVE HL-SRC(20 + 16 - 2 * HL-I:2) TO HL-HEX(2 * HL-I + 15:2)
        END-PERFORM
        IF HL-SRC(20:1) >= "8" AND HL-SRC(20:1) NOT = SPACE
            MOVE ALL "F" TO HL-HEX(33:32)
        ELSE
            MOVE ALL "0" TO HL-HEX(33:32)
        END-IF
        EXIT PARAGRAPH
    END-IF
    MOVE "N" TO HL-NEG
    MOVE 0 TO HL-LEN
    PERFORM VARYING HL-I FROM 1 BY 1 UNTIL HL-I > 128
        EVALUATE TRUE
            WHEN HL-SRC(HL-I:1) = "-"
                MOVE "Y" TO HL-NEG
            WHEN HL-SRC(HL-I:1) IS NUMERIC
                ADD 1 TO HL-LEN
                COMPUTE HL-DIG(HL-LEN) = FUNCTION NUMVAL(HL-SRC(HL-I:1))
            WHEN HL-SRC(HL-I:1) = SPACE
                EXIT PERFORM
        END-EVALUATE
    END-PERFORM
    PERFORM VARYING HL-B FROM 1 BY 1 UNTIL HL-B > 32
        MOVE 0 TO HL-REM
        PERFORM VARYING HL-I FROM 1 BY 1 UNTIL HL-I > HL-LEN
            COMPUTE HL-CUR = HL-REM * 10 + HL-DIG(HL-I)
            DIVIDE HL-CUR BY 256 GIVING HL-DIG(HL-I) REMAINDER HL-REM
        END-PERFORM
        MOVE HL-REM TO HL-BYTE(HL-B)
    END-PERFORM
    IF HL-NEG = "Y"
        MOVE 1 TO HL-CARRY
        PERFORM VARYING HL-B FROM 1 BY 1 UNTIL HL-B > 32
            COMPUTE HL-CUR = 255 - HL-BYTE(HL-B) + HL-CARRY
            IF HL-CUR = 256
                MOVE 0 TO HL-BYTE(HL-B)
            ELSE
                MOVE HL-CUR TO HL-BYTE(HL-B)
                MOVE 0 TO HL-CARRY
            END-IF
        END-PERFORM
    END-IF
    PERFORM VARYING HL-B FROM 1 BY 1 UNTIL HL-B > 32
        DIVIDE HL-BYTE(HL-B) BY 16 GIVING LH-H REMAINDER LH-L
        MOVE HEXD(LH-H + 1:1) TO HL-HEX(2 * HL-B - 1:1)
        MOVE HEXD(LH-L + 1:1) TO HL-HEX(2 * HL-B:1)
    END-PERFORM.

*> HG-VD's bytes past HG-MB := copies of bit 8*HG-MB - 1
EMIT-HUGE-FILL.
    IF HG-MB >= 32
        EXIT PARAGRAPH
    END-IF
    MOVE HG-MB TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO HG-T1
    COMPUTE NUM-VAL = HG-MB + 1
    PERFORM ED-NUM
    MOVE NUM-TXT TO HG-T2
    COMPUTE NUM-VAL = 32 - HG-MB
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           "(" DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
           ':1) >= X"80" MOVE ALL X"FF" TO ' DELIMITED BY SIZE
           HG-VD DELIMITED BY SPACE "(" DELIMITED BY SIZE
           HG-T2 DELIMITED BY SPACE ":" DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE ")" DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        ELSE MOVE LOW-VALUES TO " DELIMITED BY SIZE
           HG-VD DELIMITED BY SPACE "(" DELIMITED BY SIZE
           HG-T2 DELIMITED BY SPACE ":" DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE ") END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> load iN: its N/8 bytes, sign-extended
HUGE-LOAD.
    MOVE A(3) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPE TO X1
    PERFORM HUGE-DEST
    COMPUTE HG-MB = HG-W / 8
    MOVE HG-MB TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ") TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM EMIT-HUGE-FILL.

*> store iN: N/8 bytes
HUGE-STORE.
    MOVE A(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE A(4) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPE TO X1
    COMPUTE NUM-VAL = HG-W / 8
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ") TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> and/or/xor: CBL_AND & co. over the 32 bytes. Sign-extended in, sign-
*> extended out.
HUGE-BITOP.
    MOVE A(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE A(3) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-B
    IF HG-A(1:2) NOT = "V("
        *> commutative: the slot first
        MOVE HG-A TO HG-EXPR
        MOVE HG-B TO HG-A
        MOVE HG-EXPR TO HG-B
    END-IF
    IF HG-A(1:2) NOT = "V("
        MOVE "a huge-integer bitwise op of two constants (ROADMAP 19b)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM HUGE-DEST
    MOVE HG-B TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE HG-VS TO HG-T3
    MOVE HG-A TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    EVALUATE OP
        WHEN "and" MOVE "CBL_AND" TO HG-T1
        WHEN "or"  MOVE "CBL_OR" TO HG-T1
        WHEN OTHER MOVE "CBL_XOR" TO HG-T1
    END-EVALUATE
    STRING '    CALL "' DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
           '" USING ' DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
           " " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           " BY VALUE 32 END-CALL." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> eq/ne: the 32 bytes compared (canonical, so equal bytes = equal values)
HUGE-ICMP.
    IF A(1) NOT = "eq" AND A(1) NOT = "ne"
        PERFORM HUGE-ORDERED
        EXIT PARAGRAPH
    END-IF
    MOVE A(3) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE A(4) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE HG-VS TO HG-T3
    MOVE HG-A TO MS-SRC
    IF HG-A(1:2) NOT = "V(" AND HG-T3 = "CC-H1"
        MOVE "a huge-integer compare of two constants (ROADMAP 19b)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM HUGE-OPERAND
    MOVE SPACES TO E-LINE
    IF A(1) = "eq"
        MOVE "=" TO HG-T1
    ELSE
        MOVE "NOT =" TO HG-T1
    END-IF
    STRING "    IF " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " " DELIMITED BY SIZE HG-T1 DELIMITED BY "  "
           " " DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
           " MOVE CC-ONE TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> shl/lshr/ashr by a constant k = 8q + r. r = 0 is byte moves; otherwise
*> result byte j is (src byte i * 2^r) mod 256 + src byte i-1 / 2^(8-r)
*> for shl (i = j - q), and src byte i / 2^r + (src byte i+1 * 2^(8-r)) mod
*> 256 for the right shifts (i = j + q), where lshr reads zeros past the
*> type's N bits and ashr the sign byte. Then sign-extended from bit N-1.
HUGE-SHIFT.
    MOVE A(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE A(3) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "N" OR HG-A(1:2) NOT = "V("
        *> by a variable amount, or of a constant: the runtime
        PERFORM HUGE-ARITH
        EXIT PARAGRAPH
    END-IF
    COMPUTE HG-K = FUNCTION NUMVAL(OPX)
    MOVE HG-A TO MS-SRC
    PERFORM HUGE-OPERAND
    PERFORM HUGE-DEST
    COMPUTE HG-NB = HG-W / 8
    MOVE HG-NB TO HG-MB
    IF HG-K < 0 OR HG-K >= HG-W
        *> poison: anything will do
        MOVE SPACES TO E-LINE
        STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    DIVIDE HG-K BY 8 GIVING HG-Q REMAINDER HG-R
    IF OP = "shl" AND HG-Q > 0
        MOVE HG-Q TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
               "(1:" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    IF OP = "lshr"
        *> bytes the source can't reach are zero
        COMPUTE NUM-VAL = HG-NB - HG-Q + 1
        PERFORM ED-NUM
        MOVE NUM-TXT TO HG-T2
        COMPUTE NUM-VAL = 32 - HG-NB + HG-Q
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
               "(" DELIMITED BY SIZE HG-T2 DELIMITED BY SPACE
               ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
    PERFORM VARYING HG-J FROM 0 BY 1 UNTIL HG-J >= HG-NB
        IF OP = "shl"
            COMPUTE HG-I = HG-J - HG-Q
        ELSE
            COMPUTE HG-I = HG-J + HG-Q
        END-IF
        EVALUATE TRUE
            WHEN OP = "shl" AND HG-I < 0
                CONTINUE
            WHEN OP = "lshr" AND HG-I >= HG-NB
                CONTINUE
            WHEN HG-R = 0
                *> a byte move (ashr past byte 32: the sign byte)
                MOVE HG-I TO NUM-VAL
                IF NUM-VAL > 31
                    MOVE 31 TO NUM-VAL
                END-IF
                ADD 1 TO NUM-VAL
                PERFORM ED-NUM
                MOVE NUM-TXT TO HG-T1
                COMPUTE NUM-VAL = HG-J + 1
                PERFORM ED-NUM
                MOVE SPACES TO E-LINE
                STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                       "(" DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
                       ":1) TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                       "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ":1)." DELIMITED BY SIZE INTO E-LINE
                PERFORM EMIT
            WHEN OTHER
                PERFORM HUGE-SHIFT-BYTE
        END-EVALUATE
    END-PERFORM
    PERFORM EMIT-HUGE-FILL.

*> one result byte HG-J (0-based) of a shift by 8 * HG-Q + HG-R, HG-R > 0
HUGE-SHIFT-BYTE.
    MOVE SPACES TO HG-EXPR
    MOVE 1 TO EXPR-PTR
    IF OP = "shl"
        *> (src(i) * 2^r) mod 256
        MOVE HG-I TO HG-K
        COMPUTE NUM-VAL = TP2(HG-R + 1)
        PERFORM HUGE-MOD-TERM
        IF HG-I > 0
            *> + src(i-1) / 2^(8-r)
            COMPUTE HG-K = HG-I - 1
            COMPUTE NUM-VAL = TP2(9 - HG-R)
            PERFORM HUGE-DIV-TERM
        END-IF
    ELSE
        *> src(i) / 2^r
        MOVE HG-I TO HG-K
        COMPUTE NUM-VAL = TP2(HG-R + 1)
        PERFORM HUGE-DIV-TERM
        *> + (src(i+1) * 2^(8-r)) mod 256, unless lshr runs out of bytes
        IF NOT (OP = "lshr" AND HG-I + 1 >= HG-NB)
            COMPUTE HG-K = HG-I + 1
            COMPUTE NUM-VAL = TP2(9 - HG-R)
            PERFORM HUGE-MOD-TERM
        END-IF
    END-IF
    COMPUTE NUM-VAL = HG-J + 1
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-ID(" DELIMITED BY SIZE HG-EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
           " + 1:1)" DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           "(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ":1)." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> HG-K (0-based source byte, clamped to the sign byte) -> HG-T1 "VHN(s, k)"
HUGE-BYTE-REF.
    IF HG-K > 31
        MOVE 31 TO HG-K
    END-IF
    MOVE NUM-VAL TO HL-CUR
    COMPUTE NUM-VAL = HG-K + 1
    PERFORM ED-NUM
    MOVE SPACES TO HG-T1
    STRING "VHN(" DELIMITED BY SIZE HG-S DELIMITED BY SPACE
           ", " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")" DELIMITED BY SIZE INTO HG-T1
    MOVE HL-CUR TO NUM-VAL
    PERFORM ED-NUM.

*> HG-EXPR += [" + "] "(b * m - b * m / 256 * 256)", b = byte HG-K, m = NUM-VAL
HUGE-MOD-TERM.
    PERFORM HUGE-BYTE-REF
    IF EXPR-PTR > 1
        STRING " + " DELIMITED BY SIZE INTO HG-EXPR WITH POINTER EXPR-PTR
    END-IF
    STRING "(" DELIMITED BY SIZE HG-T1 DELIMITED BY "  "
           " * " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " - " DELIMITED BY SIZE HG-T1 DELIMITED BY "  "
           " * " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " / 256 * 256)" DELIMITED BY SIZE INTO HG-EXPR WITH POINTER EXPR-PTR.

*> HG-EXPR += [" + "] "b / d", b = byte HG-K, d = NUM-VAL
HUGE-DIV-TERM.
    PERFORM HUGE-BYTE-REF
    IF EXPR-PTR > 1
        STRING " + " DELIMITED BY SIZE INTO HG-EXPR WITH POINTER EXPR-PTR
    END-IF
    STRING HG-T1 DELIMITED BY "  " " / " DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE INTO HG-EXPR WITH POINTER EXPR-PTR.

*> add/sub/mul, the four divisions, and shifts by a variable amount (or of a
*> constant): CALL "cobolc_hop" (runtime/core.cob), which works in 32-bit
*> limbs and sign-extends the result from bit N-1 like any other slot.
*> A(2) and A(3) are the operands; a constant goes in CC-H1 / CC-H2.
HUGE-ARITH.
    EVALUATE OP
        WHEN "add"  MOVE "+" TO HG-OPC
        WHEN "sub"  MOVE "-" TO HG-OPC
        WHEN "mul"  MOVE "*" TO HG-OPC
        WHEN "udiv" MOVE "u" TO HG-OPC
        WHEN "urem" MOVE "U" TO HG-OPC
        WHEN "sdiv" MOVE "s" TO HG-OPC
        WHEN "srem" MOVE "S" TO HG-OPC
        WHEN "shl"  MOVE "<" TO HG-OPC
        WHEN "lshr" MOVE "r" TO HG-OPC
        WHEN "ashr" MOVE "a" TO HG-OPC
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "cobolc: no huge-integer runtime op for " DELIMITED BY SIZE
                   OP DELIMITED BY SPACE " (ROADMAP 19b)" DELIMITED BY SIZE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    MOVE A(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE A(3) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-B
    PERFORM HUGE-DEST
    MOVE HG-VD TO HG-T1
    PERFORM EMIT-HUGE-HOP.

*> CALL "cobolc_hop" USING op HG-A HG-B HG-T1 (operands as text; HG-OPC
*> and HG-W set). Literals land in CC-H1 (first) and CC-H2 (second).
EMIT-HUGE-HOP.
    MOVE "CC-H1" TO HG-LREG
    MOVE HG-A TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE HG-VS TO HG-T3
    MOVE "CC-H2" TO HG-LREG
    MOVE HG-B TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE "CC-H1" TO HG-LREG
    COMPUTE HG-NBT = (HG-W + 7) / 8
    MOVE HG-OPC TO HG-OPS(1:1)
    MOVE HG-NBT TO HG-OPS(2:3)
    MOVE SPACES TO E-LINE
    STRING '    CALL "cobolc_hop" USING "' DELIMITED BY SIZE HG-OPS DELIMITED BY SIZE
           '" ' DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
           " " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " " DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
           " CC-H3 END-CALL." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> icmp ult/ule/ugt/uge/slt/sle/sgt/sge: the runtime writes "<", "=" or
*> ">" into CC-H3(1:1)
HUGE-ORDERED.
    IF A(1)(1:1) = "s"
        MOVE "C" TO HG-OPC
    ELSE
        MOVE "c" TO HG-OPC
    END-IF
    MOVE A(3) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE A(4) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-B
    MOVE "CC-H3" TO HG-T1
    PERFORM EMIT-HUGE-HOP
    EVALUATE A(1)(2:2)
        WHEN "lt" MOVE '= "<"' TO HG-T2
        WHEN "le" MOVE 'NOT = ">"' TO HG-T2
        WHEN "gt" MOVE '= ">"' TO HG-T2
        WHEN "ge" MOVE 'NOT = "<"' TO HG-T2
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "cobolc: icmp " DELIMITED BY SIZE A(1) DELIMITED BY SPACE
                   " on an integer wider than 120 bits (ROADMAP 19b)" DELIMITED BY SIZE
                   INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    MOVE SPACES TO E-LINE
    STRING "    IF CC-H3(1:1) " DELIMITED BY SIZE HG-T2 DELIMITED BY "  "
           " MOVE CC-ONE TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> select i1 %c, iN %a, iN %b: byte moves (A(2) cond, A(4) and A(6) values)
HUGE-SELECT.
    MOVE A(4) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE A(6) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-B
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    PERFORM HUGE-DEST
    MOVE "CC-H1" TO HG-LREG
    MOVE HG-A TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE HG-VS TO HG-T3
    MOVE "CC-H2" TO HG-LREG
    MOVE HG-B TO MS-SRC
    PERFORM HUGE-OPERAND
    MOVE "CC-H1" TO HG-LREG
    PERFORM EMIT-HUGE-PICK.

*> IF X1 NOT = 0 HG-VD := HG-T3 ELSE HG-VD := HG-VS
EMIT-HUGE-PICK.
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE X1 DELIMITED BY "  "
           " NOT = 0 MOVE " DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        ELSE MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> llvm.{s,u}{add,sub,mul}.with.overflow on a huge type (HG-W set): the
*> result in the aggregate's VH slot, the flag in its companion "%r#1"
HUGE-OVERFLOW.
    IF HG-W > 128
        MOVE "cobolc: with.overflow on an integer wider than 128 bits (ROADMAP 19b)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE "Y" TO FN-HUGE
    EVALUATE CALLEE(6:4)
        WHEN "sadd" MOVE "A" TO HG-OPC
        WHEN "uadd" MOVE "B" TO HG-OPC
        WHEN "ssub" MOVE "D" TO HG-OPC
        WHEN "usub" MOVE "E" TO HG-OPC
        WHEN "smul" MOVE "M" TO HG-OPC
        WHEN "umul" MOVE "N" TO HG-OPC
    END-EVALUATE
    MOVE SPLIT-VAL(1) TO HG-A
    MOVE SPLIT-VAL(2) TO HG-B
    MOVE HG-A TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE HG-B TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-B
    PERFORM COMPANION-SLOT
    PERFORM HUGE-DEST
    MOVE HG-VD TO HG-T1
    PERFORM EMIT-HUGE-HOP
    MOVE SPACES TO E-LINE
    STRING '    IF CC-H3(1:1) = "1" MOVE CC-ONE TO ' DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> llvm.fshl/fshr on a huge type by a constant c (compiler-rt's long
*> double code shifts an i128 pair by 1): fshl = (a << c) | (b >> (N - c)),
*> fshr = (a << (N - c)) | (b >> c), two runtime shifts and a CBL_OR
HUGE-FUNNEL.
    MOVE "Y" TO FN-HUGE
    MOVE SPLIT-VAL(3) TO MS-SRC
    PERFORM IS-LITERAL
    IF MS-LIT = "N"
        MOVE "cobolc: a funnel shift of an integer wider than 120 bits by a variable amount (ROADMAP 19b)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    COMPUTE HG-K = FUNCTION MOD(FUNCTION NUMVAL(SPLIT-VAL(3)), HG-W)
    PERFORM HUGE-DEST
    IF HG-K = 0
        *> fshl by 0 is a, fshr by 0 is b
        IF CALLEE(9:1) = "l"
            MOVE SPLIT-VAL(1) TO OPND
        ELSE
            MOVE SPLIT-VAL(2) TO OPND
        END-IF
        PERFORM HUGE-RESOLVE
        MOVE OPX TO MS-SRC
        MOVE "CC-H1" TO HG-LREG
        PERFORM HUGE-OPERAND
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    IF CALLEE(9:1) = "r"
        COMPUTE HG-K = HG-W - HG-K
    END-IF
    *> a << k into the destination
    MOVE SPLIT-VAL(1) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    MOVE HG-K TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO HG-B
    MOVE "<" TO HG-OPC
    MOVE HG-VD TO HG-T1
    PERFORM EMIT-HUGE-HOP
    *> b >> (N - k) into CC-H3, then OR it in
    MOVE SPLIT-VAL(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    COMPUTE NUM-VAL = HG-W - HG-K
    PERFORM ED-NUM
    MOVE NUM-TXT TO HG-B
    MOVE "r" TO HG-OPC
    MOVE "CC-H3" TO HG-T1
    PERFORM EMIT-HUGE-HOP
    PERFORM HUGE-DEST
    MOVE SPACES TO E-LINE
    STRING '    CALL "CBL_OR" USING CC-H3 ' DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           " BY VALUE 32 END-CALL." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> llvm.smax/smin/umax/umin/abs on a huge type (HG-W set): a compare
*> through the runtime, then a pick; abs subtracts from zero
HUGE-MINMAX.
    MOVE "Y" TO FN-HUGE
    MOVE SPLIT-VAL(1) TO HG-A
    MOVE SPLIT-VAL(2) TO HG-B
    MOVE HG-A TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-A
    PERFORM HUGE-DEST
    IF CALLEE(1:9) = "llvm.abs."
        MOVE "CC-H1" TO HG-LREG
        MOVE HG-A TO MS-SRC
        PERFORM HUGE-OPERAND
        MOVE HG-VS TO HG-T3
        COMPUTE HG-NBT = (HG-W + 7) / 8
        MOVE SPACES TO E-LINE
        STRING "    IF " DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
               '(32:1) >= X"80" MOVE LOW-VALUES TO CC-H2' DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING '        CALL "cobolc_hop" USING "-' DELIMITED BY SIZE
               HG-NBT DELIMITED BY SIZE '" CC-H2 ' DELIMITED BY SIZE
               HG-T3 DELIMITED BY SPACE " " DELIMITED BY SIZE
               HG-VD DELIMITED BY SPACE " CC-H3 END-CALL" DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE SPACES TO E-LINE
        STRING "        ELSE MOVE " DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
               " END-IF." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    MOVE HG-B TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO HG-B
    IF CALLEE(6:1) = "s"
        MOVE "C" TO HG-OPC
    ELSE
        MOVE "c" TO HG-OPC
    END-IF
    MOVE "CC-H3" TO HG-T1
    PERFORM EMIT-HUGE-HOP
    *> the operands are now HG-T3 and HG-VS (slots, or CC-H1 / CC-H2)
    IF CALLEE(7:3) = "max"
        MOVE 'CC-H3(1:1) = ">"' TO X1
    ELSE
        MOVE 'CC-H3(1:1) = "<"' TO X1
    END-IF
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE X1 DELIMITED BY "  "
           " MOVE " DELIMITED BY SIZE HG-T3 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        ELSE MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> llvm.sin/cos/exp/exp2/log/log2/log10/pow: clang makes them from sin(),
*> pow()..., since errno never matters on wasm32. They are libm's, so they
*> become calls to it: sin, sinf or sinl by the type. Only --wasi has a
*> libm (c2cob keeps these from being internalized away); with the
*> stand-in libc the link fails loudly on c_sin. (gcc torture 20030125-1)
DO-LIBM-INTRINSIC.
    MOVE SPACES TO TF-NAME
    UNSTRING CALLEE(6:) DELIMITED BY "." INTO TF-NAME
    EVALUATE SPLIT-TY(1)
        WHEN "double" CONTINUE
        WHEN "float"
            STRING TF-NAME DELIMITED BY SPACE "f" DELIMITED BY SIZE INTO TF-COND
            MOVE TF-COND TO TF-NAME
        WHEN "fp128"
            STRING TF-NAME DELIMITED BY SPACE "l" DELIMITED BY SIZE INTO TF-COND
            MOVE TF-COND TO TF-NAME
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "cobolc: unsupported intrinsic: " DELIMITED BY SIZE CALLEE DELIMITED BY SPACE
                   " (vectors: ROADMAP 27)" DELIMITED BY SIZE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    MOVE SPACES TO TF-COND
    PERFORM VARYING TF-ARGS FROM 1 BY 1 UNTIL TF-ARGS > SPLIT-N
        IF SPLIT-TY(1) = "fp128"
            MOVE SPLIT-VAL(TF-ARGS) TO OPND
            PERFORM EMIT-TF-HARG
        ELSE
            MOVE SPLIT-TY(TF-ARGS) TO FCTX
            MOVE SPLIT-VAL(TF-ARGS) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE TF-ARGS TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO CC-ARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        END-IF
    END-PERFORM
    PERFORM EMIT-TF-CALL
    IF SPLIT-TY(1) = "fp128"
        MOVE "Y" TO FN-HUGE
        PERFORM EMIT-TF-RESULT
    ELSE
        MOVE "CC-RET" TO M1
        PERFORM EMIT-MOVE-M1-DX
    END-IF.

*> ------------------------------------------------- long double (fp128)
*> wasm32's long double is IEEE binary128. Its bits ride in VH slots like
*> an i128; the arithmetic is compiler-rt's soft-float (__addtf3 and
*> friends, C written with __int128), compiled from C to COBOL by cobolc
*> itself: third_party/compiler-rt-tf, linked in by c2cob when a program
*> mentions fp128. Here, each operation becomes a CALL: fp128 arguments
*> in CC-HARG, other ones in CC-ARG, results in CC-HRET or CC-RET.

*> CALL TF-NAME (MANGLEd: "c___addtf3"), no setjmp probe (it never jumps)
EMIT-TF-CALL.
    MOVE TF-NAME TO MG-IN
    PERFORM MANGLE
    MOVE SPACES TO E-LINE
    STRING '    CALL "' DELIMITED BY SIZE MG-OUT DELIMITED BY SPACE
           '".' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> operand text OPND (fp128) -> "MOVE x TO CC-HARG(TF-ARGS)"
EMIT-TF-HARG.
    PERFORM HUGE-RESOLVE
    MOVE OPX TO MS-SRC
    MOVE "CC-H1" TO HG-LREG
    PERFORM HUGE-OPERAND
    MOVE TF-ARGS TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " TO CC-HARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

EMIT-TF-RESULT.
    PERFORM HUGE-DEST
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-HRET TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

TF-BINOP.
    EVALUATE OP
        WHEN "fadd" MOVE "__addtf3" TO TF-NAME
        WHEN "fsub" MOVE "__subtf3" TO TF-NAME
        WHEN "fmul" MOVE "__multf3" TO TF-NAME
        WHEN "fdiv" MOVE "__divtf3" TO TF-NAME
        WHEN OTHER
            *> fmodl: musl's, beside compiler-rt in third_party/compiler-rt-tf
            MOVE "__cobolc_fmodl" TO TF-NAME
    END-EVALUATE
    MOVE A(2) TO OPND
    MOVE 1 TO TF-ARGS
    PERFORM EMIT-TF-HARG
    MOVE A(3) TO OPND
    MOVE 2 TO TF-ARGS
    PERFORM EMIT-TF-HARG
    PERFORM EMIT-TF-CALL
    PERFORM EMIT-TF-RESULT.

*> sign bit = byte 16's top bit; then bytes 17-32 repeat it, as for an i128
*> TF-COND: "FLIP", "CLEAR" or "SET"
EMIT-TF-SIGN.
    MOVE HG-D TO HG-S
    MOVE SPACES TO E-LINE
    EVALUATE TF-COND
        WHEN "FLIP"
            STRING "    IF VHN(" DELIMITED BY SIZE HG-D DELIMITED BY SPACE
                   ", 16) >= 128 SUBTRACT 128 FROM VHN(" DELIMITED BY SIZE
                   HG-D DELIMITED BY SPACE ", 16) ELSE ADD 128 TO VHN(" DELIMITED BY SIZE
                   HG-D DELIMITED BY SPACE ", 16) END-IF." DELIMITED BY SIZE INTO E-LINE
        WHEN "CLEAR"
            STRING "    IF VHN(" DELIMITED BY SIZE HG-D DELIMITED BY SPACE
                   ", 16) >= 128 SUBTRACT 128 FROM VHN(" DELIMITED BY SIZE
                   HG-D DELIMITED BY SPACE ", 16) END-IF." DELIMITED BY SIZE INTO E-LINE
        WHEN OTHER
            STRING "    IF VHN(" DELIMITED BY SIZE HG-D DELIMITED BY SPACE
                   ", 16) < 128 ADD 128 TO VHN(" DELIMITED BY SIZE
                   HG-D DELIMITED BY SPACE ", 16) END-IF." DELIMITED BY SIZE INTO E-LINE
    END-EVALUATE
    PERFORM EMIT
    MOVE 16 TO HG-MB
    PERFORM EMIT-HUGE-FILL.

*> fneg fp128 %a: copy, flip the sign
TF-FNEG.
    MOVE A(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO MS-SRC
    MOVE "CC-H1" TO HG-LREG
    PERFORM HUGE-OPERAND
    PERFORM HUGE-DEST
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "FLIP" TO TF-COND
    PERFORM EMIT-TF-SIGN.

*> llvm.fabs/copysign/fmuladd/fma.f128
TF-INTRINSIC.
    MOVE "Y" TO FN-HUGE
    EVALUATE CALLEE
        WHEN "llvm.fabs.f128"
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM HUGE-RESOLVE
            MOVE OPX TO MS-SRC
            MOVE "CC-H1" TO HG-LREG
            PERFORM HUGE-OPERAND
            PERFORM HUGE-DEST
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE "CLEAR" TO TF-COND
            PERFORM EMIT-TF-SIGN
        WHEN "llvm.copysign.f128"
            *> |a| with b's sign: b's sign byte is read before d is written
            MOVE SPLIT-VAL(2) TO OPND
            PERFORM HUGE-RESOLVE
            MOVE OPX TO MS-SRC
            MOVE "CC-H2" TO HG-LREG
            PERFORM HUGE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   " TO CC-H3." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPLIT-VAL(1) TO OPND
            PERFORM HUGE-RESOLVE
            MOVE OPX TO MS-SRC
            MOVE "CC-H1" TO HG-LREG
            PERFORM HUGE-OPERAND
            PERFORM HUGE-DEST
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE "CLEAR" TO TF-COND
            PERFORM EMIT-TF-SIGN
            MOVE SPACES TO E-LINE
            STRING '    IF CC-H3(16:1) >= X"80"' DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "        ADD 128 TO VHN(" DELIMITED BY SIZE HG-D DELIMITED BY SPACE
                   ", 16)" DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING '        MOVE ALL X"FF" TO ' DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "(17:16) END-IF." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN OTHER
            *> fmuladd may fuse or not; fma must fuse. Unfused is only right
            *> for fmuladd, so fma is refused.
            IF CALLEE = "llvm.fma.f128"
                MOVE "cobolc: fmal (a fused multiply-add on long double) is not supported (ROADMAP: long double)"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE SPLIT-VAL(1) TO OPND
            MOVE 1 TO TF-ARGS
            PERFORM EMIT-TF-HARG
            MOVE SPLIT-VAL(2) TO OPND
            MOVE 2 TO TF-ARGS
            PERFORM EMIT-TF-HARG
            MOVE "__multf3" TO TF-NAME
            PERFORM EMIT-TF-CALL
            MOVE "    MOVE CC-HRET TO CC-HARG(1)." TO E-LINE
            PERFORM EMIT
            MOVE SPLIT-VAL(3) TO OPND
            MOVE 2 TO TF-ARGS
            PERFORM EMIT-TF-HARG
            MOVE "__addtf3" TO TF-NAME
            PERFORM EMIT-TF-CALL
            PERFORM EMIT-TF-RESULT
    END-EVALUATE.

*> fcmp PRED fp128 a, b: compiler-rt's __letf2 is -1/0/1 and 1 when
*> unordered, __getf2 the same but -1 when unordered, __unordtf2 0 or 1.
*> Each predicate is one of them against zero; one/ueq need two calls.
TF-FCMP.
    MOVE SPACES TO TF-COND2
    EVALUATE A(1)
        WHEN "oeq" MOVE "__letf2" TO TF-NAME MOVE "= 0" TO TF-COND
        WHEN "une" MOVE "__letf2" TO TF-NAME MOVE "NOT = 0" TO TF-COND
        WHEN "olt" MOVE "__letf2" TO TF-NAME MOVE "< 0" TO TF-COND
        WHEN "ole" MOVE "__letf2" TO TF-NAME MOVE "<= 0" TO TF-COND
        WHEN "ugt" MOVE "__letf2" TO TF-NAME MOVE "> 0" TO TF-COND
        WHEN "uge" MOVE "__letf2" TO TF-NAME MOVE ">= 0" TO TF-COND
        WHEN "ogt" MOVE "__getf2" TO TF-NAME MOVE "> 0" TO TF-COND
        WHEN "oge" MOVE "__getf2" TO TF-NAME MOVE ">= 0" TO TF-COND
        WHEN "ult" MOVE "__getf2" TO TF-NAME MOVE "< 0" TO TF-COND
        WHEN "ule" MOVE "__getf2" TO TF-NAME MOVE "<= 0" TO TF-COND
        WHEN "ord" MOVE "__unordtf2" TO TF-NAME MOVE "= 0" TO TF-COND
        WHEN "uno" MOVE "__unordtf2" TO TF-NAME MOVE "NOT = 0" TO TF-COND
        WHEN "one" MOVE "__letf2" TO TF-NAME MOVE "NOT = 0" TO TF-COND
                   MOVE "= 0" TO TF-COND2
        WHEN "ueq" MOVE "__letf2" TO TF-NAME MOVE "= 0" TO TF-COND
                   MOVE "NOT = 0" TO TF-COND2
        WHEN "true" WHEN "false"
            MOVE SPACES TO E-LINE
            IF A(1) = "true"
                STRING "    MOVE CC-ONE TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
            ELSE
                STRING "    MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
            END-IF
            PERFORM EMIT
            EXIT PARAGRAPH
    END-EVALUATE
    MOVE A(3) TO OPND
    MOVE 1 TO TF-ARGS
    PERFORM EMIT-TF-HARG
    MOVE A(4) TO OPND
    MOVE 2 TO TF-ARGS
    PERFORM EMIT-TF-HARG
    IF TF-COND2 NOT = SPACES
        *> one: ordered and not equal; ueq: unordered or equal
        MOVE TF-NAME TO HG-T3
        MOVE "__unordtf2" TO TF-NAME
        PERFORM EMIT-TF-CALL
        MOVE "    MOVE CC-RET TO T64." TO E-LINE
        PERFORM EMIT
        MOVE HG-T3 TO TF-NAME
    END-IF
    PERFORM EMIT-TF-CALL
    MOVE SPACES TO E-LINE
    EVALUATE TRUE
        WHEN TF-COND2 = SPACES
            STRING "    IF CC-RET " DELIMITED BY SIZE TF-COND DELIMITED BY "  "
                   INTO E-LINE
        WHEN A(1) = "one"
            STRING "    IF T64 = 0 AND CC-RET NOT = 0" DELIMITED BY SIZE INTO E-LINE
        WHEN OTHER
            STRING "    IF T64 NOT = 0 OR CC-RET = 0" DELIMITED BY SIZE INTO E-LINE
    END-EVALUATE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        MOVE CC-ONE TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE ZERO TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> casts with an fp128 side (or bitcast between 128-bit types)
TF-CAST.
    IF OP = "bitcast"
        MOVE A(1) TO HG-TY
        PERFORM HUGE-OF
        MOVE HG-W TO HG-W2
        MOVE A(4) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W2 = 0 OR HG-W = 0 OR HG-W NOT = HG-W2
            MOVE "cobolc: a bitcast between a 128-bit and a narrower type (ROADMAP: long double)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE A(2) TO OPND
        PERFORM HUGE-RESOLVE
        MOVE OPX TO MS-SRC
        MOVE "CC-H1" TO HG-LREG
        PERFORM HUGE-OPERAND
        PERFORM HUGE-DEST
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        EXIT PARAGRAPH
    END-IF
    IF A(1) NOT = "fp128" AND A(4) NOT = "fp128"
        PERFORM TF-CAST-I128
        EXIT PARAGRAPH
    END-IF
    IF A(1) = "fp128"
        *> from long double: fptrunc, fptosi, fptoui
        MOVE A(2) TO OPND
        MOVE 1 TO TF-ARGS
        PERFORM EMIT-TF-HARG
        MOVE 0 TO TF-W
        IF A(4)(1:1) = "i"
            MOVE A(4) TO HG-TY
            PERFORM HUGE-OF
            IF HG-W > 0
                MOVE HG-W TO TF-W
            ELSE
                MOVE A(4) TO TY
                PERFORM TYPE-WIDTH
                MOVE TW TO TF-W
            END-IF
        END-IF
        EVALUATE TRUE
            WHEN OP = "fptrunc" AND A(4) = "double" MOVE "__trunctfdf2" TO TF-NAME
            WHEN OP = "fptrunc" AND A(4) = "float"  MOVE "__trunctfsf2" TO TF-NAME
            WHEN OP = "fptosi" AND TF-W <= 32 AND TF-W > 1 MOVE "__fixtfsi" TO TF-NAME
            WHEN OP = "fptoui" AND TF-W <= 32 AND TF-W > 1 MOVE "__fixunstfsi" TO TF-NAME
            WHEN OP = "fptosi" AND TF-W = 64 MOVE "__fixtfdi" TO TF-NAME
            WHEN OP = "fptoui" AND TF-W = 64 MOVE "__fixunstfdi" TO TF-NAME
            WHEN OP = "fptosi" AND TF-W = 128 MOVE "__fixtfti" TO TF-NAME
            WHEN OP = "fptoui" AND TF-W = 128 MOVE "__fixunstfti" TO TF-NAME
            WHEN OTHER
                MOVE SPACES TO FATAL-MSG
                STRING "cobolc: " DELIMITED BY SIZE OP DELIMITED BY SPACE
                       " from long double to " DELIMITED BY SIZE A(4) DELIMITED BY SPACE
                       " (ROADMAP: long double)" DELIMITED BY SIZE INTO FATAL-MSG
                PERFORM FATAL
        END-EVALUATE
        PERFORM EMIT-TF-CALL
        IF TF-W = 128
            PERFORM EMIT-TF-RESULT
        ELSE
            MOVE SPACES TO E-LINE
            IF TF-W > 1 AND TF-W < 32
                *> the 32-bit result, wrapped to canonical TF-W bits
                COMPUTE NUM-VAL = 2 ** (TF-W - 1)
                PERFORM ED-NUM
                MOVE NUM-TXT TO HG-T1
                COMPUTE NUM-VAL = 2 ** TF-W
                PERFORM ED-NUM
                STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       " = FUNCTION MOD(CC-RET + " DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
                       ", " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                       ") - " DELIMITED BY SIZE HG-T1 DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
            ELSE
                STRING "    MOVE CC-RET TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       "." DELIMITED BY SIZE INTO E-LINE
            END-IF
            PERFORM EMIT
        END-IF
        EXIT PARAGRAPH
    END-IF
    *> to long double: fpext, sitofp, uitofp
    MOVE 0 TO TF-W
    IF A(1)(1:1) = "i"
        MOVE A(1) TO HG-TY
        PERFORM HUGE-OF
        IF HG-W > 0
            MOVE HG-W TO TF-W
        ELSE
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            MOVE TW TO TF-W
        END-IF
    END-IF
    EVALUATE TRUE
        WHEN OP = "fpext" AND A(1) = "double" MOVE "__extenddftf2" TO TF-NAME
        WHEN OP = "fpext" AND A(1) = "float"  MOVE "__extendsftf2" TO TF-NAME
        WHEN OP = "sitofp" AND TF-W <= 32 MOVE "__floatsitf" TO TF-NAME
        WHEN OP = "uitofp" AND TF-W <= 32 MOVE "__floatunsitf" TO TF-NAME
        WHEN OP = "sitofp" AND TF-W <= 64 MOVE "__floatditf" TO TF-NAME
        WHEN OP = "uitofp" AND TF-W < 64 MOVE "__floatditf" TO TF-NAME
        WHEN OP = "uitofp" AND TF-W = 64 MOVE "__floatunditf" TO TF-NAME
        WHEN OP = "sitofp" AND TF-W = 128 MOVE "__floattitf" TO TF-NAME
        WHEN OP = "uitofp" AND TF-W = 128 MOVE "__floatuntitf" TO TF-NAME
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "cobolc: " DELIMITED BY SIZE OP DELIMITED BY SPACE
                   " from " DELIMITED BY SIZE A(1) DELIMITED BY SPACE
                   " to long double (ROADMAP: long double)" DELIMITED BY SIZE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    IF TF-W = 128
        MOVE A(2) TO OPND
        MOVE 1 TO TF-ARGS
        PERFORM EMIT-TF-HARG
    ELSE
        MOVE A(1) TO FCTX
        MOVE A(2) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE SPACES TO E-LINE
        IF OP = "uitofp" AND TF-W NOT = 32 AND TF-W NOT = 64
            *> a narrow unsigned value is canonical signed in its slot
            COMPUTE NUM-VAL = 2 ** TF-W
            PERFORM ED-NUM
            STRING "    COMPUTE CC-ARG(1) = FUNCTION MOD(" DELIMITED BY SIZE
                   OPE DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   NUM-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
        ELSE
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO CC-ARG(1)." DELIMITED BY SIZE INTO E-LINE
        END-IF
        PERFORM EMIT
    END-IF
    PERFORM EMIT-TF-CALL
    PERFORM EMIT-TF-RESULT.

*> float/double to and from i128 (no fp128 on either side): compiler-rt's
*> __fixsfti, __floattidf and friends, in the same bitcode as the
*> long double routines (gcc torture pr49218)
TF-CAST-I128.
    MOVE A(4) TO HG-TY
    PERFORM HUGE-OF
    IF HG-W NOT = 128
        MOVE A(1) TO HG-TY
        PERFORM HUGE-OF
    END-IF
    IF HG-W NOT = 128 OR
       (A(1) NOT = "float" AND A(1) NOT = "double" AND A(4) NOT = "float" AND A(4) NOT = "double")
        MOVE SPACES TO FATAL-MSG
        STRING "cobolc: " DELIMITED BY SIZE OP DELIMITED BY SPACE
               " between " DELIMITED BY SIZE A(1) DELIMITED BY SPACE " and " DELIMITED BY SIZE
               A(4) DELIMITED BY SPACE " (ROADMAP 19b)" DELIMITED BY SIZE INTO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE SPACES TO TF-NAME
    EVALUATE TRUE
        WHEN OP = "fptosi" AND A(1) = "float"  MOVE "__fixsfti" TO TF-NAME
        WHEN OP = "fptosi" AND A(1) = "double" MOVE "__fixdfti" TO TF-NAME
        WHEN OP = "fptoui" AND A(1) = "float"  MOVE "__fixunssfti" TO TF-NAME
        WHEN OP = "fptoui" AND A(1) = "double" MOVE "__fixunsdfti" TO TF-NAME
        WHEN OP = "sitofp" AND A(4) = "float"  MOVE "__floattisf" TO TF-NAME
        WHEN OP = "sitofp" AND A(4) = "double" MOVE "__floattidf" TO TF-NAME
        WHEN OP = "uitofp" AND A(4) = "float"  MOVE "__floatuntisf" TO TF-NAME
        WHEN OP = "uitofp" AND A(4) = "double" MOVE "__floatuntidf" TO TF-NAME
    END-EVALUATE
    IF TF-NAME = SPACES
        MOVE SPACES TO FATAL-MSG
        STRING "cobolc: " DELIMITED BY SIZE OP DELIMITED BY SPACE
               " from " DELIMITED BY SIZE A(1) DELIMITED BY SPACE " to " DELIMITED BY SIZE
               A(4) DELIMITED BY SPACE " (ROADMAP 19b)" DELIMITED BY SIZE INTO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF OP = "fptosi" OR OP = "fptoui"
        MOVE A(1) TO FCTX
        MOVE A(2) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " TO CC-ARG(1)." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        PERFORM EMIT-TF-CALL
        PERFORM EMIT-TF-RESULT
    ELSE
        MOVE A(2) TO OPND
        MOVE 1 TO TF-ARGS
        PERFORM EMIT-TF-HARG
        PERFORM EMIT-TF-CALL
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-RET TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

*> zext/sext into a huge type, trunc out of one (or huge to huge)
HUGE-CAST.
    MOVE A(2) TO OPND
    PERFORM HUGE-RESOLVE
    MOVE OPX TO M1
    MOVE A(1) TO HG-TY
    PERFORM HUGE-OF
    MOVE HG-W TO HG-W2
    MOVE A(4) TO HG-TY
    PERFORM HUGE-OF
    *> HG-W2: source width if huge, HG-W: destination width if huge
    EVALUATE TRUE
        WHEN HG-W2 > 0 AND HG-W > 0
            MOVE M1 TO MS-SRC
            PERFORM HUGE-OPERAND
            PERFORM HUGE-DEST
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   " TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            IF OP = "zext"
                *> zero past the source's bytes
                COMPUTE HG-MB = HG-W2 / 8
                COMPUTE NUM-VAL = HG-MB + 1
                PERFORM ED-NUM
                MOVE NUM-TXT TO HG-T2
                COMPUTE NUM-VAL = 32 - HG-MB
                IF NUM-VAL > 0
                    PERFORM ED-NUM
                    MOVE SPACES TO E-LINE
                    STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE
                           HG-VD DELIMITED BY SPACE "(" DELIMITED BY SIZE
                           HG-T2 DELIMITED BY SPACE ":" DELIMITED BY SIZE
                           NUM-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
                           INTO E-LINE
                    PERFORM EMIT
                END-IF
            END-IF
            IF OP = "trunc"
                COMPUTE HG-MB = HG-W / 8
                PERFORM EMIT-HUGE-FILL
            END-IF
        WHEN HG-W > 0
            *> zext/sext of a value of at most 64 bits: through T64
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            IF TW > 64
                MOVE "an extension from an integer of 65 to 120 bits to one wider (ROADMAP 19b)"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            IF OP = "zext" AND TW NOT = 1 AND FUNCTION MOD(TW, 8) NOT = 0
                MOVE "a zext from an odd width to one wider than 120 bits (ROADMAP 19b)"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            PERFORM HUGE-DEST
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " TO T64." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE T64B TO " DELIMITED BY SIZE HG-VD DELIMITED BY SPACE
                   "(1:8)." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            IF OP = "sext"
                MOVE SPACES TO E-LINE
                STRING '    IF T64 < 0 MOVE ALL X"FF" TO ' DELIMITED BY SIZE
                       HG-VD DELIMITED BY SPACE
                       "(9:24) ELSE MOVE LOW-VALUES TO " DELIMITED BY SIZE
                       HG-VD DELIMITED BY SPACE "(9:24) END-IF." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
            ELSE
                *> the source's own bytes, zeros above
                COMPUTE HG-MB = (TW + 7) / 8
                COMPUTE NUM-VAL = HG-MB + 1
                PERFORM ED-NUM
                MOVE NUM-TXT TO HG-T2
                COMPUTE NUM-VAL = 32 - HG-MB
                PERFORM ED-NUM
                MOVE SPACES TO E-LINE
                STRING "    MOVE LOW-VALUES TO " DELIMITED BY SIZE
                       HG-VD DELIMITED BY SPACE "(" DELIMITED BY SIZE
                       HG-T2 DELIMITED BY SPACE ":" DELIMITED BY SIZE
                       NUM-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
            END-IF
        WHEN OTHER
            *> trunc to at most 64 bits: the low 8 bytes into T64, then as
            *> any other trunc of T64
            MOVE A(4) TO TY
            PERFORM TYPE-WIDTH
            IF TW > 64
                MOVE "a trunc from an integer wider than 120 bits to one of 65 to 120 (ROADMAP 19b)"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE M1 TO MS-SRC
            PERFORM HUGE-OPERAND
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
                   "(1:8) TO T64B." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            EVALUATE TW
                WHEN 64
                    MOVE SPACES TO E-LINE
                    STRING "    MOVE T64 TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                           "." DELIMITED BY SIZE INTO E-LINE
                    PERFORM EMIT
                WHEN 8 WHEN 16 WHEN 32
                    MOVE TW TO LOWB-W
                    PERFORM EMIT-LOW-BYTES-T64
                WHEN OTHER
                    MOVE "    MOVE T64 TO TBIG." TO E-LINE
                    PERFORM EMIT
                    PERFORM EMIT-WRAP-TBIG
            END-EVALUATE
    END-EVALUATE.

*> --------------------------------------------------------- terminators
DO-BR.
    IF A(1) = "label"
        MOVE A(2) TO PR-IN
        PERFORM MAKE-PARA
        MOVE SPACES TO E-LINE
        STRING "    GO TO " DELIMITED BY SIZE PARA DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE PARA TO RE-PARA
        MOVE "U" TO RE-KIND
        PERFORM REC-EDGE
    ELSE
        MOVE A(2) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE A(6) TO PR-IN
        PERFORM MAKE-PARA
        MOVE PARA TO PARA2
        MOVE A(4) TO PR-IN
        PERFORM MAKE-PARA
        MOVE SPACES TO E-LINE
        STRING "    IF " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " NOT = 0 GO TO " DELIMITED BY SIZE PARA DELIMITED BY SPACE
               " ELSE GO TO " DELIMITED BY SIZE PARA2 DELIMITED BY SPACE
               " END-IF." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE "C" TO RE-KIND
        MOVE PARA TO RE-PARA
        PERFORM REC-EDGE
        MOVE PARA2 TO RE-PARA
        PERFORM REC-EDGE
    END-IF.

*> ---- computed goto (GCC's labels-as-values) --------------------------
*> blockaddress(@f, %bb) anywhere in the line -> its number. The label's
*> "address" is just a ticket that DO-INDIRECTBR knows how to redeem.
NORMALIZE-BLOCKADDR.
    MOVE 0 TO BA-CNT
    INSPECT LN(1:LN-LEN) TALLYING BA-CNT FOR ALL "blockaddress("
    IF BA-CNT = 0
        EXIT PARAGRAPH
    END-IF
    *> not inside a string: the translator's own IR has c"blockaddress(\00".
    *> LLVM writes a quote inside a string as \22, so raw quotes toggle.
    MOVE 1 TO BA-I
    MOVE "N" TO BA-INSTR
    PERFORM UNTIL BA-I > LN-LEN - 13
        IF LN(BA-I:1) = '"'
            IF BA-INSTR = "N" MOVE "Y" TO BA-INSTR ELSE MOVE "N" TO BA-INSTR END-IF
        END-IF
        IF BA-INSTR = "N" AND LN(BA-I:13) = "blockaddress("
            COMPUTE BA-J = BA-I + 13
            PERFORM UNTIL BA-J > LN-LEN
                IF LN(BA-J:1) = ")"
                    EXIT PERFORM
                END-IF
                ADD 1 TO BA-J
            END-PERFORM
            IF BA-J > LN-LEN OR BA-J - BA-I - 13 > 512
                MOVE "malformed blockaddress (ROADMAP 13: computed goto)"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE SPACES TO BA-ARGS BA-FN BA-LBL
            MOVE LN(BA-I + 13:BA-J - BA-I - 13) TO BA-ARGS
            UNSTRING BA-ARGS DELIMITED BY "," INTO BA-FN BA-LBL
            MOVE FUNCTION TRIM(BA-FN) TO BA-FN
            MOVE BA-FN(2:) TO BA-FN
            INSPECT BA-FN REPLACING ALL "." BY "_"
            MOVE FUNCTION TRIM(BA-LBL) TO BA-LBL
            MOVE BA-LBL(2:) TO BA-LBL
            PERFORM BA-LOOKUP
            MOVE BA-ID TO NUM-VAL
            MOVE BA-I TO CX-START
            MOVE BA-J TO CX-RP
            PERFORM CX-SPLICE
        END-IF
        ADD 1 TO BA-I
    END-PERFORM.

*> BA-FN (C name, "." -> "_") + BA-LBL (no "%") -> BA-ID
BA-LOOKUP.
    MOVE SPACES TO BA-WANT
    STRING BA-FN DELIMITED BY SPACE "%" DELIMITED BY SIZE
           BA-LBL DELIMITED BY SPACE INTO BA-WANT
    MOVE 0 TO BA-K
    PERFORM VARYING BA-ID FROM 1 BY 1 UNTIL BA-ID > BA-N
        IF BA-KEY(BA-ID) = BA-WANT
            MOVE BA-ID TO BA-K
            EXIT PERFORM
        END-IF
    END-PERFORM
    IF BA-K = 0
        IF BA-N >= 8192
            MOVE "more than 8192 label addresses (ROADMAP 13)" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO BA-N
        MOVE BA-WANT TO BA-KEY(BA-N)
        MOVE BA-N TO BA-K
    END-IF
    COMPUTE BA-ID = 2130706432 + BA-K.

*> indirectbr ptr %p, [label %a, label %b, ...]
*> LLVM lists every block the jump can reach. Label numbers are handed out
*> in order of first sight, so one function's labels are (nearly) dense,
*> and COBOL has had a computed goto since 1960: GO TO ... DEPENDING ON,
*> which GnuCOBOL compiles to a C switch. Sparse sets fall back to an
*> EVALUATE. Anything else is a jump to nowhere: crash like a segfault.
DO-INDIRECTBR.
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPX TO IB-OPX
    *> the target list, at full length: one per PERFORM return point in
    *> cobc's C, which made 9,873 bytes of it in the translator itself
    MOVE TOK-LEN(A-K(3)) TO IB-LEN
    IF IB-LEN > 1048576
        MOVE "indirectbr target list over 1 MB (ROADMAP 13)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE LN(TOK-POS(A-K(3)):IB-LEN) TO IB-TXT
    MOVE 0 TO IB-N
    MOVE 1 TO BA-I
    PERFORM UNTIL BA-I > IB-LEN
        IF IB-TXT(BA-I:1) = "%"
            COMPUTE BA-J = BA-I + 1
            PERFORM UNTIL BA-J > IB-LEN
                IF IB-TXT(BA-J:1) = "," OR IB-TXT(BA-J:1) = "]"
                   OR IB-TXT(BA-J:1) = SPACE
                    EXIT PERFORM
                END-IF
                ADD 1 TO BA-J
            END-PERFORM
            IF IB-N >= 8192
                MOVE "indirectbr with over 8192 targets (ROADMAP 13)" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            ADD 1 TO IB-N
            MOVE SPACES TO PR-IN BA-LBL
            MOVE IB-TXT(BA-I:BA-J - BA-I) TO PR-IN
            MOVE IB-TXT(BA-I + 1:BA-J - BA-I - 1) TO BA-LBL
            PERFORM MAKE-PARA
            MOVE PARA TO IB-PARA(IB-N)
            MOVE FN-NAME TO BA-FN
            PERFORM BA-LOOKUP
            MOVE BA-ID TO IB-ID(IB-N)
            MOVE BA-J TO BA-I
        END-IF
        ADD 1 TO BA-I
    END-PERFORM
    ADD 1 TO IB-SEQ
    MOVE IB-SEQ TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO IB-BAD
    STRING "IB-BAD-" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE INTO IB-BAD
    IF IB-N > 0
        MOVE IB-ID(1) TO IB-LO
        MOVE IB-ID(1) TO IB-HI
        PERFORM VARYING BA-K FROM 2 BY 1 UNTIL BA-K > IB-N
            IF IB-ID(BA-K) < IB-LO
                MOVE IB-ID(BA-K) TO IB-LO
            END-IF
            IF IB-ID(BA-K) > IB-HI
                MOVE IB-ID(BA-K) TO IB-HI
            END-IF
        END-PERFORM
    END-IF
    EVALUATE TRUE
        WHEN IB-N = 0
            CONTINUE
        WHEN IB-HI - IB-LO < 2 * IB-N + 16
            PERFORM EMIT-IB-GO-DEPENDING
        WHEN OTHER
            PERFORM EMIT-IB-EVALUATE
    END-EVALUATE
    *> fell through: not one of this function's label addresses
    MOVE SPACES TO E-LINE
    STRING IB-BAD DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE '    DISPLAY "cobolc: computed goto to a bad label address" UPON SYSERR.'
        TO E-LINE
    PERFORM EMIT
    MOVE "    MOVE 139 TO RETURN-CODE." TO E-LINE
    PERFORM EMIT
    MOVE "    STOP RUN." TO E-LINE
    PERFORM EMIT.

*> IF v in [lo, hi]: T32 = v - lo + 1, GO TO (one paragraph per slot,
*> IB-BAD for gaps) DEPENDING ON T32. Out of range falls through.
EMIT-IB-GO-DEPENDING.
    MOVE IB-LO TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO IB-LO-TXT
    MOVE IB-HI TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE IB-OPX DELIMITED BY SPACE
           " >= " DELIMITED BY SIZE IB-LO-TXT DELIMITED BY SPACE
           " AND " DELIMITED BY SIZE IB-OPX DELIMITED BY SPACE
           " <= " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        COMPUTE T32 = " DELIMITED BY SIZE IB-OPX DELIMITED BY SPACE
           " - " DELIMITED BY SIZE IB-LO-TXT DELIMITED BY SPACE
           " + 1" DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "        GO TO" TO E-LINE
    PERFORM EMIT
    PERFORM VARYING IB-V FROM IB-LO BY 1 UNTIL IB-V > IB-HI
        MOVE IB-BAD TO PARA
        PERFORM VARYING BA-K FROM 1 BY 1 UNTIL BA-K > IB-N
            IF IB-ID(BA-K) = IB-V
                MOVE IB-PARA(BA-K) TO PARA
                EXIT PERFORM
            END-IF
        END-PERFORM
        MOVE SPACES TO E-LINE
        STRING "            " DELIMITED BY SIZE PARA DELIMITED BY SPACE
               INTO E-LINE
        PERFORM EMIT
        IF PARA NOT = IB-BAD
            MOVE PARA TO RE-PARA
            MOVE "C" TO RE-KIND
            PERFORM REC-EDGE
        END-IF
    END-PERFORM
    MOVE "            DEPENDING ON T32" TO E-LINE
    PERFORM EMIT
    MOVE "    END-IF." TO E-LINE
    PERFORM EMIT.

EMIT-IB-EVALUATE.
    MOVE SPACES TO E-LINE
    STRING "    EVALUATE " DELIMITED BY SIZE IB-OPX DELIMITED BY SPACE
           INTO E-LINE
    PERFORM EMIT
    PERFORM VARYING BA-K FROM 1 BY 1 UNTIL BA-K > IB-N
        MOVE IB-ID(BA-K) TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "        WHEN " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               " GO TO " DELIMITED BY SIZE IB-PARA(BA-K) DELIMITED BY SPACE
               INTO E-LINE
        PERFORM EMIT
        MOVE IB-PARA(BA-K) TO RE-PARA
        MOVE "C" TO RE-KIND
        PERFORM REC-EDGE
    END-PERFORM
    MOVE SPACES TO E-LINE
    STRING "        WHEN OTHER GO TO " DELIMITED BY SIZE
           IB-BAD DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE "    END-EVALUATE." TO E-LINE
    PERFORM EMIT.

*> switch T v, label %default [      (cases follow on their own lines)
DO-SWITCH.
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE A(4) TO PR-IN
    PERFORM MAKE-PARA
    MOVE PARA TO SW-DEFAULT
    MOVE SPACES TO E-LINE
    STRING "    EVALUATE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
           INTO E-LINE
    PERFORM EMIT
    MOVE "Y" TO IN-SWITCH
    *> a switch with zero cases is printed as "[" "]" on one line
    IF A(AN) = "[]"
        PERFORM CLOSE-SWITCH
    END-IF.

SWITCH-CASE-LINE.
    IF TOK(1) = "]"
        PERFORM CLOSE-SWITCH
        EXIT PARAGRAPH
    END-IF
    *> TOK = T value "label" %dest
    MOVE TOK(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE TOK(4) TO PR-IN
    PERFORM MAKE-PARA
    MOVE SPACES TO E-LINE
    STRING "        WHEN " DELIMITED BY SIZE OPX DELIMITED BY SPACE
           " GO TO " DELIMITED BY SIZE PARA DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE PARA TO RE-PARA
    MOVE "C" TO RE-KIND
    PERFORM REC-EDGE.

CLOSE-SWITCH.
    MOVE SPACES TO E-LINE
    STRING "        WHEN OTHER GO TO " DELIMITED BY SIZE
           SW-DEFAULT DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE SW-DEFAULT TO RE-PARA
    MOVE "C" TO RE-KIND
    PERFORM REC-EDGE
    MOVE "    END-EVALUATE." TO E-LINE
    PERFORM EMIT
    MOVE "N" TO IN-SWITCH.

DO-RET.
    MOVE A(1) TO HG-TY
    PERFORM HUGE-OF
    IF A(1)(1:1) = "{" OR A(1)(1:1) = "%" OR A(1)(1:1) = "[" OR A(1)(1:2) = "<{"
       OR (A(1)(1:1) = "<" AND A(1)(2:1) IS NUMERIC)
        *> an aggregate result: its leaves go just below this frame's top
        *> (dead once we return, and the caller reads them right away), and
        *> CC-RET points there
        MOVE A(1) TO TS-TY
        PERFORM TYPE-SIZE
        COMPUTE NUM-VAL = TS-SIZE + 15
        COMPUTE NUM-VAL = NUM-VAL - FUNCTION MOD(NUM-VAL, 16)
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE FRAME-SP TO CC-RET. SUBTRACT " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE " FROM CC-RET." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE "CC-RET" TO AG-ADDR
        MOVE A(2) TO AG-VAL
        MOVE A(1) TO FL-IN
        MOVE "S" TO AG-DIR
        PERFORM AGG-MEM
    ELSE IF HG-W > 0
        MOVE "Y" TO FN-HUGE
        MOVE A(2) TO OPND
        PERFORM HUGE-RESOLVE
        MOVE OPX TO MS-SRC
        PERFORM HUGE-OPERAND
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE HG-VS DELIMITED BY SPACE
               " TO CC-HRET." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    ELSE IF A(1) NOT = "void"
        MOVE A(1) TO FCTX
        MOVE A(2) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE A(1) TO IW-TY
        PERFORM IS-WIDE-TY
        MOVE SPACES TO E-LINE
        IF IW = "Y"
            STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
                   " TO CC-WRET." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        ELSE
            MOVE OPX TO MS-SRC
            MOVE "CC-RET" TO MS-DST
            MOVE "CC-RETX" TO VXD
            PERFORM EMIT-MOVE-TO-REG
        END-IF
    END-IF END-IF END-IF
    MOVE "    MOVE FRAME-SP TO CC-SP." TO E-LINE
    PERFORM EMIT
    MOVE "    GOBACK." TO E-LINE
    PERFORM EMIT.

*> =====================================================================
*> Globals
*> =====================================================================
*> @name = [linkage...] global|constant T init [, align N]
PARSE-GLOBAL.
    MOVE "N" TO G-SKIP
    *> wasm32 emits "@__main_void = hidden alias ..." for main(void)
    PERFORM VARYING K FROM 3 BY 1 UNTIL K > TOK-N
        IF TOK(K) = "alias" OR TOK(K) = "ifunc"
            MOVE "Y" TO G-SKIP
            EXIT PARAGRAPH
        END-IF
    END-PERFORM
    MOVE 0 TO K2
    PERFORM VARYING K FROM 3 BY 1 UNTIL K > TOK-N OR K2 > 0
        IF TOK(K) = "global" OR TOK(K) = "constant"
            MOVE K TO K2
        END-IF
    END-PERFORM
    MOVE "N" TO G-EXT
    PERFORM VARYING K FROM 3 BY 1 UNTIL K >= K2 OR K2 = 0
        IF TOK(K) = "external" OR TOK(K) = "extern_weak"
            MOVE "Y" TO G-EXT
        END-IF
    END-PERFORM
    IF K2 = 0 OR K2 + 1 > TOK-N OR (G-EXT = "N" AND K2 + 2 > TOK-N)
        MOVE "unsupported global (alias or malformed?)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE TOK(K2 + 1) TO G-TY
    IF G-EXT = "Y"
        *> we are the linker now: give it zeroed storage
        MOVE "zeroinitializer" TO G-INIT
        MOVE 15 TO GI-LEN
    ELSE
        *> straight from the line: an initializer can be longer than a token
        MOVE LN(TOK-POS(K2 + 2):TOK-LEN(K2 + 2)) TO G-INIT
        MOVE TOK-LEN(K2 + 2) TO GI-LEN
    END-IF
    MOVE 8 TO ALIGN-N
    PERFORM VARYING K FROM K2 BY 1 UNTIL K >= TOK-N
        IF TOK(K) = "align"
            MOVE FUNCTION NUMVAL(TOK(K + 1)) TO ALIGN-N
        END-IF
    END-PERFORM.

*> [{ i32 65535, ptr @f, ptr null }, ...] -> CT-TABLE, run before main
REGISTER-CTORS.
    MOVE G-INIT TO WK-INIT1
    PERFORM STRIP-AGGREGATE
    PERFORM SPLIT-ARGS
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        PERFORM PIECE-REST
        MOVE WK-VAL TO WK-INIT1
        PERFORM STRIP-AGGREGATE
        MOVE PARGS TO S2-SRC
        MOVE PARGS-LEN TO S2-LEN
        PERFORM SPLIT2
        IF CT-N < 64 AND S2-N >= 2
            ADD 1 TO CT-N
            MOVE S2-ITEM(1) TO LW-IN
            PERFORM LAST-WORD
            MOVE FUNCTION NUMVAL(LW-OUT) TO CT-PRIO(CT-N)
            MOVE S2-ITEM(2) TO LW-IN
            PERFORM LAST-WORD
            MOVE SPACES TO CT-NAME(CT-N)
            MOVE LW-OUT(2:) TO CT-NAME(CT-N)
        END-IF
    END-PERFORM.

RECORD-ALIAS.
    IF AL-N >= 1024
        MOVE "more than 1024 aliases" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO AL-N
    MOVE TOK(1) TO AL-NAME(AL-N)
    MOVE SPACES TO AL-TGT(AL-N)
    MOVE "N" TO AL-DONE(AL-N)
    PERFORM VARYING K FROM TOK-N BY -1 UNTIL K < 3
        IF TOK(K)(1:1) = "@"
            MOVE TOK(K) TO AL-TGT(AL-N)
            EXIT PERFORM
        END-IF
    END-PERFORM
    IF AL-TGT(AL-N) = SPACES
        MOVE "alias of a constant expression (not supported)" TO FATAL-MSG
        PERFORM FATAL
    END-IF.

*> After pass 1: an alias of a function becomes a function-table entry
*> pointing at it; an alias of data becomes a global at the same address.
*> Repeat, because aliases can name aliases.
RESOLVE-ALIASES.
    MOVE "Y" TO AL-PROGRESS
    PERFORM UNTIL AL-PROGRESS = "N"
        MOVE "N" TO AL-PROGRESS
        PERFORM VARYING AL-I FROM 1 BY 1 UNTIL AL-I > AL-N
            IF AL-DONE(AL-I) = "N"
                MOVE AL-TGT(AL-I) TO LK-NAME
                PERFORM FIND-FUNC
                IF FN-T-IDX > 0
                    ADD 1 TO FN-T-N
                    MOVE AL-NAME(AL-I)(2:) TO FN-T-NAME(FN-T-N)
                    MOVE "N" TO FN-T-TAKEN(FN-T-N)
                    MOVE FN-T-DEF(FN-T-IDX) TO FN-T-DEF(FN-T-N)
                    MOVE FN-T-IDX TO FN-T-ALIAS(FN-T-N)
                    MOVE "Y" TO AL-DONE(AL-I) AL-PROGRESS
                ELSE
                    PERFORM FIND-GLOBAL
                    IF LK-FOUND = "Y"
                        ADD 1 TO SYM-N
                        MOVE SYM-N TO SYM-GN
                        MOVE AL-NAME(AL-I) TO SYM-NAME(SYM-N)
                        MOVE "G" TO SYM-KIND(SYM-N)
                        MOVE LK-VAL TO SYM-VAL(SYM-N)
                        MOVE "Y" TO AL-DONE(AL-I) AL-PROGRESS
                    END-IF
                END-IF
            END-IF
        END-PERFORM
    END-PERFORM.

*> $COBOLC_MEM (bytes; bin/c2cob --mem converts 64M etc.) -> memory map.
*> 256 MB is GnuCOBOL's limit for one data item.
SET-MEMORY-MAP.
    MOVE SPACES TO MEM-ENV
    ACCEPT MEM-ENV FROM ENVIRONMENT "COBOLC_MEM"
    IF MEM-ENV NOT = SPACES
        IF FUNCTION TEST-NUMVAL(MEM-ENV) NOT = 0
            MOVE "COBOLC_MEM must be a number of bytes (use c2cob --mem=64M)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        COMPUTE MEM-SIZE = FUNCTION NUMVAL(MEM-ENV)
    END-IF
    IF MEM-SIZE < 2097152 OR MEM-SIZE > 268435456
       OR FUNCTION MOD(MEM-SIZE, 65536) NOT = 0
        MOVE "memory must be 2 MB..256 MB, a multiple of 64 KiB (ROADMAP 14)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    *> a quarter for the stack, up to 1 MB (4 MB of memory: 1 MB of stack)
    IF MEM-SIZE / 4 < MEM-STACK
        COMPUTE MEM-STACK = MEM-SIZE / 4
    END-IF
    COMPUTE MEM-HEAP-END = MEM-SIZE - MEM-STACK.

*> Linker-provided symbols get the addresses our memory map implies.
PATCH-LINKER-SYMBOLS.
    COMPUTE HEAP-BASE = GLOBAL-BRK + 16 - FUNCTION MOD(GLOBAL-BRK, 16)
    IF HEAP-BASE >= MEM-HEAP-END
        MOVE "globals don't fit in memory: use c2cob --mem=64M (ROADMAP 14)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM VARYING K2 FROM 1 BY 1 UNTIL K2 > SYM-GN
        EVALUATE SYM-NAME(K2)
            WHEN "@__heap_base" WHEN "@__data_end"
                MOVE HEAP-BASE TO SYM-VAL(K2)
            WHEN "@__heap_end" WHEN "@__stack_low"
                MOVE MEM-HEAP-END TO SYM-VAL(K2)
            WHEN "@__stack_high"
                MOVE MEM-SIZE TO SYM-VAL(K2)
            WHEN "@__global_base"
                MOVE 1024 TO SYM-VAL(K2)
        END-EVALUATE
    END-PERFORM.

*> pass 1: give the global an address
ALLOCATE-GLOBAL.
    PERFORM PARSE-GLOBAL
    IF G-SKIP = "Y"
        PERFORM RECORD-ALIAS
        EXIT PARAGRAPH
    END-IF
    MOVE G-TY TO TS-TY
    PERFORM TYPE-SIZE
    IF FUNCTION MOD(GLOBAL-BRK, ALIGN-N) NOT = 0
        COMPUTE GLOBAL-BRK = GLOBAL-BRK + ALIGN-N
                           - FUNCTION MOD(GLOBAL-BRK, ALIGN-N)
    END-IF
    MOVE GLOBAL-BRK TO G-ADDR
    ADD TS-SIZE TO GLOBAL-BRK
    IF GLOBAL-BRK > MEM-HEAP-END
        MOVE "globals do not fit below the stack: raise c2cob --mem" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF TOK-LEN(1) > 128
        MOVE "global name over 128 characters" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO SYM-N
    MOVE SYM-N TO SYM-GN
    MOVE TOK(1) TO SYM-NAME(SYM-N)
    MOVE "G" TO SYM-KIND(SYM-N)
    MOVE G-ADDR TO SYM-VAL(SYM-N).

*> pass 2: write its initializer into COBOLC-INIT
INIT-GLOBAL.
    PERFORM PARSE-GLOBAL
    IF G-SKIP = "Y"
        EXIT PARAGRAPH
    END-IF
    IF TOK(1) = "@llvm.global_ctors"
        PERFORM REGISTER-CTORS
        EXIT PARAGRAPH
    END-IF
    MOVE TOK(1) TO LK-NAME
    PERFORM FIND-GLOBAL
    MOVE LK-VAL TO G-ADDR
    MOVE "I" TO EMIT-TO
    *> Zero-copy: every nested constant is a piece of G-INIT, so the walk
    *> keeps positions, not copies. A frame per aggregate being walked (an
    *> array or struct, with a scan position); scalars are stored as
    *> they're met. Arrays of any length; nesting up to 64 deep.
    MOVE 0 TO FR-N
    MOVE G-TY TO IV-TY
    MOVE 1 TO IV-POS
    MOVE GI-LEN TO IV-LEN
    MOVE G-ADDR TO IV-ADDR
    PERFORM INIT-VALUE
    PERFORM UNTIL FR-N = 0
        PERFORM INIT-NEXT-ELEMENT
    END-PERFORM
    MOVE "B" TO EMIT-TO.

*> one constant: IV-TY at IV-ADDR, text G-INIT(IV-POS:IV-LEN). Stores a
*> scalar or a string now; opens a frame for an aggregate.
INIT-VALUE.
    PERFORM UNTIL IV-LEN = 0 OR G-INIT(IV-POS:1) NOT = SPACE
        ADD 1 TO IV-POS
        SUBTRACT 1 FROM IV-LEN
    END-PERFORM
    PERFORM UNTIL IV-LEN = 0 OR G-INIT(IV-POS + IV-LEN - 1:1) NOT = SPACE
        SUBTRACT 1 FROM IV-LEN
    END-PERFORM
    IF IV-LEN = 0
        MOVE "empty constant in a global initializer" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    EVALUATE TRUE
        WHEN G-INIT(IV-POS:IV-LEN) = "zeroinitializer"
          OR G-INIT(IV-POS:IV-LEN) = "undef"
          OR G-INIT(IV-POS:IV-LEN) = "poison"
            *> CC-MEM starts as LOW-VALUES: nothing to do
            CONTINUE
        WHEN G-INIT(IV-POS:2) = 'c"'
            MOVE SPACES TO CS-BUF
            MOVE G-INIT(IV-POS:IV-LEN) TO CS-BUF(1:IV-LEN)
            MOVE IV-ADDR TO G-OFF
            PERFORM INIT-CSTRING
        WHEN IV-TY(1:1) = "[" OR (IV-TY(1:1) = "<" AND IV-TY(2:1) IS NUMERIC)
            PERFORM OPEN-ARRAY-FRAME
        WHEN IV-TY(1:1) = "%" OR IV-TY(1:1) = "{" OR IV-TY(1:2) = "<{"
            PERFORM OPEN-STRUCT-FRAME
        WHEN OTHER
            IF IV-LEN > 8192
                MOVE "a scalar constant longer than 8 KB" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE IV-TY TO TS-TY
            PERFORM TYPE-SIZE
            MOVE IV-ADDR TO G-OFF
            MOVE IV-TY TO FCTX
            MOVE SPACES TO OPND
            MOVE G-INIT(IV-POS:IV-LEN) TO OPND
            PERFORM INIT-SCALAR
    END-EVALUATE.

*> "[T a, T b, ...]": sizes are computed before anything else (sizing an
*> anonymous struct registers it, which runs SPLIT-ARGS).
OPEN-ARRAY-FRAME.
    PERFORM PUSH-FRAME
    MOVE "A" TO FR-KIND(FR-N)
    MOVE IV-TY TO TS-TY
    PERFORM ARRAY-ELEM
    MOVE TS-ELEM TO FR-ETY(FR-N)
    MOVE TS-ELEM TO TS-TY
    PERFORM TYPE-SIZE
    MOVE TS-SIZE TO FR-ESIZE(FR-N)
    *> (a vector's is "<T a, T b>")
    IF G-INIT(IV-POS:1) NOT = "[" AND G-INIT(IV-POS:1) NOT = "<"
        MOVE "array initializer that is not [ ... ]" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    COMPUTE FR-POS(FR-N) = IV-POS + 1
    COMPUTE FR-END(FR-N) = IV-POS + IV-LEN - 1.

*> "{ T a, T b }" or "<{ ... }>", against the struct's computed layout
OPEN-STRUCT-FRAME.
    MOVE IV-TY TO TS-TY
    PERFORM TYPE-SIZE
    MOVE IV-TY TO FS-NAME
    PERFORM FIND-STRUCT
    PERFORM PUSH-FRAME
    MOVE "S" TO FR-KIND(FR-N)
    MOVE FS-IDX TO FR-SIDX(FR-N)
    IF G-INIT(IV-POS:2) = "<{"
        COMPUTE FR-POS(FR-N) = IV-POS + 2
        COMPUTE FR-END(FR-N) = IV-POS + IV-LEN - 2
    ELSE
        COMPUTE FR-POS(FR-N) = IV-POS + 1
        COMPUTE FR-END(FR-N) = IV-POS + IV-LEN - 1
    END-IF.

PUSH-FRAME.
    IF FR-N >= 64
        MOVE "global initializer nested more than 64 deep" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO FR-N
    MOVE IV-TY TO FR-TY(FR-N)
    MOVE IV-ADDR TO FR-ADDR(FR-N)
    MOVE 0 TO FR-IDX(FR-N).

*> the next "T value" of the top frame, or close the frame. The parent's
*> position moves past the element *before* the element is handled, since
*> handling it may open a frame on top.
INIT-NEXT-ELEMENT.
    MOVE FR-POS(FR-N) TO IE-P
    PERFORM UNTIL IE-P >= FR-END(FR-N) OR G-INIT(IE-P:1) NOT = SPACE
        ADD 1 TO IE-P
    END-PERFORM
    IF IE-P >= FR-END(FR-N)
        IF FR-KIND(FR-N) = "S" AND FR-IDX(FR-N) NOT = ST-NF(FR-SIDX(FR-N))
            MOVE FR-IDX(FR-N) TO SI-ED1
            MOVE ST-NF(FR-SIDX(FR-N)) TO SI-ED2
            MOVE SPACES TO FATAL-MSG
            STRING "struct initializer has" DELIMITED BY SIZE SI-ED1 DELIMITED BY SIZE
                   " values but its type has" DELIMITED BY SIZE SI-ED2 DELIMITED BY SIZE
                   " fields: " DELIMITED BY SIZE FR-TY(FR-N) DELIMITED BY "  "
                   INTO FATAL-MSG
            PERFORM FATAL
        END-IF
        SUBTRACT 1 FROM FR-N
        EXIT PARAGRAPH
    END-IF
    *> the element runs to the next top-level comma (strings are opaque)
    MOVE IE-P TO IE-START
    MOVE 0 TO IE-DEPTH
    MOVE "N" TO IE-Q
    MOVE 0 TO IE-SP
    PERFORM UNTIL IE-P >= FR-END(FR-N)
        EVALUATE TRUE
            WHEN IE-Q = "Y"
                IF G-INIT(IE-P:1) = '"'
                    MOVE "N" TO IE-Q
                END-IF
            WHEN G-INIT(IE-P:1) = '"'
                MOVE "Y" TO IE-Q
            WHEN G-INIT(IE-P:1) = "(" OR G-INIT(IE-P:1) = "["
              OR G-INIT(IE-P:1) = "{" OR G-INIT(IE-P:1) = "<"
                ADD 1 TO IE-DEPTH
            WHEN G-INIT(IE-P:1) = ")" OR G-INIT(IE-P:1) = "]"
              OR G-INIT(IE-P:1) = "}" OR G-INIT(IE-P:1) = ">"
                SUBTRACT 1 FROM IE-DEPTH
            WHEN G-INIT(IE-P:1) = "," AND IE-DEPTH = 0
                EXIT PERFORM
            WHEN G-INIT(IE-P:1) = SPACE AND IE-DEPTH = 0 AND IE-SP = 0
                *> the first top-level space ends the element's type
                MOVE IE-P TO IE-SP
        END-EVALUATE
        ADD 1 TO IE-P
    END-PERFORM
    COMPUTE FR-POS(FR-N) = IE-P + 1
    IF IE-SP = 0
        MOVE "global initializer element without a type" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO FR-IDX(FR-N)
    IF FR-KIND(FR-N) = "A"
        MOVE FR-ETY(FR-N) TO IV-TY
        COMPUTE IV-ADDR = FR-ADDR(FR-N) + (FR-IDX(FR-N) - 1) * FR-ESIZE(FR-N)
    ELSE
        IF FR-IDX(FR-N) > ST-NF(FR-SIDX(FR-N))
            MOVE "struct initializer has more values than its type has fields"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE ST-FTY(FR-SIDX(FR-N), FR-IDX(FR-N)) TO IV-TY
        COMPUTE IV-ADDR = FR-ADDR(FR-N) + ST-FOFF(FR-SIDX(FR-N), FR-IDX(FR-N))
    END-IF
    COMPUTE IV-POS = IE-SP + 1
    COMPUTE IV-LEN = IE-P - IE-SP - 1
    PERFORM INIT-VALUE.

*> WK-INIT1 "[...]" / "{...}" / "<{...}>" -> PARGS, PARGS-LEN
STRIP-AGGREGATE.
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(WK-INIT1 TRAILING))
    MOVE SPACES TO PARGS
    IF WK-INIT1(1:2) = "<{"
        COMPUTE PARGS-LEN = L - 4
        IF PARGS-LEN > 0
            MOVE WK-INIT1(3:PARGS-LEN) TO PARGS
        END-IF
    ELSE
        COMPUTE PARGS-LEN = L - 2
        IF PARGS-LEN > 0
            MOVE WK-INIT1(2:PARGS-LEN) TO PARGS
        END-IF
    END-IF.

*> SPLIT-FULL(SJ) "%struct.p { i32 1, i32 2 }" -> WK-VAL "{ i32 1, i32 2 }"
*> (drop the leading type, which may itself contain spaces: "[2 x i8]")
PIECE-REST.
    MOVE SPACES TO WK-VAL
    MOVE 0 TO PR-DEPTH
    COMPUTE PR-LEN = FUNCTION LENGTH(FUNCTION TRIM(SPLIT-FULL(SJ) TRAILING))
    PERFORM VARYING PR-CI FROM 1 BY 1 UNTIL PR-CI > PR-LEN
        EVALUATE SPLIT-FULL(SJ)(PR-CI:1)
            WHEN "(" WHEN "[" WHEN "{" WHEN "<"
                ADD 1 TO PR-DEPTH
            WHEN ")" WHEN "]" WHEN "}" WHEN ">"
                SUBTRACT 1 FROM PR-DEPTH
            WHEN " "
                IF PR-DEPTH = 0
                    MOVE SPLIT-FULL(SJ)(PR-CI + 1:PR-LEN - PR-CI) TO WK-VAL
                    MOVE FUNCTION TRIM(WK-VAL) TO WK-VAL
                    EXIT PERFORM
                END-IF
        END-EVALUATE
    END-PERFORM.

*> store OPND (a constant) at G-OFF; TS-SIZE gives the width
INIT-SCALAR.
    *> fix the width before RESOLVE-OPERAND (constant GEPs clobber TS-SIZE)
    PERFORM SET-PUN-REGS
    IF M1 = "WIDE"
        *> an fp128 or i128 constant: its 16 bytes, from HUGE-LIT
        IF (OPND(1:1) IS NUMERIC) OR (OPND(1:1) = "-" AND OPND(2:1) IS NUMERIC)
           OR OPND(1:3) = "0xL"
            MOVE OPND TO HL-SRC
            PERFORM HUGE-LIT
            COMPUTE NUM-VAL = G-OFF + 1
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING '    MOVE X"' DELIMITED BY SIZE HL-HEX(1:32) DELIMITED BY SIZE
                   '" TO CC-MEM(' DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ":16)." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            EXIT PARAGRAPH
        END-IF
        MOVE "initializer for a 128-bit scalar that is not a constant" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM RESOLVE-OPERAND
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    COMPUTE NUM-VAL = G-OFF + 1
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
           " TO CC-MEM(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ":" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> c"Hello\0A\00" -> MOVE X"48656C6C6F0A00" TO CC-MEM(addr:n), in chunks
INIT-CSTRING.
    *> caller sets G-OFF
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(CS-BUF TRAILING))
    MOVE SPACES TO HEXBUF
    MOVE 0 TO HEX-LEN HEX-BYTES
    MOVE 3 TO K
    PERFORM UNTIL K >= L
        IF CS-BUF(K:1) = "\" AND CS-BUF(K + 1:1) = "\"
            *> LLVM spells a backslash "\\", everything else as \XX
            ADD 1 TO HEX-LEN
            MOVE "5" TO HEXBUF(HEX-LEN:1)
            ADD 1 TO HEX-LEN
            MOVE "C" TO HEXBUF(HEX-LEN:1)
            ADD 2 TO K
        ELSE IF CS-BUF(K:1) = "\"
            ADD 1 TO HEX-LEN
            MOVE CS-BUF(K + 1:1) TO HEXBUF(HEX-LEN:1)
            ADD 1 TO HEX-LEN
            MOVE CS-BUF(K + 2:1) TO HEXBUF(HEX-LEN:1)
            ADD 3 TO K
        ELSE
            COMPUTE BYTE-VAL = FUNCTION ORD(CS-BUF(K:1)) - 1
            DIVIDE BYTE-VAL BY 16 GIVING HI-N REMAINDER LO-N
            ADD 1 TO HEX-LEN
            MOVE HEXDIG(HI-N + 1:1) TO HEXBUF(HEX-LEN:1)
            ADD 1 TO HEX-LEN
            MOVE HEXDIG(LO-N + 1:1) TO HEXBUF(HEX-LEN:1)
            ADD 1 TO K
        END-IF
        END-IF
        ADD 1 TO HEX-BYTES
        IF HEX-BYTES = 32
            PERFORM FLUSH-HEX
        END-IF
    END-PERFORM
    IF HEX-BYTES > 0
        PERFORM FLUSH-HEX
    END-IF.

FLUSH-HEX.
    COMPUTE NUM-VAL = G-OFF + 1
    PERFORM ED-NUM
    MOVE NUM-TXT TO AL-TXT
    MOVE HEX-BYTES TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING '    MOVE X"' DELIMITED BY SIZE
           HEXBUF(1:HEX-LEN) DELIMITED BY SIZE
           '" TO CC-MEM(' DELIMITED BY SIZE AL-TXT DELIMITED BY SPACE
           ":" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    ADD HEX-BYTES TO G-OFF
    MOVE SPACES TO HEXBUF
    MOVE 0 TO HEX-LEN HEX-BYTES.

*> =====================================================================
*> Helpers
*> =====================================================================
*> PARGS (PARGS-LEN chars) -> SPLIT-VAL/SPLIT-TY, split on top-level
*> commas. Value = last word of each piece, type = first word.
SPLIT-ARGS.
    MOVE 0 TO SPLIT-N PIECE-LEN DEPTH
    MOVE "N" TO SP-Q
    MOVE SPACES TO PIECE
    IF PARGS-LEN <= 0
        EXIT PARAGRAPH
    END-IF
    PERFORM VARYING CI FROM 1 BY 1 UNTIL CI > PARGS-LEN
        MOVE PARGS(CI:1) TO CHR
        EVALUATE TRUE
            WHEN SP-Q = "Y"
                PERFORM PIECE-APPEND
                IF CHR = '"'
                    MOVE "N" TO SP-Q
                END-IF
            WHEN CHR = '"'
                MOVE "Y" TO SP-Q
                PERFORM PIECE-APPEND
            WHEN CHR = "(" OR CHR = "[" OR CHR = "{" OR CHR = "<"
                ADD 1 TO DEPTH
                PERFORM PIECE-APPEND
            WHEN CHR = ")" OR CHR = "]" OR CHR = "}" OR CHR = ">"
                SUBTRACT 1 FROM DEPTH
                PERFORM PIECE-APPEND
            WHEN CHR = "," AND DEPTH = 0
                PERFORM PIECE-FLUSH
            WHEN OTHER
                PERFORM PIECE-APPEND
        END-EVALUATE
    END-PERFORM
    PERFORM PIECE-FLUSH.

PIECE-APPEND.
    IF PIECE-LEN >= 65536
        MOVE "one list element longer than 64 KB" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO PIECE-LEN
    MOVE CHR TO PIECE(PIECE-LEN:1).

PIECE-FLUSH.
    MOVE FUNCTION TRIM(PIECE) TO PIECE
    COMPUTE PIECE-LEN = FUNCTION LENGTH(FUNCTION TRIM(PIECE TRAILING))
    IF PIECE NOT = SPACES
        IF SPLIT-N >= 1024
            MOVE "more than 1024 comma-separated items in one list"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO SPLIT-N
        MOVE SPACES TO SPLIT-TY(SPLIT-N) SPLIT-VAL(SPLIT-N)
        MOVE PIECE TO SPLIT-FULL(SPLIT-N)
        UNSTRING PIECE DELIMITED BY SPACE INTO SPLIT-TY(SPLIT-N)
        IF PIECE(1:1) = "[" OR PIECE(1:1) = "{" OR PIECE(1:1) = "<"
            *> an array or literal struct type is one bracketed token
            MOVE 0 TO PF-DEPTH
            PERFORM VARYING PF-K FROM 1 BY 1 UNTIL PF-K > PIECE-LEN
                EVALUATE PIECE(PF-K:1)
                    WHEN "(" WHEN "[" WHEN "{" WHEN "<"
                        ADD 1 TO PF-DEPTH
                    WHEN ")" WHEN "]" WHEN "}" WHEN ">"
                        SUBTRACT 1 FROM PF-DEPTH
                        IF PF-DEPTH = 0
                            EXIT PERFORM
                        END-IF
                END-EVALUATE
            END-PERFORM
            MOVE SPACES TO SPLIT-TY(SPLIT-N)
            MOVE PIECE(1:PF-K) TO SPLIT-TY(SPLIT-N)
        END-IF
        *> last word, but "getelementptr(i8, ptr @x, i32 4)" is one word
        MOVE 0 TO PF-DEPTH
        PERFORM VARYING PF-K FROM PIECE-LEN BY -1 UNTIL PF-K < 1
            EVALUATE PIECE(PF-K:1)
                WHEN ")" WHEN "]" WHEN "}" WHEN ">"
                    ADD 1 TO PF-DEPTH
                WHEN "(" WHEN "[" WHEN "{" WHEN "<"
                    SUBTRACT 1 FROM PF-DEPTH
                WHEN " "
                    IF PF-DEPTH = 0
                        EXIT PERFORM
                    END-IF
            END-EVALUATE
        END-PERFORM
        MOVE PIECE(PF-K + 1:PIECE-LEN - PF-K) TO SPLIT-VAL(SPLIT-N)
    END-IF
    MOVE SPACES TO PIECE
    MOVE 0 TO PIECE-LEN.

*> OPND -> OPX (usable in MOVE) and OPE (usable inside an expression)
RESOLVE-OPERAND.
    MOVE SPACES TO OPX
    MOVE 0 TO FC-I
    IF OPND(1:1) NOT = "%" AND OPND(1:1) NOT = "@"
        INSPECT OPND TALLYING FC-I FOR ALL "e+" ALL "e-"
    END-IF
    EVALUATE TRUE
        WHEN OPND(1:1) = "%"
            IF OPND(122:1) = SPACE
                MOVE OPND TO LK-NAME
            ELSE
                MOVE OPND TO SN-BUF
                PERFORM SHORTEN-SN
            END-IF
            PERFORM FIND-LOCAL
            MOVE LK-VAL TO NUM-VAL
            PERFORM ED-NUM
            STRING "V(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ")" DELIMITED BY SIZE INTO OPX
        WHEN OPND(1:1) = "@"
            MOVE OPND TO LK-NAME
            PERFORM FIND-GLOBAL
            IF LK-FOUND NOT = "Y"
                *> not data: maybe a function, used as a value
                PERFORM FIND-FUNC
                IF FN-T-IDX = 0
                    MOVE SPACES TO FATAL-MSG
                    STRING "address of " DELIMITED BY SIZE
                           OPND DELIMITED BY SPACE
                           " before it is defined (forward global ref:"
                           DELIMITED BY SIZE
                           " see ROADMAP paper cuts)" DELIMITED BY SIZE
                           INTO FATAL-MSG
                    PERFORM FATAL
                END-IF
                MOVE "Y" TO FN-T-TAKEN(FN-T-IDX)
                COMPUTE LK-VAL = FN-ID-BASE + FN-T-IDX
            END-IF
            MOVE LK-VAL TO NUM-VAL
            PERFORM ED-NUM
            MOVE NUM-TXT TO OPX
        WHEN OPND(1:14) = "getelementptr("
            PERFORM CONST-GEP
            PERFORM ED-NUM
            MOVE NUM-TXT TO OPX
        WHEN OPND = "true"
            MOVE "1" TO OPX
        WHEN OPND = "false" OR OPND = "null" OR OPND = "undef"
          OR OPND = "poison" OR OPND = "zeroinitializer"
            MOVE "0" TO OPX
        WHEN OPND(1:2) = "0x"
            PERFORM FLOAT-HEX
            PERFORM ED-NUM
            MOVE NUM-TXT TO OPX
        WHEN FC-I > 0
            PERFORM FLOAT-DEC
            PERFORM ED-NUM
            MOVE NUM-TXT TO OPX
        WHEN FUNCTION TEST-NUMVAL(OPND) = 0
            MOVE FUNCTION TRIM(OPND) TO OPX
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported operand: " DELIMITED BY SIZE
                   OPND DELIMITED BY "  " INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    IF OPX(1:1) = "-"
        MOVE SPACES TO OPE
        STRING "(" DELIMITED BY SIZE OPX DELIMITED BY SPACE
               ")" DELIMITED BY SIZE INTO OPE
    ELSE
        MOVE OPX TO OPE
    END-IF.

*> "0x400921FB54442D18" -> NUM-VAL = the IEEE bits, as FCTX ("float"
*> constants are printed as the DOUBLE with the same value).
FLOAT-HEX.
    IF OPND(3:1) = "K" OR OPND(3:1) = "L" OR OPND(3:1) = "M"
       OR OPND(3:1) = "H" OR OPND(3:1) = "R"
        MOVE "half / bfloat / x86_fp80 / fp128 constants are not supported"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE 0 TO FC-U
    MOVE FUNCTION UPPER-CASE(OPND) TO FC-STR
    PERFORM VARYING FC-I FROM 3 BY 1 UNTIL FC-I > 64
                                        OR FC-STR(FC-I:1) = SPACE
        MOVE 0 TO FC-DIG
        INSPECT HEXDIG TALLYING FC-DIG
            FOR CHARACTERS BEFORE INITIAL FC-STR(FC-I:1)
        COMPUTE FC-U = FC-U * 16 + FC-DIG
    END-PERFORM
    PERFORM DOUBLE-BITS-OUT.

*> "9.995000e+01" -> NUM-VAL: the correctly rounded double (then as FCTX).
*> value = D * 10^k with D the digits. k >= 0: D * 5^k exactly, times 2^k.
*> k < 0: D * 2^100 / 5^-k with the remainder as a sticky bit, times
*> 2^(-100+k). Then round to nearest even, exactly as softfloat does.
FLOAT-DEC.
    MOVE FUNCTION UPPER-CASE(OPND) TO FC-STR
    MOVE 0 TO DC-S DC-D DC-FD DC-EPOS
    MOVE "N" TO DC-SEEN-DOT
    IF FC-STR(1:1) = "-"
        MOVE 1 TO DC-S
    END-IF
    PERFORM VARYING DC-I FROM 1 BY 1 UNTIL DC-I > 64 OR DC-EPOS > 0
        EVALUATE TRUE
            WHEN FC-STR(DC-I:1) = "E"
                MOVE DC-I TO DC-EPOS
            WHEN FC-STR(DC-I:1) = "."
                MOVE "Y" TO DC-SEEN-DOT
            WHEN FC-STR(DC-I:1) >= "0" AND FC-STR(DC-I:1) <= "9"
                COMPUTE DC-D = DC-D * 10
                    + FUNCTION ORD(FC-STR(DC-I:1)) - FUNCTION ORD("0")
                IF DC-SEEN-DOT = "Y"
                    ADD 1 TO DC-FD
                END-IF
        END-EVALUATE
    END-PERFORM
    COMPUTE DC-K = FUNCTION NUMVAL(FC-STR(DC-EPOS + 1:)) - DC-FD
    IF DC-D NOT = 0
        PERFORM UNTIL FUNCTION MOD(DC-D, 10) NOT = 0
            DIVIDE DC-D BY 10 GIVING DC-D
            ADD 1 TO DC-K
        END-PERFORM
    END-IF
    IF DC-D NOT = 0 AND (DC-K > 44 OR DC-K < -27)
        PERFORM DC-BIG-SEARCH
        PERFORM DOUBLE-BITS-OUT
        EXIT PARAGRAPH
    END-IF
    MOVE "N" TO DC-STICKY
    EVALUATE TRUE
        WHEN DC-D = 0
            MOVE 0 TO DC-M
        WHEN DC-K >= 0
            MOVE DC-D TO DC-M
            PERFORM DC-K TIMES
                MULTIPLY 5 BY DC-M
            END-PERFORM
            MOVE DC-K TO DC-E
        WHEN OTHER
            MOVE 1 TO DC-P5
            COMPUTE DC-I = 0 - DC-K
            PERFORM DC-I TIMES
                MULTIPLY 5 BY DC-P5
            END-PERFORM
            COMPUTE DC-N = DC-D * TP2(101)
            DIVIDE DC-N BY DC-P5 GIVING DC-M REMAINDER DC-R
            IF DC-R NOT = 0
                MOVE "Y" TO DC-STICKY
            END-IF
            COMPUTE DC-E = DC-K - 100
    END-EVALUATE
    PERFORM DC-PACK
    PERFORM DOUBLE-BITS-OUT.

*> Out-of-range exponents (1e-300, 3.3e-27, 4.4e44...): binary-search the
*> bit pattern for the largest double <= D * 10^k, then compare with the
*> midpoint to the next one. Comparisons are exact, in a small bignum.
DC-BIG-SEARCH.
    MOVE 0 TO BS-LO
    COMPUTE BS-HI = 9218868437227405312
    PERFORM UNTIL BS-LO >= BS-HI
        COMPUTE BS-MID = (BS-LO + BS-HI + 1) / 2
        MOVE BS-MID TO BS-B
        PERFORM BITS-TO-ME
        PERFORM BIG-COMPARE
        IF CM-RES >= 0
            MOVE BS-MID TO BS-LO
        ELSE
            COMPUTE BS-HI = BS-MID - 1
        END-IF
    END-PERFORM
    *> BS-LO = largest double <= value. Round to nearest, ties to even.
    MOVE BS-LO TO BS-B
    PERFORM BITS-TO-ME
    COMPUTE CM-M = CM-M * 2 + 1
    SUBTRACT 1 FROM CM-E
    PERFORM BIG-COMPARE
    IF CM-RES > 0 OR (CM-RES = 0 AND FUNCTION MOD(BS-LO, 2) = 1)
        ADD 1 TO BS-LO
    END-IF
    COMPUTE FC-U = BS-LO + DC-S * 9223372036854775808.

*> BS-B (positive double bits) -> CM-M, CM-E: value = CM-M * 2^CM-E
BITS-TO-ME.
    DIVIDE BS-B BY TP2(53) GIVING DC-EF REMAINDER DC-FR
    IF DC-EF = 0
        MOVE DC-FR TO CM-M
        MOVE -1074 TO CM-E
    ELSE
        COMPUTE CM-M = DC-FR + TP2(53)
        COMPUTE CM-E = DC-EF - 1075
    END-IF.

*> sign of (DC-D * 10^DC-K) - (CM-M * 2^CM-E) -> CM-RES (-1/0/1).
*> Both sides scaled to integers: D*10^max(k,0)*2^max(-e,0) against
*> M*2^max(e,0)*10^max(-k,0).
BIG-COMPARE.
    MOVE 1 TO BN-W
    MOVE DC-D TO BN-X
    PERFORM BN-SET
    IF DC-K > 0
        MOVE DC-K TO BN-N
        PERFORM BN-MUL-P10
    END-IF
    IF CM-E < 0
        COMPUTE BN-N = 0 - CM-E
        PERFORM BN-MUL-P2
    END-IF
    MOVE 2 TO BN-W
    MOVE CM-M TO BN-X
    PERFORM BN-SET
    IF CM-E > 0
        MOVE CM-E TO BN-N
        PERFORM BN-MUL-P2
    END-IF
    IF DC-K < 0
        COMPUTE BN-N = 0 - DC-K
        PERFORM BN-MUL-P10
    END-IF
    PERFORM BN-CMP
    MOVE BN-C TO CM-RES.

BN-SET.
    MOVE 0 TO BN-LEN(BN-W)
    PERFORM UNTIL BN-X = 0
        ADD 1 TO BN-LEN(BN-W)
        COMPUTE BN-LIMB(BN-W, BN-LEN(BN-W)) = FUNCTION MOD(BN-X, 1000000000)
        DIVIDE BN-X BY 1000000000 GIVING BN-X
    END-PERFORM.

*> number BN-W *= BN-K (BN-K < 2^31)
BN-MUL-K.
    MOVE 0 TO BN-CARRY
    PERFORM VARYING BN-I FROM 1 BY 1 UNTIL BN-I > BN-LEN(BN-W)
        COMPUTE BN-T = BN-LIMB(BN-W, BN-I) * BN-K + BN-CARRY
        DIVIDE BN-T BY 1000000000 GIVING BN-CARRY
            REMAINDER BN-LIMB(BN-W, BN-I)
    END-PERFORM
    PERFORM UNTIL BN-CARRY = 0
        IF BN-LEN(BN-W) >= 64
            MOVE "bignum overflow converting a float constant" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO BN-LEN(BN-W)
        COMPUTE BN-LIMB(BN-W, BN-LEN(BN-W)) = FUNCTION MOD(BN-CARRY, 1000000000)
        DIVIDE BN-CARRY BY 1000000000 GIVING BN-CARRY
    END-PERFORM.

BN-MUL-P2.
    PERFORM UNTIL BN-N < 29
        MOVE 536870912 TO BN-K
        PERFORM BN-MUL-K
        SUBTRACT 29 FROM BN-N
    END-PERFORM
    IF BN-N > 0
        MOVE TP2(BN-N + 1) TO BN-K
        PERFORM BN-MUL-K
    END-IF.

BN-MUL-P10.
    PERFORM UNTIL BN-N < 9
        MOVE 1000000000 TO BN-K
        PERFORM BN-MUL-K
        SUBTRACT 9 FROM BN-N
    END-PERFORM
    IF BN-N > 0
        MOVE 1 TO BN-K
        PERFORM BN-N TIMES
            MULTIPLY 10 BY BN-K
        END-PERFORM
        PERFORM BN-MUL-K
    END-IF.

BN-CMP.
    MOVE 0 TO BN-C
    EVALUATE TRUE
        WHEN BN-LEN(1) > BN-LEN(2)
            MOVE 1 TO BN-C
        WHEN BN-LEN(1) < BN-LEN(2)
            MOVE -1 TO BN-C
        WHEN OTHER
            PERFORM VARYING BN-I FROM BN-LEN(1) BY -1 UNTIL BN-I < 1
                IF BN-LIMB(1, BN-I) > BN-LIMB(2, BN-I)
                    MOVE 1 TO BN-C
                    EXIT PERFORM
                END-IF
                IF BN-LIMB(1, BN-I) < BN-LIMB(2, BN-I)
                    MOVE -1 TO BN-C
                    EXIT PERFORM
                END-IF
            END-PERFORM
    END-EVALUATE.

*> DC-S, DC-M (+sticky), DC-E -> FC-U, unsigned IEEE double bits (RNE)
DC-PACK.
    IF DC-M = 0
        COMPUTE FC-U = DC-S * 9223372036854775808
        EXIT PARAGRAPH
    END-IF
    *> bit length of DC-M by binary search over TP2
    MOVE 0 TO DC-LO
    MOVE 126 TO DC-HI
    PERFORM UNTIL DC-LO >= DC-HI
        COMPUTE DC-MID = (DC-LO + DC-HI + 1) / 2
        IF TP2(DC-MID + 1) <= DC-M
            MOVE DC-MID TO DC-LO
        ELSE
            COMPUTE DC-HI = DC-MID - 1
        END-IF
    END-PERFORM
    COMPUTE DC-BL = DC-LO + 1
    IF DC-STICKY = "Y" AND DC-BL < 56
        COMPUTE DC-SH = 56 - DC-BL
        COMPUTE DC-M = DC-M * TP2(DC-SH + 1)
        SUBTRACT DC-SH FROM DC-E
        ADD DC-SH TO DC-BL
    END-IF
    COMPUTE DC-TOP = DC-E + DC-BL - 1
    COMPUTE DC-QE = DC-TOP - 52
    IF DC-QE < -1074
        MOVE -1074 TO DC-QE
    END-IF
    COMPUTE DC-SH = DC-QE - DC-E
    IF DC-SH > 0
        IF DC-SH > DC-BL
            MOVE 0 TO DC-Q
        ELSE
            DIVIDE DC-M BY TP2(DC-SH + 1) GIVING DC-Q REMAINDER DC-X
            MOVE TP2(DC-SH) TO DC-HALF
            IF DC-X > DC-HALF
               OR (DC-X = DC-HALF AND (DC-STICKY = "Y"
                                       OR FUNCTION MOD(DC-Q, 2) = 1))
                ADD 1 TO DC-Q
            END-IF
        END-IF
    ELSE
        COMPUTE DC-Q = DC-M * TP2(1 - DC-SH)
    END-IF
    IF DC-Q = TP2(54)
        MOVE TP2(53) TO DC-Q
        ADD 1 TO DC-QE
    END-IF
    IF DC-Q >= TP2(53)
        COMPUTE DC-EF = DC-QE + 52 + 1023
        COMPUTE DC-FR = DC-Q - TP2(53)
        IF DC-EF >= 2047
            MOVE 2047 TO DC-EF
            MOVE 0 TO DC-FR
        END-IF
    ELSE
        MOVE 0 TO DC-EF
        MOVE DC-Q TO DC-FR
    END-IF
    COMPUTE FC-U = DC-EF * TP2(53) + DC-FR + DC-S * 9223372036854775808.

*> FC-U = unsigned double bits -> NUM-VAL, as a double or (exactly) as a
*> float, in canonical signed form.
DOUBLE-BITS-OUT.
    IF FCTX NOT = "float"
        IF FC-U >= 9223372036854775808
            COMPUTE NUM-VAL = FC-U - 18446744073709551616
        ELSE
            MOVE FC-U TO NUM-VAL
        END-IF
        EXIT PARAGRAPH
    END-IF
    IF FC-U >= 9223372036854775808
        MOVE 1 TO FC-S
        COMPUTE FC-MAG = FC-U - 9223372036854775808
    ELSE
        MOVE 0 TO FC-S
        MOVE FC-U TO FC-MAG
    END-IF
    DIVIDE FC-MAG BY 4503599627370496 GIVING FC-EF REMAINDER FC-FR
    EVALUATE TRUE
        WHEN FC-EF = 2047
            DIVIDE FC-FR BY 536870912 GIVING FC-F32
            IF FC-FR NOT = 0 AND FC-F32 = 0
                MOVE 4194304 TO FC-F32
            END-IF
            COMPUTE FC-M32 = 2139095040 + FC-F32
        WHEN FC-EF = 0
            MOVE 0 TO FC-M32
        WHEN OTHER
            COMPUTE FC-FE = FC-EF - 1023 + 127
            IF FC-FE >= 1
                DIVIDE FC-FR BY 536870912 GIVING FC-F32
                COMPUTE FC-M32 = FC-FE * 8388608 + FC-F32
            ELSE
                *> a float subnormal: shift the full significand down
                COMPUTE FC-M32 = (FC-FR + 4503599627370496)
                               / (2 ** (30 - FC-FE))
            END-IF
    END-EVALUATE
    COMPUTE NUM-VAL = FC-M32 - FC-S * 2147483648.

*> MG-IN (a C/IR function name) -> MG-OUT, the program's external name:
*> "c_" + the C name ('.' -> '_', C symbols can't have dots). The prefix
*> keeps COBOL's c_printf from colliding with the host glibc's printf when
*> cobc links. GnuCOBOL allows 63 characters only for code compiled with
*> -c -frelax-syntax-checks (-x forces 31), which is why bin/c2cob links
*> the generated object through a tiny separate main.
MANGLE.
    MOVE MG-IN TO MG-T
    INSPECT MG-T REPLACING ALL "." BY "_"
    COMPUTE MG-L = FUNCTION LENGTH(FUNCTION TRIM(MG-T TRAILING))
    IF MG-L > 61
        MOVE SPACES TO FATAL-MSG
        STRING "function name over 61 characters (GnuCOBOL stops at 63): "
               DELIMITED BY SIZE MG-T DELIMITED BY SPACE INTO FATAL-MSG
        PERFORM FATAL
    END-IF
    *> cobc names the internals of a program X "X_" and "X_module_init".
    *> A C function named like that (the C that cobc itself generated,
    *> compiled back through cobolc: ROADMAP 23) would collide with the
    *> internals of another program, so it gets a suffix. Nothing else
    *> ends that way in practice; everything else keeps its name.
    IF MG-T(MG-L:1) = "_"
       OR (MG-L >= 12 AND MG-T(MG-L - 11:12) = "_module_init")
        IF MG-L > 59
            MOVE "function name over 59 characters ending in _ (GnuCOBOL stops at 63)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE "_x" TO MG-T(MG-L + 1:2)
    END-IF
    MOVE SPACES TO MG-OUT
    STRING "c_" DELIMITED BY SIZE MG-T DELIMITED BY SPACE INTO MG-OUT.

FIND-LOCAL.
    MOVE "N" TO LK-FOUND
    *> (built names, such as DST "#1" for a long DST)
    IF LK-NAME(122:1) NOT = SPACE
        MOVE LK-NAME TO SN-BUF
        PERFORM SHORTEN-SN
    END-IF
    PERFORM HASH-NAME
    IF LH-GEN(HN-H) = FN-COUNT
        MOVE LH-HEAD(HN-H) TO K2
        PERFORM UNTIL K2 = 0
            IF SYM-NAME(K2) = LK-NAME
                MOVE "Y" TO LK-FOUND
                MOVE SYM-VAL(K2) TO LK-VAL
                EXIT PERFORM
            END-IF
            MOVE SYM-NEXT(K2) TO K2
        END-PERFORM
    ELSE
        MOVE FN-COUNT TO LH-GEN(HN-H)
        MOVE 0 TO LH-HEAD(HN-H)
    END-IF
    IF LK-FOUND = "N"
        IF SYM-N >= 131072
            MOVE "too many SSA values in one function" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO SYM-N V-COUNT
        MOVE LK-NAME TO SYM-NAME(SYM-N)
        MOVE "V" TO SYM-KIND(SYM-N)
        MOVE V-COUNT TO SYM-VAL(SYM-N)
        MOVE LH-HEAD(HN-H) TO SYM-NEXT(SYM-N)
        MOVE SYM-N TO LH-HEAD(HN-H)
        MOVE V-COUNT TO LK-VAL
    END-IF.

*> SYM-NAME holds 128 characters, and clang's phi splitting makes local
*> names like %.ph.ph.ph.ph... (900 deep: 2,700 characters). Cut at 128,
*> they all became one SSA value, silently. Names longer than 121 are kept
*> as their first 100 characters, "~" (which no LLVM name contains) and two
*> hashes of the whole name. SN-BUF (up to 8 KB, a whole token) -> LK-NAME.
SHORTEN-SN.
    MOVE 0 TO MP-L
    INSPECT SN-BUF TALLYING MP-L FOR CHARACTERS BEFORE INITIAL SPACE
    IF MP-L <= 121
        MOVE SN-BUF TO LK-NAME
        EXIT PARAGRAPH
    END-IF
    IF MP-L >= 8192
        MOVE "SSA value name of 8 KB or more" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE 7 TO MP-H1
    MOVE 11 TO MP-H2
    PERFORM VARYING MP-I FROM 1 BY 1 UNTIL MP-I > MP-L
        COMPUTE MP-H1 = FUNCTION MOD(MP-H1 * 257
            + FUNCTION ORD(SN-BUF(MP-I:1)), 1000000007)
        COMPUTE MP-H2 = FUNCTION MOD(MP-H2 * 131
            + FUNCTION ORD(SN-BUF(MP-I:1)), 998244353)
    END-PERFORM
    MOVE SPACES TO LK-NAME
    MOVE SN-BUF(1:100) TO LK-NAME(1:100)
    MOVE "~" TO LK-NAME(101:1)
    MOVE MP-H1 TO LK-NAME(102:10)
    MOVE MP-H2 TO LK-NAME(112:10).

FIND-GLOBAL.
    *> index any globals added since last time (they are only appended)
    PERFORM UNTIL GH-BUILT-N >= SYM-GN
        ADD 1 TO GH-BUILT-N
        MOVE LK-NAME TO HN-SAVE
        MOVE SYM-NAME(GH-BUILT-N) TO LK-NAME
        PERFORM HASH-NAME
        MOVE GH-HEAD(HN-H) TO SYM-NEXT(GH-BUILT-N)
        MOVE GH-BUILT-N TO GH-HEAD(HN-H)
        MOVE HN-SAVE TO LK-NAME
    END-PERFORM
    MOVE "N" TO LK-FOUND
    PERFORM HASH-NAME
    MOVE GH-HEAD(HN-H) TO K2
    PERFORM UNTIL K2 = 0
        IF SYM-NAME(K2) = LK-NAME
            MOVE "Y" TO LK-FOUND
            MOVE SYM-VAL(K2) TO LK-VAL
            EXIT PERFORM
        END-IF
        MOVE SYM-NEXT(K2) TO K2
    END-PERFORM.

*> LK-NAME -> HN-H in 1..65536
HASH-NAME.
    COMPUTE HN-L = FUNCTION LENGTH(FUNCTION TRIM(LK-NAME TRAILING))
    MOVE 0 TO HN-ACC
    PERFORM VARYING HN-I FROM 1 BY 1 UNTIL HN-I > HN-L
        COMPUTE HN-ACC = FUNCTION MOD(HN-ACC * 31 + FUNCTION ORD(LK-NAME(HN-I:1)),
                                      1000003)
    END-PERFORM
    COMPUTE HN-H = FUNCTION MOD(HN-ACC, 65536) + 1.

*> TY -> TW, HALF-TXT, FULL-TXT
TYPE-WIDTH.
    EVALUATE TY
        WHEN "i1"
            MOVE 1 TO TW
            MOVE "1" TO HALF-TXT
            MOVE "2" TO FULL-TXT
        WHEN "i8"
            MOVE 8 TO TW
            MOVE "128" TO HALF-TXT
            MOVE "256" TO FULL-TXT
        WHEN "i16"
            MOVE 16 TO TW
            MOVE "32768" TO HALF-TXT
            MOVE "65536" TO FULL-TXT
        WHEN "i32" WHEN "ptr"
            MOVE 32 TO TW
            MOVE "2147483648" TO HALF-TXT
            MOVE "4294967296" TO FULL-TXT
        WHEN "i64"
            MOVE 64 TO TW
            MOVE "9223372036854775808" TO HALF-TXT
            MOVE "18446744073709551616" TO FULL-TXT
        WHEN OTHER
            *> any iN up to i120 (38 decimal digits must hold 2^N): clang
            *> makes i65 for 64-bit overflow checks. Powers by doubling,
            *> because GnuCOBOL's ** is wrong past about 2^70.
            IF TY(1:1) NOT = "i" OR FUNCTION TEST-NUMVAL(TY(2:)) NOT = 0
                MOVE SPACES TO FATAL-MSG
                STRING "unsupported integer type: " DELIMITED BY SIZE
                       TY DELIMITED BY SPACE INTO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE FUNCTION NUMVAL(TY(2:)) TO TW
            IF TW > 64 AND TW <= 120 AND IN-FUNC = "Y"
                MOVE "Y" TO FN-WIDE
            END-IF
            IF TW < 1 OR TW > 120
                *> past 38 decimal digits: only the HUGE-* handlers (loads,
                *> stores, shifts by constants, and/or/xor, casts, eq/ne)
                MOVE SPACES TO FATAL-MSG
                STRING "this use of a " DELIMITED BY SIZE TY DELIMITED BY SPACE
                       " (wider than COMP-3's 38 digits) is not supported (ROADMAP 19b)"
                       DELIMITED BY SIZE INTO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE 1 TO TW-BIG
            PERFORM VARYING TW-I FROM 2 BY 1 UNTIL TW-I > TW
                ADD TW-BIG TO TW-BIG
            END-PERFORM
            MOVE TW-BIG TO TW-ED
            MOVE FUNCTION TRIM(TW-ED) TO HALF-TXT
            ADD TW-BIG TO TW-BIG
            MOVE TW-BIG TO TW-ED
            MOVE FUNCTION TRIM(TW-ED) TO FULL-TXT
    END-EVALUATE.

*> TS-TY -> TS-SIZE (and SA-ALIGN). Forces struct layout if needed.
TYPE-SIZE.
    MOVE TS-TY TO SA-TY
    PERFORM SIZE-ALIGN
    IF SA-OK = "N"
        PERFORM RESOLVE-STRUCTS
        MOVE TS-TY TO SA-TY
        PERFORM SIZE-ALIGN
        IF SA-OK = "N"
            MOVE SPACES TO FATAL-MSG
            STRING "cannot lay out " DELIMITED BY SIZE
                   TS-TY DELIMITED BY "  "
                   " (contains itself by value?)" DELIMITED BY SIZE
                   INTO FATAL-MSG
            PERFORM FATAL
        END-IF
    END-IF
    MOVE SA-SIZE TO TS-SIZE.

*> SA-TY -> SA-SIZE, SA-ALIGN (wasm32 natural alignment). Never recurses:
*> if a struct's layout isn't known yet, says so with SA-OK = "N".
SIZE-ALIGN.
    MOVE "Y" TO SA-OK
    MOVE 1 TO SA-MULT
    PERFORM UNTIL SA-TY(1:1) NOT = "["
        MOVE SA-TY TO AE-IN
        PERFORM ARRAY-SPLIT
        MULTIPLY AE-N BY SA-MULT
        MOVE AE-ELEM TO SA-TY
    END-PERFORM
    EVALUATE TRUE
        WHEN SA-TY = "i1" OR SA-TY = "i8"
            MOVE 1 TO SA-SIZE SA-ALIGN
        WHEN SA-TY = "i16"
            MOVE 2 TO SA-SIZE SA-ALIGN
        WHEN SA-TY = "i32" OR SA-TY = "ptr" OR SA-TY = "float"
            MOVE 4 TO SA-SIZE SA-ALIGN
        WHEN SA-TY = "i64" OR SA-TY = "double"
            MOVE 8 TO SA-SIZE SA-ALIGN
        WHEN SA-TY = "fp128"
            MOVE 16 TO SA-SIZE SA-ALIGN
        WHEN SA-TY(1:1) = "i" AND FUNCTION TEST-NUMVAL(SA-TY(2:)) = 0
            *> odd widths: round the byte count up to 1/2/4/8/16
            COMPUTE TW-N = (FUNCTION NUMVAL(SA-TY(2:)) + 7) / 8
            EVALUATE TRUE
                WHEN TW-N <= 1  MOVE 1  TO SA-SIZE
                WHEN TW-N <= 2  MOVE 2  TO SA-SIZE
                WHEN TW-N <= 4  MOVE 4  TO SA-SIZE
                WHEN TW-N <= 8  MOVE 8  TO SA-SIZE
                WHEN TW-N <= 16 MOVE 16 TO SA-SIZE
                WHEN TW-N <= 32
                    *> huge (HUGE-*): wasm32's data layout aligns anything
                    *> past i64 to 8. (Not "(n + 7) / 8 * 8": COBOL keeps the
                    *> quotient's fraction, so that was n + 7, and i192 was 31
                    *> bytes, rounded to 32. Csmith seed 4100.)
                    COMPUTE SA-SIZE = TW-N + 7
                    COMPUTE SA-SIZE = SA-SIZE - FUNCTION MOD(SA-SIZE, 8)
                WHEN OTHER
                    MOVE "integer type wider than 256 bits (ROADMAP 19b)" TO FATAL-MSG
                    PERFORM FATAL
            END-EVALUATE
            IF SA-SIZE > 16
                MOVE 8 TO SA-ALIGN
            ELSE IF SA-SIZE > 8
                IF IN-FUNC = "Y"
                    MOVE "Y" TO FN-WIDE
                END-IF
                MOVE 8 TO SA-ALIGN
            ELSE
                MOVE SA-SIZE TO SA-ALIGN
            END-IF END-IF
        WHEN SA-TY(1:1) = "<" AND SA-TY(2:1) IS NUMERIC
            *> <N x T>: N elements packed, aligned to the whole vector's
            *> size rounded up to a power of two (LLVM's default, and
            *> wasm32's layout names no vector alignments): <3 x i32> is
            *> 12 bytes of data in 16.
            MOVE SA-TY TO AE-IN
            PERFORM ARRAY-SPLIT
            EVALUATE AE-ELEM
                WHEN "i8"     MOVE 1 TO SA-SIZE
                WHEN "i16"    MOVE 2 TO SA-SIZE
                WHEN "i32" WHEN "float" WHEN "ptr"
                              MOVE 4 TO SA-SIZE
                WHEN "i64" WHEN "double"
                              MOVE 8 TO SA-SIZE
                WHEN OTHER
                    MOVE SPACES TO FATAL-MSG
                    STRING "a vector of " DELIMITED BY SIZE AE-ELEM DELIMITED BY SPACE
                           " in memory (ROADMAP 27)" DELIMITED BY SIZE INTO FATAL-MSG
                    PERFORM FATAL
            END-EVALUATE
            MULTIPLY AE-N BY SA-SIZE
            MOVE 1 TO SA-ALIGN
            PERFORM UNTIL SA-ALIGN >= SA-SIZE
                MULTIPLY 2 BY SA-ALIGN
            END-PERFORM
            MOVE SA-ALIGN TO SA-SIZE
        WHEN SA-TY(1:1) = "%" OR SA-TY(1:1) = "{" OR SA-TY(1:2) = "<{"
            MOVE SA-TY TO FS-NAME
            PERFORM FIND-STRUCT
            IF FS-IDX = 0
                IF SA-TY(1:1) = "%"
                    MOVE SPACES TO FATAL-MSG
                    STRING "unknown type " DELIMITED BY SIZE
                           SA-TY DELIMITED BY SPACE INTO FATAL-MSG
                    PERFORM FATAL
                END-IF
                *> anonymous literal struct: its text is its name
                MOVE SA-TY TO RS-BODY
                PERFORM REGISTER-STRUCT
            END-IF
            IF ST-DONE(FS-IDX) = "Y"
                MOVE ST-SIZE(FS-IDX) TO SA-SIZE
                MOVE ST-ALIGN(FS-IDX) TO SA-ALIGN
            ELSE
                MOVE "N" TO SA-OK
                MOVE 0 TO SA-SIZE
                MOVE 1 TO SA-ALIGN
            END-IF
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported type: " DELIMITED BY SIZE
                   SA-TY DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    MULTIPLY SA-MULT BY SA-SIZE.

*> FS-NAME + RS-BODY ("{ i32, ptr }", "<{ i8, i32 }>", "opaque") -> new
*> struct entry FS-IDX, fields recorded, layout not yet computed.
REGISTER-STRUCT.
    *> a literal struct type is named by its own text; if that text was
    *> cut off by a type buffer (1024 bytes), its layout would be wrong
    *> without a word. (Csmith found the 256-byte version of this.)
    IF FS-NAME(1:1) = "{" OR FS-NAME(1:2) = "<{"
        MOVE FUNCTION LENGTH(FUNCTION TRIM(FS-NAME TRAILING)) TO RS-TL
        IF RS-TL >= 1024 OR (FS-NAME(RS-TL:1) NOT = "}" AND FS-NAME(RS-TL:1) NOT = ">")
            MOVE "a literal struct type's text is over 1024 bytes (type buffers are 1024)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
    END-IF
    IF ST-N >= 256
        MOVE "more than 256 struct types" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    ADD 1 TO ST-N
    MOVE ST-N TO FS-IDX
    MOVE FS-NAME TO ST-NAME(FS-IDX)
    MOVE "N" TO ST-PACKED(FS-IDX) ST-DONE(FS-IDX)
    MOVE 0 TO ST-NF(FS-IDX) ST-SIZE(FS-IDX)
    MOVE 1 TO ST-ALIGN(FS-IDX)
    IF RS-BODY = "opaque"
        MOVE "Y" TO ST-DONE(FS-IDX)
        EXIT PARAGRAPH
    END-IF
    COMPUTE RS-LEN = FUNCTION LENGTH(FUNCTION TRIM(RS-BODY TRAILING))
    MOVE SPACES TO S2-SRC
    IF RS-BODY(1:2) = "<{"
        MOVE "Y" TO ST-PACKED(FS-IDX)
        COMPUTE S2-LEN = RS-LEN - 4
        IF S2-LEN > 0
            MOVE RS-BODY(3:S2-LEN) TO S2-SRC
        END-IF
    ELSE
        COMPUTE S2-LEN = RS-LEN - 2
        IF S2-LEN > 0
            MOVE RS-BODY(2:S2-LEN) TO S2-SRC
        END-IF
    END-IF
    PERFORM SPLIT2
    MOVE S2-N TO ST-NF(FS-IDX)
    PERFORM VARYING SF FROM 1 BY 1 UNTIL SF > S2-N
        MOVE S2-ITEM(SF) TO ST-FTY(FS-IDX, SF)
    END-PERFORM.

*> S2-SRC (S2-LEN chars) -> S2-ITEM(1..S2-N): whole pieces split on
*> top-level commas, quotes respected.
SPLIT2.
    MOVE 0 TO S2-N S2-PL S2-DEPTH
    MOVE "N" TO S2-Q
    MOVE SPACES TO S2-PIECE
    PERFORM VARYING S2-CI FROM 1 BY 1 UNTIL S2-CI > S2-LEN
        MOVE S2-SRC(S2-CI:1) TO S2-CH
        EVALUATE TRUE
            WHEN S2-Q = "Y"
                PERFORM S2-APPEND
                IF S2-CH = '"'
                    MOVE "N" TO S2-Q
                END-IF
            WHEN S2-CH = '"'
                MOVE "Y" TO S2-Q
                PERFORM S2-APPEND
            WHEN S2-CH = "(" OR S2-CH = "[" OR S2-CH = "{" OR S2-CH = "<"
                ADD 1 TO S2-DEPTH
                PERFORM S2-APPEND
            WHEN S2-CH = ")" OR S2-CH = "]" OR S2-CH = "}" OR S2-CH = ">"
                SUBTRACT 1 FROM S2-DEPTH
                PERFORM S2-APPEND
            WHEN S2-CH = "," AND S2-DEPTH = 0
                PERFORM S2-FLUSH
            WHEN OTHER
                PERFORM S2-APPEND
        END-EVALUATE
    END-PERFORM
    PERFORM S2-FLUSH.

S2-APPEND.
    ADD 1 TO S2-PL
    MOVE S2-CH TO S2-PIECE(S2-PL:1).

S2-FLUSH.
    IF S2-PIECE NOT = SPACES
        IF S2-N >= 1024
            MOVE "more than 1024 items in one list" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO S2-N
        MOVE FUNCTION TRIM(S2-PIECE) TO S2-ITEM(S2-N)
    END-IF
    MOVE SPACES TO S2-PIECE
    MOVE 0 TO S2-PL.

*> OPND "getelementptr(T, ptr @g, i32 0, i32 1)" -> NUM-VAL, an address
*> known at translate time (indices must be literals, base a global).
CONST-GEP.
    COMPUTE CG-LEN = FUNCTION LENGTH(FUNCTION TRIM(OPND TRAILING))
    MOVE SPACES TO S2-SRC
    COMPUTE S2-LEN = CG-LEN - 15
    MOVE OPND(15:S2-LEN) TO S2-SRC
    PERFORM SPLIT2
    IF S2-N < 2 OR S2-N > 32
        MOVE "malformed constant getelementptr" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE S2-N TO CG-N
    PERFORM VARYING CG-I FROM 1 BY 1 UNTIL CG-I > CG-N
        *> a type cut off here would be laid out wrong without a word
        IF S2-ITEM(CG-I)(1024:1) NOT = SPACE
            MOVE "a constant getelementptr operand over 1024 bytes (type buffers are 1024)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE S2-ITEM(CG-I) TO CG-ITEM(CG-I)
    END-PERFORM
    MOVE CG-ITEM(1) TO CG-CUR
    MOVE CG-ITEM(2) TO LW-IN
    PERFORM LAST-WORD
    EVALUATE TRUE
        WHEN LW-OUT(1:1) = "@"
            MOVE LW-OUT TO LK-NAME
            PERFORM FIND-GLOBAL
            IF LK-FOUND NOT = "Y"
                MOVE "constant getelementptr on a non-data global" TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE LK-VAL TO CG-ADDR
        WHEN LW-OUT = "null"
            MOVE 0 TO CG-ADDR
        WHEN FUNCTION TEST-NUMVAL(LW-OUT) = 0
            *> an inner constant expression, already folded to a number
            MOVE FUNCTION NUMVAL(LW-OUT) TO CG-ADDR
        WHEN OTHER
            MOVE "nested constant expression in getelementptr" TO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    PERFORM VARYING CG-I FROM 3 BY 1 UNTIL CG-I > CG-N
        MOVE CG-ITEM(CG-I) TO LW-IN
        PERFORM LAST-WORD
        IF FUNCTION TEST-NUMVAL(LW-OUT) NOT = 0
            MOVE "constant getelementptr with a non-literal index" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE FUNCTION NUMVAL(LW-OUT) TO CG-IDX
        EVALUATE TRUE
            WHEN CG-I = 3
                MOVE CG-CUR TO TS-TY
                PERFORM TYPE-SIZE
                COMPUTE CG-ADDR = CG-ADDR + CG-IDX * TS-SIZE
            WHEN CG-CUR(1:1) = "[" OR (CG-CUR(1:1) = "<" AND CG-CUR(2:1) IS NUMERIC)
                MOVE CG-CUR TO TS-TY
                PERFORM ARRAY-ELEM
                MOVE TS-ELEM TO CG-CUR
                MOVE CG-CUR TO TS-TY
                PERFORM TYPE-SIZE
                COMPUTE CG-ADDR = CG-ADDR + CG-IDX * TS-SIZE
            WHEN OTHER
                MOVE CG-CUR TO TS-TY
                PERFORM TYPE-SIZE
                MOVE CG-CUR TO FS-NAME
                PERFORM FIND-STRUCT
                IF FS-IDX = 0 OR CG-IDX < 0 OR CG-IDX >= ST-NF(FS-IDX)
                    MOVE "constant getelementptr: bad struct step" TO FATAL-MSG
                    PERFORM FATAL
                END-IF
                ADD ST-FOFF(FS-IDX, CG-IDX + 1) TO CG-ADDR
                MOVE ST-FTY(FS-IDX, CG-IDX + 1) TO CG-CUR
        END-EVALUATE
    END-PERFORM
    MOVE CG-ADDR TO NUM-VAL.

*> LW-IN "ptr @box" -> LW-OUT "@box"
LAST-WORD.
    COMPUTE LW-L = FUNCTION LENGTH(FUNCTION TRIM(LW-IN TRAILING))
    MOVE 0 TO LW-K
    INSPECT FUNCTION REVERSE(LW-IN(1:LW-L))
        TALLYING LW-K FOR CHARACTERS BEFORE INITIAL SPACE
    MOVE SPACES TO LW-OUT
    MOVE LW-IN(LW-L - LW-K + 1:LW-K) TO LW-OUT.

FIND-STRUCT.
    MOVE 0 TO FS-IDX
    PERFORM VARYING SI FROM 1 BY 1 UNTIL SI > ST-N
        IF ST-NAME(SI) = FS-NAME
            MOVE SI TO FS-IDX
            EXIT PERFORM
        END-IF
    END-PERFORM.

*> Lay out every struct whose fields are all known; repeat until nothing
*> changes. Nested anonymous structs register themselves on the way.
RESOLVE-STRUCTS.
    MOVE "Y" TO RS-PROGRESS
    PERFORM UNTIL RS-PROGRESS = "N"
        MOVE "N" TO RS-PROGRESS
        PERFORM VARYING CL-SI FROM 1 BY 1 UNTIL CL-SI > ST-N
            IF ST-DONE(CL-SI) = "N"
                PERFORM COMPUTE-LAYOUT
                IF ST-DONE(CL-SI) = "Y"
                    MOVE "Y" TO RS-PROGRESS
                END-IF
            END-IF
        END-PERFORM
    END-PERFORM.

*> Field offsets for struct CL-SI: each field aligned to its own
*> alignment (unless packed), size rounded up to the largest alignment.
COMPUTE-LAYOUT.
    MOVE 0 TO CL-OFF
    MOVE 1 TO CL-MAXAL
    MOVE "Y" TO CL-OK
    PERFORM VARYING SF FROM 1 BY 1 UNTIL SF > ST-NF(CL-SI) OR CL-OK = "N"
        MOVE ST-FTY(CL-SI, SF) TO SA-TY
        PERFORM SIZE-ALIGN
        IF SA-OK = "N"
            MOVE "N" TO CL-OK
        ELSE
            IF ST-PACKED(CL-SI) = "N"
                IF FUNCTION MOD(CL-OFF, SA-ALIGN) NOT = 0
                    COMPUTE CL-OFF = CL-OFF + SA-ALIGN
                                   - FUNCTION MOD(CL-OFF, SA-ALIGN)
                END-IF
                IF SA-ALIGN > CL-MAXAL
                    MOVE SA-ALIGN TO CL-MAXAL
                END-IF
            END-IF
            MOVE CL-OFF TO ST-FOFF(CL-SI, SF)
            ADD SA-SIZE TO CL-OFF
        END-IF
    END-PERFORM
    IF CL-OK = "Y"
        IF FUNCTION MOD(CL-OFF, CL-MAXAL) NOT = 0
            COMPUTE CL-OFF = CL-OFF + CL-MAXAL - FUNCTION MOD(CL-OFF, CL-MAXAL)
        END-IF
        MOVE CL-OFF TO ST-SIZE(CL-SI)
        MOVE CL-MAXAL TO ST-ALIGN(CL-SI)
        MOVE "Y" TO ST-DONE(CL-SI)
    END-IF.

*> TS-TY "[10 x [3 x i32]]" -> TS-N 10, TS-ELEM "[3 x i32]"
ARRAY-ELEM.
    MOVE TS-TY TO AE-IN
    PERFORM ARRAY-SPLIT
    MOVE AE-N TO TS-N
    MOVE AE-ELEM TO TS-ELEM.

ARRAY-SPLIT.
    MOVE 0 TO AE-K
    INSPECT AE-IN TALLYING AE-K FOR CHARACTERS BEFORE INITIAL " x "
    COMPUTE AE-L = FUNCTION LENGTH(FUNCTION TRIM(AE-IN TRAILING))
    MOVE FUNCTION NUMVAL(AE-IN(2:AE-K - 1)) TO AE-N
    MOVE SPACES TO AE-ELEM
    MOVE AE-IN(AE-K + 4:AE-L - AE-K - 4) TO AE-ELEM.

ED-NUM.
    MOVE NUM-VAL TO NUM-ED
    MOVE FUNCTION TRIM(NUM-ED) TO NUM-TXT.

EMIT.
    IF EMIT-TAG NOT = SPACE AND EMIT-TO = "B"
        *> one of two variants: END-FUNCTION keeps the one that matches
        *> the function's slots, and drops the "!" and the tag
        MOVE E-LINE TO EM-SAVE
        MOVE SPACES TO E-LINE
        STRING "!" DELIMITED BY SIZE EMIT-TAG DELIMITED BY SIZE
               EM-SAVE(1:254) DELIMITED BY SIZE INTO E-LINE
    END-IF
    IF EMIT-TO = "I"
        IF INIT-N >= 200000
            MOVE "more than 200000 global initializer lines" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO INIT-N
        MOVE E-LINE TO INIT-LINE(INIT-N)
    ELSE
        IF BODY-N >= 400000
            MOVE "function too large for the body buffer" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO BODY-N
        MOVE E-LINE TO BODY-LINE(BODY-N)
    END-IF.

WRITE-OUT.
    WRITE COB-REC FROM E-LINE.

WRITE-PROLOGUE.
    MOVE ">>SOURCE FORMAT IS FREE" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "*> Generated by COBOLC. Do not edit. Do not ask why." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "IDENTIFICATION DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'PROGRAM-ID. COBOLC-START AS "cobolc_start".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "DATA DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "WORKING-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "PROCEDURE DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    *> no MOVE LOW-VALUES TO CC-MEM: libcob callocs EXTERNAL storage, and
    *> touching 256 MB by hand would cost every program 0.14 s.
    MOVE MEM-SIZE TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " TO CC-SP" DELIMITED BY SIZE INTO E-LINE
    PERFORM WRITE-OUT
    MOVE '    CALL "cobolc_init_globals"' TO E-LINE
    PERFORM WRITE-OUT
    *> main(void) is @main; on wasm32, main(int argc, char **argv) is
    *> @__main_argc_argv. With the real libc, its @__main_void fetches the
    *> arguments (args_get, W-ARGV in wasi.cob) and calls main with them.
    *> Without it, argc = 0 and argv points into the NULL guard (always
    *> zero), so argv[0] is NULL, as C requires.
    MOVE "    MOVE 0 TO CC-ARG(1)" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE 1020 TO CC-ARG(2)" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "@main" TO LK-NAME
    PERFORM FIND-FUNC
    IF FN-T-IDX = 0
        MOVE "@__main_void" TO LK-NAME
        PERFORM FIND-FUNC
        IF FN-T-IDX > 0
            IF FN-T-DEF(FN-T-IDX) NOT = "Y"
                MOVE 0 TO FN-T-IDX
            END-IF
        END-IF
    END-IF
    IF FN-T-IDX = 0
        MOVE "@__main_argc_argv" TO LK-NAME
        PERFORM FIND-FUNC
    END-IF
    IF FN-T-IDX = 0
        MOVE "no main() in this program (or main(int, char **))" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE FN-T-NAME(FN-T-IDX) TO MG-IN
    PERFORM MANGLE
    MOVE SPACES TO E-LINE
    STRING '    CALL "' DELIMITED BY SIZE MG-OUT DELIMITED BY SPACE
           '"' DELIMITED BY SIZE INTO E-LINE
    PERFORM WRITE-OUT
    IF SJ-MODULE = "Y"
        MOVE "    IF CC-LJ-ACTIVE NOT = 0" TO E-LINE
        PERFORM WRITE-OUT
        MOVE '        DISPLAY "cobolc: longjmp to a frame that already returned"'
            TO E-LINE
        PERFORM WRITE-OUT
        MOVE "            UPON SYSERR" TO E-LINE
        PERFORM WRITE-OUT
        MOVE "        MOVE 134 TO RETURN-CODE STOP RUN" TO E-LINE
        PERFORM WRITE-OUT
        MOVE "    END-IF" TO E-LINE
        PERFORM WRITE-OUT
    END-IF
    *> a real libc is linked in: let exit() flush stdio and call proc_exit
    MOVE "@exit" TO LK-NAME
    PERFORM FIND-FUNC
    IF FN-T-IDX > 0
        IF FN-T-DEF(FN-T-IDX) = "Y"
            MOVE "    MOVE CC-RET TO CC-ARG(1)" TO E-LINE
            PERFORM WRITE-OUT
            MOVE '    CALL "c_exit"' TO E-LINE
            PERFORM WRITE-OUT
        END-IF
    END-IF
    MOVE "    MOVE CC-RET TO RETURN-CODE" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    STOP RUN." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "END PROGRAM COBOLC-START." TO E-LINE
    PERFORM WRITE-OUT.

*> The initializers go in parts of about 2,000 lines, each its own program,
*> called in order. DOOM's were one 64,000-line program, which took clang
*> longer than the rest of DOOM together and which V8 refused to load (over
*> 50,000 locals in one function). A part never ends between "MOVE n TO T32"
*> and the "MOVE T32B TO CC-MEM(...)" that uses it: the temporaries live in
*> each program's own WORKING-STORAGE.
WRITE-INIT-PROGRAM.
    MOVE 0 TO INIT-PARTS
    MOVE 1 TO K
    PERFORM UNTIL K > INIT-N
        ADD 1 TO INIT-PARTS
        MOVE INIT-PARTS TO NUM-VAL
        PERFORM ED-NUM
        MOVE " " TO E-LINE
        PERFORM WRITE-OUT
        MOVE "IDENTIFICATION DIVISION." TO E-LINE
        PERFORM WRITE-OUT
        MOVE SPACES TO E-LINE
        STRING "PROGRAM-ID. COBOLC-INIT-" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE
               ' AS "cobolc_init_globals_' DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE '".' DELIMITED BY SIZE INTO E-LINE
        PERFORM WRITE-OUT
        MOVE "DATA DIVISION." TO E-LINE
        PERFORM WRITE-OUT
        MOVE "WORKING-STORAGE SECTION." TO E-LINE
        PERFORM WRITE-OUT
        MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
        PERFORM WRITE-OUT
        MOVE "PROCEDURE DIVISION." TO E-LINE
        PERFORM WRITE-OUT
        MOVE 0 TO INIT-CHUNK
        PERFORM UNTIL K > INIT-N
            IF INIT-CHUNK >= 2000 AND INIT-LINE(K)(1:10) NOT = "    MOVE T"
                EXIT PERFORM
            END-IF
            MOVE INIT-LINE(K) TO E-LINE
            PERFORM WRITE-OUT
            ADD 1 TO INIT-CHUNK K
        END-PERFORM
        MOVE "    GOBACK." TO E-LINE
        PERFORM WRITE-OUT
        MOVE SPACES TO E-LINE
        STRING "END PROGRAM COBOLC-INIT-" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE "." DELIMITED BY SIZE INTO E-LINE
        PERFORM WRITE-OUT
    END-PERFORM
    MOVE " " TO E-LINE
    PERFORM WRITE-OUT
    MOVE "IDENTIFICATION DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'PROGRAM-ID. COBOLC-INIT AS "cobolc_init_globals".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "DATA DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "WORKING-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "PROCEDURE DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > INIT-PARTS
        MOVE K TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING '    CALL "cobolc_init_globals_' DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE '"' DELIMITED BY SIZE INTO E-LINE
        PERFORM WRITE-OUT
    END-PERFORM
    *> malloc's heap starts after the globals, 16-byte aligned
    COMPUTE NUM-VAL = GLOBAL-BRK + 16 - FUNCTION MOD(GLOBAL-BRK, 16)
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " TO CC-BRK." DELIMITED BY SIZE INTO E-LINE
    PERFORM WRITE-OUT
    *> C constructors, lowest priority number first
    PERFORM VARYING CT-I FROM 2 BY 1 UNTIL CT-I > CT-N
        MOVE CT-PRIO(CT-I) TO CT-TMP-P
        MOVE CT-NAME(CT-I) TO CT-TMP-N
        COMPUTE CT-J = CT-I - 1
        PERFORM UNTIL CT-J < 1
            IF CT-PRIO(CT-J) <= CT-TMP-P
                EXIT PERFORM
            END-IF
            MOVE CT-PRIO(CT-J) TO CT-PRIO(CT-J + 1)
            MOVE CT-NAME(CT-J) TO CT-NAME(CT-J + 1)
            SUBTRACT 1 FROM CT-J
        END-PERFORM
        MOVE CT-TMP-P TO CT-PRIO(CT-J + 1)
        MOVE CT-TMP-N TO CT-NAME(CT-J + 1)
    END-PERFORM
    PERFORM VARYING CT-I FROM 1 BY 1 UNTIL CT-I > CT-N
        MOVE CT-NAME(CT-I) TO MG-IN
        PERFORM MANGLE
        MOVE SPACES TO E-LINE
        STRING '    CALL "' DELIMITED BY SIZE MG-OUT DELIMITED BY SPACE
               '"' DELIMITED BY SIZE INTO E-LINE
        PERFORM WRITE-OUT
    END-PERFORM
    MOVE "    GOBACK." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "END PROGRAM COBOLC-INIT." TO E-LINE
    PERFORM WRITE-OUT.

*> One WHEN per function whose address was taken. RECURSIVE because a
*> callback may itself call through a pointer while we're still in here.
WRITE-DISPATCH-PROGRAM.
    MOVE " " TO E-LINE
    PERFORM WRITE-OUT
    MOVE "*> Function pointers: an EVALUATE, as the ancients intended." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "IDENTIFICATION DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'PROGRAM-ID. COBOLC-DISPATCH AS "cobolc_dispatch" RECURSIVE.'
        TO E-LINE
    PERFORM WRITE-OUT
    MOVE "DATA DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "WORKING-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "PROCEDURE DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    EVALUATE CC-FN" TO E-LINE
    PERFORM WRITE-OUT
    *> also keeps the EVALUATE legal when no address was ever taken
    MOVE "        WHEN 0" TO E-LINE
    PERFORM WRITE-OUT
    MOVE '            DISPLAY "cobolc: call through a NULL function pointer"'
        TO E-LINE
    PERFORM WRITE-OUT
    MOVE "                UPON SYSERR" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "            MOVE 139 TO RETURN-CODE" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "            STOP RUN" TO E-LINE
    PERFORM WRITE-OUT
    PERFORM VARYING FF-I FROM 1 BY 1 UNTIL FF-I > FN-T-N
        IF FN-T-TAKEN(FF-I) = "Y"
            COMPUTE NUM-VAL = FN-ID-BASE + FF-I
            PERFORM ED-NUM
            MOVE FN-T-NAME(FF-I) TO MG-IN
            PERFORM MANGLE
            MOVE SPACES TO E-LINE
            STRING "        WHEN " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ' CALL "' DELIMITED BY SIZE MG-OUT DELIMITED BY SPACE
                   '"' DELIMITED BY SIZE INTO E-LINE
            PERFORM WRITE-OUT
        END-IF
    END-PERFORM
    MOVE "        WHEN OTHER" TO E-LINE
    PERFORM WRITE-OUT
    MOVE '            DISPLAY "cobolc: call through a bad function pointer: "'
        TO E-LINE
    PERFORM WRITE-OUT
    MOVE "                CC-FN UPON SYSERR" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "            MOVE 139 TO RETURN-CODE" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "            STOP RUN" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    END-EVALUATE" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    GOBACK." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "END PROGRAM COBOLC-DISPATCH." TO E-LINE
    PERFORM WRITE-OUT.

FATAL.
    MOVE LINE-NO TO LINE-NO-ED
    DISPLAY "cobolc: line " FUNCTION TRIM(LINE-NO-ED) ": "
        FUNCTION TRIM(FATAL-MSG) UPON SYSERR
    DISPLAY "    " FUNCTION TRIM(LN) UPON SYSERR
    CLOSE IR-FILE COB-FILE
    MOVE 1 TO RETURN-CODE
    STOP RUN.
