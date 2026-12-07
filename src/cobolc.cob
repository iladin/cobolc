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
   05 SPLIT-VAL          PIC X(256) OCCURS 32.
   05 SPLIT-TY           PIC X(256) OCCURS 32.
01 SPLIT-N               BINARY-LONG.
01 SJ                    BINARY-LONG.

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
    CLOSE IR-FILE COB-FILE
    MOVE 0 TO RETURN-CODE
    STOP RUN.

*> =====================================================================
*> Line dispatch
*> =====================================================================
PROCESS-LINE.
    MOVE 4096 TO LN-LEN
    PERFORM UNTIL LN-LEN = 0
        IF LN(LN-LEN:1) NOT = SPACE
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM LN-LEN
    END-PERFORM
    IF LN-LEN = 0
        EXIT PARAGRAPH
    END-IF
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
            PERFORM DEFINE-GLOBAL
        WHEN IN-FUNC = "Y" AND LN(1:1) NOT = SPACE
            PERFORM DEFINE-LABEL
        WHEN IN-FUNC = "Y"
            PERFORM TRANSLATE-INSTR
        WHEN OTHER
            CONTINUE
    END-EVALUATE.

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
            MOVE "defining a variadic function: needs va_arg (ROADMAP)"
                TO FATAL-MSG
            PERFORM FATAL
        END-IF
        MOVE SPLIT-VAL(SJ) TO OPND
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
        WHEN "fcmp" WHEN "fneg" WHEN "sitofp" WHEN "uitofp"
        WHEN "fptosi" WHEN "fptoui" WHEN "fpext" WHEN "fptrunc"
            MOVE "floating point is not supported yet (ROADMAP: floats)"
                TO FATAL-MSG
            PERFORM FATAL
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
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE OPE TO X1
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
    MOVE A(1) TO TS-TY
    PERFORM TYPE-SIZE
    PERFORM SET-PUN-REGS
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
DO-GEP.
    MOVE A(3) TO OPND
    PERFORM RESOLVE-OPERAND
    MOVE SPACES TO EXPR
    MOVE 1 TO EXPR-PTR
    STRING OPE DELIMITED BY SPACE INTO EXPR WITH POINTER EXPR-PTR
    MOVE A(1) TO CUR-TY
    PERFORM VARYING K FROM 5 BY 2 UNTIL K > AN
        IF K > 5
            *> step into the aggregate: only arrays for now
            IF CUR-TY(1:1) NOT = "["
                MOVE "getelementptr into a struct (ROADMAP: structs)"
                    TO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE CUR-TY TO TS-TY
            PERFORM ARRAY-ELEM
            MOVE TS-ELEM TO CUR-TY
        END-IF
        MOVE CUR-TY TO TS-TY
        PERFORM TYPE-SIZE
        MOVE A(K) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE TS-SIZE TO NUM-VAL
        PERFORM ED-NUM
        STRING " + (" DELIMITED BY SIZE OPE DELIMITED BY SPACE
               " * " DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")" DELIMITED BY SIZE INTO EXPR WITH POINTER EXPR-PTR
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
    IF A(K2)(1:1) = "%"
        MOVE "indirect call / function pointer (ROADMAP: milestone 5)"
            TO FATAL-MSG
        PERFORM FATAL
    END-IF
    MOVE A(K2) TO FN-SIG
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(FN-SIG TRAILING))
    MOVE 0 TO PP
    INSPECT FN-SIG TALLYING PP FOR CHARACTERS BEFORE INITIAL "("
    MOVE SPACES TO CALLEE
    MOVE FN-SIG(2:PP - 1) TO CALLEE
    MOVE SPACES TO PARGS
    COMPUTE PARGS-LEN = L - PP - 2
    IF PARGS-LEN > 0
        MOVE FN-SIG(PP + 2:PARGS-LEN) TO PARGS
    END-IF
    PERFORM SPLIT-ARGS
    IF CALLEE(1:5) = "llvm."
        PERFORM DO-INTRINSIC
        EXIT PARAGRAPH
    END-IF
    INSPECT CALLEE REPLACING ALL "." BY "_"
    PERFORM EMIT-ARG-MOVES
    MOVE SPACES TO E-LINE
    STRING '    CALL "c_' DELIMITED BY SIZE CALLEE DELIMITED BY SPACE
           '".' DELIMITED BY SIZE INTO E-LINE
    PERFORM EMIT
    PERFORM EMIT-RET-MOVE.

EMIT-ARG-MOVES.
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        MOVE SPLIT-VAL(SJ) TO OPND
        PERFORM RESOLVE-OPERAND
        MOVE SJ TO NUM-VAL
        PERFORM ED-NUM
        MOVE SPACES TO E-LINE
        STRING "    MOVE " DELIMITED BY SIZE OPX DELIMITED BY SPACE
               " TO CC-ARG(" DELIMITED BY SIZE NUM-TXT DELIMITED BY SPACE
               ")." DELIMITED BY SIZE INTO E-LINE
        PERFORM EMIT
    END-PERFORM.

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
DEFINE-GLOBAL.
    *> wasm32 emits "@__main_void = hidden alias ..." for main(void)
    PERFORM VARYING K FROM 3 BY 1 UNTIL K > TOK-N
        IF TOK(K) = "alias" OR TOK(K) = "ifunc"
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
    END-PERFORM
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
    MOVE G-ADDR TO SYM-VAL(SYM-N)
    MOVE "I" TO EMIT-TO
    EVALUATE TRUE
        WHEN G-INIT = "zeroinitializer"
            CONTINUE
        WHEN G-INIT(1:2) = 'c"'
            PERFORM INIT-CSTRING
        WHEN G-INIT(1:1) = "["
            PERFORM INIT-ARRAY
        WHEN OTHER
            MOVE G-ADDR TO G-OFF
            MOVE G-INIT TO OPND
            PERFORM INIT-SCALAR
    END-EVALUATE
    MOVE "B" TO EMIT-TO.

*> store OPND (a constant) at G-OFF; TS-SIZE gives the width
INIT-SCALAR.
    PERFORM RESOLVE-OPERAND
    PERFORM SET-PUN-REGS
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

*> [i32 1, i32 2, ptr @x]  (one level of scalars)
INIT-ARRAY.
    MOVE G-TY TO TS-TY
    PERFORM ARRAY-ELEM
    MOVE TS-ELEM TO TS-TY
    PERFORM TYPE-SIZE
    MOVE TS-SIZE TO G-ELEM-SIZE
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(G-INIT TRAILING))
    MOVE SPACES TO PARGS
    MOVE G-INIT(2:L - 2) TO PARGS
    COMPUTE PARGS-LEN = L - 2
    PERFORM SPLIT-ARGS
    MOVE G-ADDR TO G-OFF
    PERFORM VARYING SJ FROM 1 BY 1 UNTIL SJ > SPLIT-N
        MOVE SPLIT-VAL(SJ) TO OPND
        MOVE G-ELEM-SIZE TO TS-SIZE
        PERFORM INIT-SCALAR
        ADD G-ELEM-SIZE TO G-OFF
    END-PERFORM.

*> c"Hello\0A\00" -> MOVE X"48656C6C6F0A00" TO CC-MEM(addr:n), in chunks
INIT-CSTRING.
    COMPUTE L = FUNCTION LENGTH(FUNCTION TRIM(G-INIT TRAILING))
    MOVE G-ADDR TO G-OFF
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
    MOVE SPACES TO PIECE
    IF PARGS-LEN <= 0
        EXIT PARAGRAPH
    END-IF
    PERFORM VARYING CI FROM 1 BY 1 UNTIL CI > PARGS-LEN
        MOVE PARGS(CI:1) TO CHR
        EVALUATE TRUE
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
    IF PIECE NOT = SPACES AND SPLIT-N < 32
        ADD 1 TO SPLIT-N
        MOVE SPACES TO SPLIT-TY(SPLIT-N) SPLIT-VAL(SPLIT-N)
        UNSTRING PIECE DELIMITED BY SPACE INTO SPLIT-TY(SPLIT-N)
        MOVE 0 TO K
        INSPECT FUNCTION REVERSE(PIECE(1:PIECE-LEN))
            TALLYING K FOR CHARACTERS BEFORE INITIAL SPACE
        MOVE PIECE(PIECE-LEN - K + 1:K) TO SPLIT-VAL(SPLIT-N)
    END-IF
    MOVE SPACES TO PIECE
    MOVE 0 TO PIECE-LEN.

*> OPND -> OPX (usable in MOVE) and OPE (usable inside an expression)
RESOLVE-OPERAND.
    MOVE SPACES TO OPX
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
                MOVE SPACES TO FATAL-MSG
                STRING "address of " DELIMITED BY SIZE
                       OPND DELIMITED BY SPACE
                       " (a function pointer, or a forward global ref):"
                       DELIMITED BY SIZE
                       " ROADMAP milestone 5" DELIMITED BY SIZE
                       INTO FATAL-MSG
                PERFORM FATAL
            END-IF
            MOVE LK-VAL TO NUM-VAL
            PERFORM ED-NUM
            MOVE NUM-TXT TO OPX
        WHEN OPND = "true"
            MOVE "1" TO OPX
        WHEN OPND = "false" OR OPND = "null" OR OPND = "undef"
          OR OPND = "poison" OR OPND = "zeroinitializer"
            MOVE "0" TO OPX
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

*> TS-TY -> TS-SIZE in bytes. Arrays of scalars (nested ok), no structs.
TYPE-SIZE.
    MOVE 1 TO TS-MULT
    PERFORM UNTIL TS-TY(1:1) NOT = "["
        PERFORM ARRAY-ELEM
        MULTIPLY TS-N BY TS-MULT
        MOVE TS-ELEM TO TS-TY
    END-PERFORM
    EVALUATE TS-TY
        WHEN "i1" WHEN "i8"
            MOVE 1 TO TS-SIZE
        WHEN "i16"
            MOVE 2 TO TS-SIZE
        WHEN "i32" WHEN "ptr" WHEN "float"
            MOVE 4 TO TS-SIZE
        WHEN "i64" WHEN "double"
            MOVE 8 TO TS-SIZE
        WHEN OTHER
            MOVE SPACES TO FATAL-MSG
            STRING "unsupported type (structs are on the ROADMAP): "
                   DELIMITED BY SIZE TS-TY DELIMITED BY SPACE
                   INTO FATAL-MSG
            PERFORM FATAL
    END-EVALUATE
    MULTIPLY TS-MULT BY TS-SIZE.

*> TS-TY "[10 x [3 x i32]]" -> TS-N 10, TS-ELEM "[3 x i32]"
ARRAY-ELEM.
    MOVE 0 TO TS-K
    INSPECT TS-TY TALLYING TS-K FOR CHARACTERS BEFORE INITIAL " x "
    COMPUTE TS-L = FUNCTION LENGTH(FUNCTION TRIM(TS-TY TRAILING))
    MOVE FUNCTION NUMVAL(TS-TY(2:TS-K - 1)) TO TS-N
    MOVE SPACES TO TS-ELEM
    MOVE TS-TY(TS-K + 4:TS-L - TS-K - 4) TO TS-ELEM.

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

FATAL.
    MOVE LINE-NO TO LINE-NO-ED
    DISPLAY "cobolc: line " FUNCTION TRIM(LINE-NO-ED) ": "
        FUNCTION TRIM(FATAL-MSG) UPON SYSERR
    DISPLAY "    " FUNCTION TRIM(LN) UPON SYSERR
    CLOSE IR-FILE COB-FILE
    MOVE 1 TO RETURN-CODE
    STOP RUN.
