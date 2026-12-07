>>SOURCE FORMAT IS FREE
*> =====================================================================
*> COBOLC -- a C compiler whose back end emits COBOL, written in COBOL.
*>
*>   C --clang--> LLVM IR --opt reg2mem--> LLVM IR --COBOLC--> COBOL
*>     --cobc--> C --gcc--> machine code
*>
*> Yes, the C comes back. That is the joke. It is also the build.
*>
*> Input : a textual .ll file (clang --target=wasm32 -O1, then
*>         opt -passes=reg2mem so there are no phi nodes).
*> Output: one free-format COBOL source file containing
*>           COBOLC-START   the entry point (sets up memory, calls main)
*>           CFN-nnnn       one RECURSIVE program per C function
*>           COBOLC-INIT    writes global initializers into CC-MEM
*>         Link it with runtime/libcobolc.cob (see Makefile, bin/c2cob).
*>
*> Value model: every SSA value lives in V(n), a BINARY-DOUBLE in the
*> function's LOCAL-STORAGE, held in CANONICAL SIGNED form for its LLVM
*> type (i32 -1 is -1, never 4294967295). i1 is 0/1. Every arithmetic
*> result is wrapped back into range with FUNCTION MOD. Unsigned ops
*> reinterpret on the fly with MOD 2**w.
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
FD IR-FILE.
01 IR-REC                PIC X(4096).
FD COB-FILE.
01 COB-REC               PIC X(256).

WORKING-STORAGE SECTION.
*> ---------------------------------------------------------------- I/O
01 WS-IN-NAME            PIC X(512).
01 WS-OUT-NAME           PIC X(512).
01 WS-IN-STAT            PIC XX.
01 WS-OUT-STAT           PIC XX.
01 WS-EOF                PIC X VALUE "N".
01 LN                    PIC X(4096).
01 LN-LEN                BINARY-LONG.
01 LINE-NO               BINARY-LONG VALUE 0.
01 LINE-NO-ED            PIC Z(8)9.
01 FATAL-MSG             PIC X(200).

*> ---------------------------------------------------------- tokenizer
01 TOK-TABLE.
   05 TOK                PIC X(2048) OCCURS 64.
01 TOK-N                 BINARY-LONG.
01 TB                    PIC X(2048).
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
   05 SYM-ENTRY OCCURS 8192.
      10 SYM-NAME        PIC X(128).
      10 SYM-KIND        PIC X.
      10 SYM-VAL         BINARY-DOUBLE SIGNED.
01 SYM-N                 BINARY-LONG VALUE 0.
01 SYM-GN                BINARY-LONG VALUE 0.
01 LK-NAME               PIC X(128).
01 LK-FOUND              PIC X.
01 LK-VAL                BINARY-DOUBLE SIGNED.

*> -------------------------------------------------------- output bufs
*> A function's body is buffered because its LOCAL-STORAGE (which must
*> come first in COBOL) depends on how many SSA values it turned out
*> to have. COBOL: declare everything up front, or else.
01 BODY-BUF.
   05 BODY-LINE          PIC X(256) OCCURS 40000.
01 BODY-N                BINARY-LONG VALUE 0.
01 INIT-BUF.
   05 INIT-LINE          PIC X(256) OCCURS 20000.
01 INIT-N                BINARY-LONG VALUE 0.
01 E-LINE                PIC X(256).
01 EMIT-TO               PIC X VALUE "B".

*> ----------------------------------------------------- function state
01 IN-FUNC               PIC X VALUE "N".
01 IN-SWITCH             PIC X VALUE "N".
01 SW-DEFAULT            PIC X(80).
01 FN-COUNT              BINARY-LONG VALUE 0.
01 FN-COUNT-ED           PIC 9(4).
01 FN-NAME               PIC X(128).
01 FN-SIG                PIC X(2048).
01 V-COUNT               BINARY-LONG VALUE 0.
01 GLOBAL-BRK            BINARY-DOUBLE SIGNED VALUE 1024.

*> ---------------------------------------------------- function table
*> Filled by a first pass over the whole file (globals can point at
*> functions defined later). A function pointer is FN-ID-BASE + index:
*> above all of CC-MEM, so it never equals a data address.
01 FN-TABLE.
   05 FN-ENTRY OCCURS 4096.
      10 FN-T-NAME       PIC X(128).
      10 FN-T-TAKEN      PIC X.
      10 FN-T-DEF        PIC X.
01 FN-T-N                BINARY-LONG VALUE 0.
01 FN-T-IDX              BINARY-LONG.
01 FF-I                  BINARY-LONG.
01 FN-ID-BASE            BINARY-DOUBLE SIGNED VALUE 16777216.
01 INDIRECT              PIC X.
01 CALLEE-VAR            PIC X(128).
*> varargs: for variadic functions defined in this module the caller
*> packs the extra arguments into a stack buffer (wasm32 layout: natural
*> alignment) and passes its address as a hidden last argument.
01 VA-MODE               PIC X.
01 VA-NFIX               BINARY-LONG.
01 VA-FIRST              BINARY-LONG.
01 VA-DOTS               BINARY-LONG.
01 VA-OFF                BINARY-DOUBLE SIGNED.
01 VA-TOTAL              BINARY-DOUBLE SIGNED.
01 VA-SIZE               BINARY-DOUBLE SIGNED.
01 VA-ALIGN              BINARY-DOUBLE SIGNED.

*> -------------------------------------------------- instruction parse
01 DST                   PIC X(128).
01 OP                    PIC X(64).
01 P                     BINARY-LONG.
01 ARG-TABLE.
   05 A                  PIC X(2048) OCCURS 64.
01 AN                    BINARY-LONG.
01 K                     BINARY-LONG.
01 K2                    BINARY-LONG.
01 L                     BINARY-LONG.
01 PP                    BINARY-LONG.

*> ------------------------------------------- call / param arg splitter
01 PARGS                 PIC X(2048).
01 PARGS-LEN             BINARY-LONG.
01 PIECE                 PIC X(2048).
01 PIECE-LEN             BINARY-LONG.
01 SPLIT-TABLE.
   05 SPLIT-VAL          PIC X(256)  OCCURS 128.
   05 SPLIT-TY           PIC X(256)  OCCURS 128.
   05 SPLIT-FULL         PIC X(2048) OCCURS 128.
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
      10 ST-NAME         PIC X(256).
      10 ST-PACKED       PIC X.
      10 ST-DONE         PIC X.
      10 ST-SIZE         BINARY-DOUBLE SIGNED.
      10 ST-ALIGN        BINARY-DOUBLE SIGNED.
      10 ST-NF           BINARY-LONG.
      10 ST-FIELD OCCURS 128.
         15 ST-FOFF      BINARY-DOUBLE SIGNED.
         15 ST-FTY       PIC X(128).
01 ST-N                  BINARY-LONG VALUE 0.
01 SI                    BINARY-LONG.
01 SF                    BINARY-LONG.
01 FS-NAME               PIC X(256).
01 FS-IDX                BINARY-LONG.
01 RS-BODY               PIC X(2048).
01 RS-LEN                BINARY-LONG.
01 RS-PROGRESS           PIC X.
01 SA-TY                 PIC X(256).
01 SA-SIZE               BINARY-DOUBLE SIGNED.
01 SA-ALIGN              BINARY-DOUBLE SIGNED.
01 SA-MULT               BINARY-DOUBLE SIGNED.
01 SA-OK                 PIC X.
01 CL-OFF                BINARY-DOUBLE SIGNED.
01 CL-MAXAL              BINARY-DOUBLE SIGNED.
01 CL-OK                 PIC X.
01 AE-IN                 PIC X(256).
01 AE-N                  BINARY-DOUBLE SIGNED.
01 AE-ELEM               PIC X(256).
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
01 FO-OP                 PIC X(3).
01 FO-PRED               PIC X(3).
01 FO-A                  PIC X(64).
01 FO-B                  PIC X(64).
01 FO-W                  BINARY-LONG.
01 FO-W2                 BINARY-LONG.
01 BV-ANY                PIC X.
01 BV-SAVE               PIC X(64).
01 BV-POS                BINARY-LONG.
01 BV-TY                 PIC X(256).
01 BV-SRC                PIC X(64).
01 BV-SIZE-TXT           PIC X(32).
01 BV-NAME               PIC X(128).
01 BV-TABLE.
   05 BV-REF             PIC X(64) OCCURS 32.
01 SP-Q                  PIC X.

*> -------------------------------------------- second, private splitter
*> SPLIT-ARGS's results are often still being iterated when a struct
*> gets registered or a constant GEP gets folded, so those use SPLIT2.
*> No recursion, no locals: every routine needs its own scratch.
01 S2-SRC                PIC X(2048).
01 S2-LEN                BINARY-LONG.
01 S2-CI                 BINARY-LONG.
01 S2-DEPTH              BINARY-LONG.
01 S2-Q                  PIC X.
01 S2-CH                 PIC X.
01 S2-PIECE              PIC X(2048).
01 S2-PL                 BINARY-LONG.
01 S2-TABLE.
   05 S2-ITEM            PIC X(2048) OCCURS 128.
01 S2-N                  BINARY-LONG.

*> --------------------------------------- constant-expression GEP fold
01 CG-TABLE.
   05 CG-ITEM            PIC X(256) OCCURS 32.
01 CG-N                  BINARY-LONG.
01 CG-I                  BINARY-LONG.
01 CG-LEN                BINARY-LONG.
01 CG-CUR                PIC X(256).
01 CG-ADDR               BINARY-DOUBLE SIGNED.
01 CG-IDX                BINARY-DOUBLE SIGNED.
01 LW-IN                 PIC X(256).
01 LW-OUT                PIC X(256).
01 LW-K                  BINARY-LONG.
01 LW-L                  BINARY-LONG.
01 NG-I                  BINARY-LONG.
01 NG-J                  BINARY-LONG.
01 NG-TMP                PIC X(4096).
01 CL-SI                 BINARY-LONG.

*> ------------------------------------- aggregate initializer work stack
*> Nested constants ({ %struct.p { i32 1, i32 2 }, [2 x i8] c"hi" })
*> are walked with an explicit stack, for the same no-recursion reason.
01 WK-STACK.
   05 WK-ENTRY OCCURS 1024.
      10 WK-TY           PIC X(256).
      10 WK-INIT         PIC X(2048).
      10 WK-ADDR         BINARY-DOUBLE SIGNED.
01 WK-N                  BINARY-LONG.
01 WK-TY1                PIC X(256).
01 WK-INIT1              PIC X(2048).
01 WK-ADDR1              BINARY-DOUBLE SIGNED.
01 WK-ETY                PIC X(256).
01 WK-ESIZE              BINARY-DOUBLE SIGNED.
01 WK-SIDX               BINARY-LONG.
01 WK-VAL                PIC X(2048).
01 WK-FADDR              BINARY-DOUBLE SIGNED.
01 PR-CI                 BINARY-LONG.
01 PR-DEPTH              BINARY-LONG.
01 PR-LEN                BINARY-LONG.

*> ----------------------------------------------------------- operands
01 OPND                  PIC X(2048).
01 OPX                   PIC X(64).
01 OPE                   PIC X(64).
01 X1                    PIC X(64).
01 X2                    PIC X(64).
01 X3                    PIC X(64).
01 M1                    PIC X(64).
01 M2                    PIC X(64).
01 DX                    PIC X(64).
01 NUM-VAL               BINARY-DOUBLE SIGNED.
01 NUM-ED                PIC -(19)9.
01 NUM-TXT               PIC X(32).
01 SZ-TXT                PIC X(32).
01 AL-TXT                PIC X(32).
01 PARA                  PIC X(80).
01 PARA2                 PIC X(80).
01 PR-IN                 PIC X(2048).
01 EXPR                  PIC X(1024).
01 EXPR-PTR              BINARY-LONG.
01 COP                   PIC X(8).
01 UNSIGNED-CMP          PIC X.
01 CALLEE                PIC X(128).

*> -------------------------------------------------------------- types
01 TY                    PIC X(256).
01 TW                    BINARY-LONG.
01 HALF-TXT              PIC X(32).
01 FULL-TXT              PIC X(32).
01 TS-TY                 PIC X(256).
01 TS-SIZE               BINARY-DOUBLE SIGNED.
01 TS-MULT               BINARY-DOUBLE SIGNED.
01 TS-N                  BINARY-DOUBLE SIGNED.
01 TS-L                  BINARY-LONG.
01 TS-K                  BINARY-LONG.
01 TS-ELEM               PIC X(256).
01 CUR-TY                PIC X(256).
01 ALIGN-N               BINARY-DOUBLE SIGNED.

*> ------------------------------------------------------------ globals
01 G-TY                  PIC X(256).
01 G-INIT                PIC X(2048).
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
    ACCEPT WS-IN-NAME FROM ARGUMENT-VALUE
    ACCEPT WS-OUT-NAME FROM ARGUMENT-VALUE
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
    CLOSE IR-FILE
    OPEN INPUT IR-FILE
    MOVE "N" TO WS-EOF
    MOVE 0 TO LINE-NO
    OPEN OUTPUT COB-FILE
    PERFORM WRITE-PROLOGUE
    PERFORM UNTIL WS-EOF = "Y"
        READ IR-FILE INTO LN
            AT END
                MOVE "Y" TO WS-EOF
            NOT AT END
                ADD 1 TO LINE-NO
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
        READ IR-FILE INTO LN
            AT END
                MOVE "Y" TO WS-EOF
            NOT AT END
                ADD 1 TO LINE-NO
                PERFORM TRIM-LN
                EVALUATE TRUE
                    WHEN LN(1:7) = "define " OR LN(1:8) = "declare "
                        PERFORM TOKENIZE
                        PERFORM REGISTER-FUNCTION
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
    END-PERFORM.

TRIM-LN.
    MOVE 4096 TO LN-LEN
    PERFORM UNTIL LN-LEN = 0
        IF LN(LN-LEN:1) NOT = SPACE
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM LN-LEN
    END-PERFORM.

PROCESS-LINE.
    PERFORM TRIM-LN
    IF LN-LEN = 0
        EXIT PARAGRAPH
    END-IF
    PERFORM NORMALIZE-CONST-GEP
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

*> Split LN into TOK(1..TOK-N) on spaces and commas, but not inside
*> (), [], {}, <> or "". Everything after a top-level ';' is a comment.
TOKENIZE.
    MOVE 0 TO TOK-N TB-LEN DEPTH
    MOVE "N" TO IN-Q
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
    IF TB-LEN < 2048
        ADD 1 TO TB-LEN
        MOVE CHR TO TB(TB-LEN:1)
    END-IF.

TB-FLUSH.
    IF TB-LEN > 0
        IF TOK-N < 64
            ADD 1 TO TOK-N
            MOVE TB(1:TB-LEN) TO TOK(TOK-N)
        END-IF
        MOVE 0 TO TB-LEN
    END-IF.

*> =====================================================================
*> Functions
*> =====================================================================
START-FUNCTION.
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
    MOVE SYM-GN TO SYM-N
    MOVE 0 TO V-COUNT BODY-N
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
        PERFORM RESOLVE-OPERAND
        MOVE SJ TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-ARG(" DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE
               ") TO " DELIMITED BY SIZE
               OPX DELIMITED BY SPACE
               "." DELIMITED BY SIZE
               INTO E-LINE
        PERFORM EMIT
    END-PERFORM.

END-FUNCTION.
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
    MOVE SPACES TO E-LINE
    STRING "PROGRAM-ID. CFN-" DELIMITED BY SIZE
           FN-COUNT-ED DELIMITED BY SIZE
           ' AS "c_' DELIMITED BY SIZE
           FN-NAME DELIMITED BY SPACE
           '" RECURSIVE.' DELIMITED BY SIZE
           INTO E-LINE
    PERFORM WRITE-OUT
    MOVE "DATA DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "WORKING-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "LOCAL-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "01 LS-FRAME." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "   05 FRAME-SP USAGE BINARY-DOUBLE SIGNED." TO E-LINE
    PERFORM WRITE-OUT
    MOVE V-COUNT TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "   05 V USAGE BINARY-DOUBLE SIGNED OCCURS " DELIMITED BY SIZE
           NUM-TXT DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM WRITE-OUT
    MOVE "PROCEDURE DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "BB-ENTRY." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE CC-SP TO FRAME-SP." TO E-LINE
    PERFORM WRITE-OUT
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > BODY-N
        MOVE BODY-LINE(K) TO E-LINE
        PERFORM WRITE-OUT
    END-PERFORM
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
    STRING "BB-" DELIMITED BY SIZE PR-IN DELIMITED BY SPACE INTO PARA.

*> =====================================================================
*> Instructions
*> =====================================================================
TRANSLATE-INSTR.
    MOVE "double" TO FCTX
    IF TOK-N >= 2 AND TOK(2) = "="
        MOVE TOK(1) TO DST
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
    MOVE 0 TO AN
    PERFORM VARYING K FROM P BY 1 UNTIL K > TOK-N
        EVALUATE TOK(K)
            WHEN "nsw" WHEN "nuw" WHEN "exact" WHEN "inbounds"
            WHEN "disjoint" WHEN "nneg" WHEN "volatile" WHEN "samesign"
            WHEN "noundef" WHEN "signext" WHEN "zeroext" WHEN "nonnull"
            WHEN "fast" WHEN "nnan" WHEN "ninf" WHEN "nsz" WHEN "arcp"
            WHEN "contract" WHEN "afn" WHEN "reassoc" WHEN "noalias"
                CONTINUE
            WHEN OTHER
                ADD 1 TO AN
                MOVE TOK(K) TO A(AN)
        END-EVALUATE
    END-PERFORM
    IF DST NOT = SPACES
        MOVE DST TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE OPX TO DX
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
            PERFORM DO-SELECT
        WHEN "zext" WHEN "sext" WHEN "trunc"
        WHEN "bitcast" WHEN "ptrtoint" WHEN "inttoptr" WHEN "addrspacecast"
            PERFORM DO-CAST
        WHEN "freeze"
            MOVE A(2) TO OPND
            PERFORM RESOLVE-OPERAND
            MOVE OPX TO M1
            PERFORM EMIT-MOVE-M1-DX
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
        WHEN "phi"
            MOVE "phi node: run opt -passes=reg2mem first (bin/c2cob does)"
                TO FATAL-MSG
            PERFORM FATAL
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

*> --------------------------------------------------- integer binops
*> A(1)=type A(2)=lhs A(3)=rhs.  Result -> TBIG -> wrapped into DX.
DO-BINOP.
    MOVE A(1) TO TY
    PERFORM TYPE-WIDTH
    MOVE A(2) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X2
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
            STRING X1 DELIMITED BY SPACE " * (2 ** " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE ")" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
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
                   X1 DELIMITED BY SPACE " / (2 ** " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE "))" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
        WHEN "lshr"
            STRING "FUNCTION INTEGER(FUNCTION MOD(" DELIMITED BY SIZE
                   X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                   FULL-TXT DELIMITED BY SPACE
                   ") / (2 ** " DELIMITED BY SIZE
                   X2 DELIMITED BY SPACE "))" DELIMITED BY SIZE
                   INTO EXPR WITH POINTER EXPR-PTR
    END-EVALUATE
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE TBIG = " DELIMITED BY SIZE
           EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM EMIT-WRAP-TBIG.

*> DX = TBIG wrapped into the signed range of width TW.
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

*> --------------------------------------------- and / or / xor
*> COBOL has no bitwise operators on numbers. i1 gets IF statements,
*> "xor x, -1" (bitwise NOT) is -1 - x, and everything else goes to
*> cobolc_bitop, which peels bits off with DIVIDE BY 2 like it's 1959.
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
                   " NOT = 0 MOVE 1 TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " ELSE MOVE 0 TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN TW = 1 AND OP = "or"
            STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " NOT = 0 OR " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                   " NOT = 0 MOVE 1 TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " ELSE MOVE 0 TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN TW = 1 AND OP = "xor"
            STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " NOT = " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                   " MOVE 1 TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " ELSE MOVE 0 TO " DELIMITED BY SIZE
                   DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                   INTO E-LINE
            PERFORM EMIT
        WHEN OP = "xor" AND M2 = "-1"
            STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   " = -1 - " DELIMITED BY SIZE X1 DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
        WHEN OTHER
            EVALUATE OP
                WHEN "and" MOVE '    MOVE "A" TO BOP-OP.' TO E-LINE
                WHEN "or"  MOVE '    MOVE "O" TO BOP-OP.' TO E-LINE
                WHEN "xor" MOVE '    MOVE "X" TO BOP-OP.' TO E-LINE
            END-EVALUATE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " TO BOP-A." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
                   " TO BOP-B." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE TW TO NUM-VAL
            PERFORM ED-NUM
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   " TO BOP-W." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            MOVE '    CALL "cobolc_bitop" USING BOP-OP BOP-A BOP-B BOP-W BOP-R.'
                TO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE BOP-R TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
                   "." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
    END-EVALUATE.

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
    STRING "        MOVE 1 TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE 0 TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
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
    MOVE SPACES TO E-LINE
    STRING "    IF " DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " NOT = 0 MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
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
            ELSE
                MOVE SPACES TO E-LINE
                STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
                       " = FUNCTION MOD(" DELIMITED BY SIZE
                       X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
                       FULL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
            END-IF
        WHEN "sext"
            MOVE A(1) TO TY
            PERFORM TYPE-WIDTH
            IF TW = 1
                MOVE SPACES TO E-LINE
                STRING "    IF " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                       " NOT = 0 MOVE -1 TO " DELIMITED BY SIZE
                       DX DELIMITED BY SPACE " ELSE MOVE 0 TO " DELIMITED BY SIZE
                       DX DELIMITED BY SPACE " END-IF." DELIMITED BY SIZE
                       INTO E-LINE
                PERFORM EMIT
            ELSE
                PERFORM EMIT-MOVE-M1-DX
            END-IF
        WHEN "trunc"
            MOVE A(4) TO TY
            PERFORM TYPE-WIDTH
            MOVE SPACES TO E-LINE
            STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
                   " TO TBIG." DELIMITED BY SIZE INTO E-LINE
            PERFORM EMIT
            PERFORM EMIT-WRAP-TBIG
        WHEN OTHER
            PERFORM EMIT-MOVE-M1-DX
    END-EVALUATE.

EMIT-MOVE-M1-DX.
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> -------------------------------------------------------------- memory
*> alloca T [, align N]  -> carve TS-SIZE bytes off the emulated stack
DO-ALLOCA.
    IF AN >= 2 AND A(2) NOT = "align"
        MOVE "dynamic alloca / VLA is not supported (ROADMAP)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    MOVE 8 TO ALIGN-N
    PERFORM VARYING K FROM 1 BY 1 UNTIL K >= AN
        IF A(K) = "align"
            MOVE FUNCTION NUMVAL(A(K + 1)) TO ALIGN-N
        END-IF
    END-PERFORM
    MOVE TS-SIZE TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO SZ-TXT
    MOVE ALIGN-N TO NUM-VAL
    PERFORM ED-NUM
    MOVE NUM-TXT TO AL-TXT
    MOVE SPACES TO E-LINE
    STRING "    SUBTRACT " DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
           " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE CC-SP = CC-SP - FUNCTION MOD(CC-SP, " DELIMITED BY SIZE
           AL-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE CC-SP TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> load T, ptr p
DO-LOAD.
    MOVE A(1) TO TY
    PERFORM REJECT-AGGREGATE
    *> resolve first: a constant-GEP operand runs TYPE-SIZE itself
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    PERFORM SET-PUN-REGS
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
    PERFORM EMIT.

*> store T v, ptr p
DO-STORE.
    MOVE A(1) TO TY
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
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE X3 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
           " TO CC-MEM(" DELIMITED BY SIZE X1 DELIMITED BY SPACE
           " + 1:" DELIMITED BY SIZE SZ-TXT DELIMITED BY SPACE
           ")." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> A whole struct/array as one SSA value (clang -O1 mostly uses memcpy
*> instead, but it can happen).
REJECT-AGGREGATE.
    IF TY(1:1) = "%" OR TY(1:1) = "{" OR TY(1:1) = "<" OR TY(1:1) = "["
        MOVE "load/store of a whole aggregate (ROADMAP: first-class aggregates)"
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
    MOVE A(1) TO CUR-TY
    PERFORM VARYING K FROM 5 BY 2 UNTIL K > AN
        IF K > 5 AND CUR-TY(1:1) NOT = "["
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
            END-IF
        END-IF
    END-PERFORM
    MOVE SPACES TO E-LINE
    STRING "    COMPUTE " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " = " DELIMITED BY SIZE EXPR(1:EXPR-PTR - 1) DELIMITED BY SIZE
           "." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> ---------------------------------------------------------------- call
DO-CALL.
    MOVE 0 TO K2
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > AN OR K2 > 0
        IF A(K)(1:1) = "@" OR A(K)(1:1) = "%"
            MOVE K TO K2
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
    IF SPLIT-N > 32
        MOVE "call with more than 32 arguments (CC-ARG has 32 slots)"
            TO FATAL-MSG
        PERFORM FATAL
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
        PERFORM EMIT-BYVAL-RESTORE
        PERFORM EMIT-RET-MOVE
        EXIT PARAGRAPH
    END-IF
    IF CALLEE(1:5) = "llvm."
        MOVE "N" TO VA-MODE
        PERFORM DO-INTRINSIC
        EXIT PARAGRAPH
    END-IF
    INSPECT CALLEE REPLACING ALL "." BY "_"
    PERFORM EMIT-ARG-MOVES
    MOVE SPACES TO E-LINE
    STRING '    CALL "c_' DELIMITED BY SIZE CALLEE DELIMITED BY SPACE
           '".' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM EMIT-BYVAL-RESTORE
    PERFORM EMIT-RET-MOVE.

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
        IF BV-POS < 2048
            PERFORM EMIT-BYVAL-COPY
        END-IF
    END-PERFORM
    IF VA-MODE = "Y"
        PERFORM EMIT-VA-BUFFER
    END-IF
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        IF VA-MODE = "Y" AND SJ > VA-NFIX
            EXIT PERFORM CYCLE
        END-IF
        IF BV-REF(SJ) NOT = SPACES
            MOVE BV-REF(SJ) TO OPX
        ELSE
            MOVE SPLIT-TY(SJ) TO FCTX
            MOVE SPLIT-VAL(SJ) TO OPND
            PERFORM RESOLVE-OPERAND
        END-IF
        MOVE SJ TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " TO CC-ARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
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
        ADD VA-SIZE TO VA-OFF
    END-PERFORM
    COMPUTE VA-TOTAL = VA-OFF + 16 - FUNCTION MOD(VA-OFF, 16)
    MOVE VA-TOTAL TO NUM-VAL
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    SUBTRACT " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE CC-SP = CC-SP - FUNCTION MOD(CC-SP, 16)." TO E-LINE
    PERFORM EMIT
    MOVE 0 TO VA-OFF
    PERFORM VARYING SJ FROM VA-FIRST BY 1 UNTIL SJ > SPLIT-N
        PERFORM VA-SLOT
        *> width first: resolving a constant GEP would clobber TS-SIZE
        MOVE VA-SIZE TO TS-SIZE
        PERFORM SET-PUN-REGS
        MOVE SPLIT-TY(SJ) TO FCTX
        MOVE SPLIT-VAL(SJ) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " TO " DELIMITED BY SIZE M1 DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        MOVE VA-OFF TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
               " TO CC-MEM(CC-SP + " DELIMITED BY SIZE
               NUM-TXT DELIMITED BY SPACE " + 1:" DELIMITED BY SIZE
               SZ-TXT DELIMITED BY SPACE ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
        ADD VA-SIZE TO VA-OFF
    END-PERFORM.

*> size/alignment of vararg SJ; VA-OFF aligned up for it
VA-SLOT.
    MOVE SPLIT-TY(SJ) TO TS-TY
    PERFORM TYPE-SIZE
    MOVE TS-SIZE TO VA-SIZE
    MOVE SA-ALIGN TO VA-ALIGN
    IF VA-SIZE > 8
        MOVE "aggregate passed through ... (not supported)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    IF FUNCTION MOD(VA-OFF, VA-ALIGN) NOT = 0
        COMPUTE VA-OFF = VA-OFF + VA-ALIGN - FUNCTION MOD(VA-OFF, VA-ALIGN)
    END-IF.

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
    MOVE SPACES TO E-LINE
    STRING "    SUBTRACT " DELIMITED BY SIZE BV-SIZE-TXT DELIMITED BY SPACE
           " FROM CC-SP." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    MOVE "    COMPUTE CC-SP = CC-SP - FUNCTION MOD(CC-SP, 8)." TO E-LINE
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

EMIT-BYVAL-RESTORE.
    IF BV-ANY = "Y"
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE BV-SAVE DELIMITED BY SPACE
               " TO CC-SP." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

EMIT-RET-MOVE.
    IF DST NOT = SPACES
        MOVE SPACES TO E-LINE
        STRING "    MOVE CC-RET TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF.

DO-INTRINSIC.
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
            MOVE '    MOVE "A" TO BOP-OP.' TO E-LINE
            PERFORM EMIT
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
            MOVE "    MOVE 32 TO BOP-W." TO E-LINE
            PERFORM EMIT
            MOVE '    CALL "cobolc_bitop" USING BOP-OP BOP-A BOP-B BOP-W BOP-R.'
                TO E-LINE
            PERFORM EMIT
            MOVE SPACES TO E-LINE
            STRING "    MOVE BOP-R TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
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
    MOVE SPACES TO E-LINE
    IF CALLEE(6:1) = "u"
        STRING "    IF FUNCTION MOD(" DELIMITED BY SIZE
               X1 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ") " DELIMITED BY SIZE
               COP DELIMITED BY SPACE " FUNCTION MOD(" DELIMITED BY SIZE
               X2 DELIMITED BY SPACE ", " DELIMITED BY SIZE
               FULL-TXT DELIMITED BY SPACE ")" DELIMITED BY SIZE
               INTO E-LINE
    ELSE
        STRING "    IF " DELIMITED BY SIZE X1 DELIMITED BY SPACE
               " " DELIMITED BY SIZE COP DELIMITED BY SPACE
               " " DELIMITED BY SIZE X2 DELIMITED BY SPACE INTO E-LINE
    END-IF
    PERFORM EMIT
    MOVE SPACES TO E-LINE
    STRING "        MOVE " DELIMITED BY SIZE M1 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " ELSE MOVE " DELIMITED BY SIZE M2 DELIMITED BY SPACE
           " TO " DELIMITED BY SIZE DX DELIMITED BY SPACE
           " END-IF." DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT.

*> --------------------------------------------------------- terminators
DO-BR.
    IF A(1) = "label"
        MOVE A(2) TO PR-IN
        PERFORM MAKE-PARA
        MOVE SPACES TO E-LINE
        STRING "    GO TO " DELIMITED BY SIZE PARA DELIMITED BY SPACE
               "." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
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
    END-IF.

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
    PERFORM EMIT.

CLOSE-SWITCH.
    MOVE SPACES TO E-LINE
    STRING "        WHEN OTHER GO TO " DELIMITED BY SIZE
           SW-DEFAULT DELIMITED BY SPACE INTO E-LINE
    PERFORM EMIT
    MOVE "    END-EVALUATE." TO E-LINE
    PERFORM EMIT
    MOVE "N" TO IN-SWITCH.

DO-RET.
    IF A(1) NOT = "void"
        MOVE A(1) TO FCTX
        MOVE A(2) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " TO CC-RET." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-IF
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
    IF K2 = 0 OR K2 + 2 > TOK-N
        MOVE "unsupported global (extern data or alias?)" TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE TOK(K2 + 1) TO G-TY
    MOVE TOK(K2 + 2) TO G-INIT
    MOVE 8 TO ALIGN-N
    PERFORM VARYING K FROM K2 BY 1 UNTIL K >= TOK-N
        IF TOK(K) = "align"
            MOVE FUNCTION NUMVAL(TOK(K + 1)) TO ALIGN-N
        END-IF
    END-PERFORM.

*> pass 1: give the global an address
ALLOCATE-GLOBAL.
    PERFORM PARSE-GLOBAL
    IF G-SKIP = "Y"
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
    IF GLOBAL-BRK > 2097152
        MOVE "globals exceed 2 MB of CC-MEM" TO FATAL-MSG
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
    MOVE TOK(1) TO LK-NAME
    PERFORM FIND-GLOBAL
    MOVE LK-VAL TO G-ADDR
    MOVE "I" TO EMIT-TO
    MOVE 1 TO WK-N
    MOVE G-TY TO WK-TY(1)
    MOVE G-INIT TO WK-INIT(1)
    MOVE G-ADDR TO WK-ADDR(1)
    PERFORM UNTIL WK-N = 0
        MOVE WK-TY(WK-N) TO WK-TY1
        MOVE WK-INIT(WK-N) TO WK-INIT1
        MOVE WK-ADDR(WK-N) TO WK-ADDR1
        SUBTRACT 1 FROM WK-N
        PERFORM INIT-ONE
    END-PERFORM
    MOVE "B" TO EMIT-TO.

*> Initialize one (type, constant, address) popped off the work stack.
INIT-ONE.
    EVALUATE TRUE
        WHEN WK-INIT1 = "zeroinitializer" OR WK-INIT1 = "undef"
          OR WK-INIT1 = "poison"
            *> CC-MEM starts as LOW-VALUES: nothing to do
            CONTINUE
        WHEN WK-INIT1(1:2) = 'c"'
            MOVE WK-INIT1 TO G-INIT
            MOVE WK-ADDR1 TO G-OFF
            PERFORM INIT-CSTRING
        WHEN WK-TY1(1:1) = "["
            PERFORM INIT-ARRAY-VALUE
        WHEN WK-TY1(1:1) = "%" OR WK-TY1(1:1) = "{" OR WK-TY1(1:2) = "<{"
            PERFORM INIT-STRUCT-VALUE
        WHEN OTHER
            MOVE WK-TY1 TO TS-TY
            PERFORM TYPE-SIZE
            MOVE WK-ADDR1 TO G-OFF
            MOVE WK-TY1 TO FCTX
            MOVE WK-INIT1 TO OPND
            PERFORM INIT-SCALAR
    END-EVALUATE.

*> [T a, T b, ...]. Scalars are stored now, aggregates pushed. All sizes
*> are computed BEFORE SPLIT-ARGS, because sizing an anonymous struct
*> registers it, and registering one runs SPLIT-ARGS.
INIT-ARRAY-VALUE.
    MOVE WK-TY1 TO TS-TY
    PERFORM ARRAY-ELEM
    MOVE TS-ELEM TO WK-ETY
    MOVE WK-ETY TO TS-TY
    PERFORM TYPE-SIZE
    MOVE TS-SIZE TO WK-ESIZE
    PERFORM STRIP-AGGREGATE
    PERFORM SPLIT-ARGS
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        PERFORM PIECE-REST
        COMPUTE WK-FADDR = WK-ADDR1 + (SJ - 1) * WK-ESIZE
        MOVE WK-ETY TO TY
        PERFORM INIT-FIELD
    END-PERFORM.

*> { T a, T b } / <{ ... }> against the struct's computed layout.
INIT-STRUCT-VALUE.
    MOVE WK-TY1 TO TS-TY
    PERFORM TYPE-SIZE
    MOVE WK-TY1 TO FS-NAME
    PERFORM FIND-STRUCT
    MOVE FS-IDX TO WK-SIDX
    PERFORM STRIP-AGGREGATE
    PERFORM SPLIT-ARGS
    IF SPLIT-N NOT = ST-NF(WK-SIDX)
        MOVE "struct initializer does not match its type's field count"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        PERFORM PIECE-REST
        COMPUTE WK-FADDR = WK-ADDR1 + ST-FOFF(WK-SIDX, SJ)
        MOVE ST-FTY(WK-SIDX, SJ) TO TY
        PERFORM INIT-FIELD
    END-PERFORM.

*> TY = element/field type, WK-VAL = its constant, WK-FADDR = address.
INIT-FIELD.
    IF TY(1:1) = "[" OR TY(1:1) = "%" OR TY(1:1) = "{" OR TY(1:1) = "<"
        IF WK-N >= 1024
            MOVE "global initializer nested too deeply/widely" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO WK-N
        MOVE TY TO WK-TY(WK-N)
        MOVE WK-VAL TO WK-INIT(WK-N)
        MOVE WK-FADDR TO WK-ADDR(WK-N)
    ELSE
        EVALUATE TY
            WHEN "i1" WHEN "i8"  MOVE 1 TO TS-SIZE
            WHEN "i16"           MOVE 2 TO TS-SIZE
            WHEN "i32" WHEN "ptr" WHEN "float" MOVE 4 TO TS-SIZE
            WHEN "i64" WHEN "double" MOVE 8 TO TS-SIZE
            WHEN OTHER
                MOVE SPACES TO FATAL-MSG
                STRING "unsupported initializer element type: "
                       DELIMITED BY SIZE TY DELIMITED BY SPACE
                       INTO FATAL-MSG
                PERFORM FATAL
        END-EVALUATE
        MOVE WK-FADDR TO G-OFF
        MOVE TY TO FCTX
        MOVE WK-VAL TO OPND
        PERFORM INIT-SCALAR
    END-IF.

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
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(G-INIT TRAILING))
    MOVE SPACES TO HEXBUF
    MOVE 0 TO HEX-LEN HEX-BYTES
    MOVE 3 TO K
    PERFORM UNTIL K >= L
        IF G-INIT(K:1) = "\"
            ADD 1 TO HEX-LEN
            MOVE G-INIT(K + 1:1) TO HEXBUF(HEX-LEN:1)
            ADD 1 TO HEX-LEN
            MOVE G-INIT(K + 2:1) TO HEXBUF(HEX-LEN:1)
            ADD 3 TO K
        ELSE
            COMPUTE BYTE-VAL = FUNCTION ORD(G-INIT(K:1)) - 1
            DIVIDE BYTE-VAL BY 16 GIVING HI-N REMAINDER LO-N
            ADD 1 TO HEX-LEN
            MOVE HEXDIG(HI-N + 1:1) TO HEXBUF(HEX-LEN:1)
            ADD 1 TO HEX-LEN
            MOVE HEXDIG(LO-N + 1:1) TO HEXBUF(HEX-LEN:1)
            ADD 1 TO K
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
    ADD 1 TO PIECE-LEN
    MOVE CHR TO PIECE(PIECE-LEN:1).

PIECE-FLUSH.
    MOVE FUNCTION TRIM(PIECE) TO PIECE
    COMPUTE PIECE-LEN = FUNCTION LENGTH(FUNCTION TRIM(PIECE TRAILING))
    IF PIECE NOT = SPACES
        IF SPLIT-N >= 128
            MOVE "more than 128 comma-separated items in one list"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO SPLIT-N
        MOVE SPACES TO SPLIT-TY(SPLIT-N) SPLIT-VAL(SPLIT-N)
        MOVE PIECE TO SPLIT-FULL(SPLIT-N)
        UNSTRING PIECE DELIMITED BY SPACE INTO SPLIT-TY(SPLIT-N)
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
            MOVE OPND TO LK-NAME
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

*> "1.500000e+00" -> NUM-VAL. LLVM only prints the decimal form when it
*> is exact, so GnuCOBOL's decimal-to-double conversion is safe here.
FLOAT-DEC.
    MOVE FUNCTION UPPER-CASE(OPND) TO FC-STR
    COMPUTE XF64 = FUNCTION NUMVAL-F(FC-STR)
    MOVE XF64B TO XI64B
    IF FC-STR(1:1) = "-" AND XI64 = 0
        *> NUMVAL-F loses the sign of -0.0
        MOVE -9223372036854775808 TO XI64
    END-IF
    COMPUTE FC-U = FUNCTION MOD(XI64, 18446744073709551616)
    PERFORM DOUBLE-BITS-OUT.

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

FIND-LOCAL.
    MOVE "N" TO LK-FOUND
    PERFORM VARYING K2 FROM SYM-GN BY 1 UNTIL K2 >= SYM-N
        IF SYM-NAME(K2 + 1) = LK-NAME
            MOVE "Y" TO LK-FOUND
            MOVE SYM-VAL(K2 + 1) TO LK-VAL
            EXIT PERFORM
        END-IF
    END-PERFORM
    IF LK-FOUND = "N"
        IF SYM-N >= 8192
            MOVE "too many SSA values in one function" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO SYM-N V-COUNT
        MOVE LK-NAME TO SYM-NAME(SYM-N)
        MOVE "V" TO SYM-KIND(SYM-N)
        MOVE V-COUNT TO SYM-VAL(SYM-N)
        MOVE V-COUNT TO LK-VAL
    END-IF.

FIND-GLOBAL.
    MOVE "N" TO LK-FOUND
    PERFORM VARYING K2 FROM 1 BY 1 UNTIL K2 > SYM-GN
        IF SYM-NAME(K2) = LK-NAME
            MOVE "Y" TO LK-FOUND
            MOVE SYM-VAL(K2) TO LK-VAL
            EXIT PERFORM
        END-IF
    END-PERFORM.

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
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported integer type: " DELIMITED BY SIZE
                   TY DELIMITED BY SPACE INTO FATAL-MSG
            PERFORM FATAL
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
        IF S2-N >= 128
            MOVE "more than 128 fields in one struct type" TO FATAL-MSG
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
            WHEN CG-CUR(1:1) = "["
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
    IF EMIT-TO = "I"
        IF INIT-N >= 20000
            MOVE "too many global initializer lines" TO FATAL-MSG
            PERFORM FATAL
        END-IF
        ADD 1 TO INIT-N
        MOVE E-LINE TO INIT-LINE(INIT-N)
    ELSE
        IF BODY-N >= 40000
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
    MOVE "PROGRAM-ID. COBOLC-START." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "DATA DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "WORKING-STORAGE SECTION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE 'COPY "cobolc-abi.cpy".' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "PROCEDURE DIVISION." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE LOW-VALUES TO CC-MEM" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE 4194304 TO CC-SP" TO E-LINE
    PERFORM WRITE-OUT
    MOVE '    CALL "cobolc_init_globals"' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE 0 TO CC-ARG(1) CC-ARG(2)" TO E-LINE
    PERFORM WRITE-OUT
    MOVE '    CALL "c_main"' TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    MOVE CC-RET TO RETURN-CODE" TO E-LINE
    PERFORM WRITE-OUT
    MOVE "    STOP RUN." TO E-LINE
    PERFORM WRITE-OUT
    MOVE "END PROGRAM COBOLC-START." TO E-LINE
    PERFORM WRITE-OUT.

WRITE-INIT-PROGRAM.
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
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > INIT-N
        MOVE INIT-LINE(K) TO E-LINE
        PERFORM WRITE-OUT
    END-PERFORM
    *> malloc's heap starts after the globals, 16-byte aligned
    COMPUTE NUM-VAL = GLOBAL-BRK + 16 - FUNCTION MOD(GLOBAL-BRK, 16)
    PERFORM ED-NUM
    MOVE SPACES TO E-LINE
    STRING "    MOVE " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
           " TO CC-BRK." DELIMITED BY SIZE INTO E-LINE
    PERFORM WRITE-OUT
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
            MOVE FN-T-NAME(FF-I) TO CALLEE
            INSPECT CALLEE REPLACING ALL "." BY "_"
            MOVE SPACES TO E-LINE
            STRING "        WHEN " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
                   ' CALL "c_' DELIMITED BY SIZE CALLEE DELIMITED BY SPACE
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
