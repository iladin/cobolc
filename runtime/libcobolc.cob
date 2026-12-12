>>SOURCE FORMAT IS FREE
*> =====================================================================
*> libcobolc -- the C standard library, abridged, in COBOL.
*>
*> This is the STAND-IN libc, used when a program is built without
*> wasi-libc. With wasi-libc (bin/c2cob --wasi) the real musl printf etc.
*> are compiled from C instead, and this file is not linked at all.
*>
*> Every routine here speaks the cobolc ABI (cobolc-abi.cpy): arguments
*> arrive in CC-ARG(1..n), the result leaves in CC-RET, pointers are
*> offsets into CC-MEM. External names are "c_<name>" so generated code
*> can CALL "c_printf" and land here.
*>
*> Contents:  putchar puts printf getchar exit abort strlen strcmp
*>            memcpy memmove memset malloc calloc realloc free
*>
*> printf is a hand-rolled subset: %d %i %u %x %X %c %s %p %f %e %g %%
*> (and %F %E %G), with the flags - 0 + space #, a width, a .precision
*> (for the floats), and l/ll/h/z length modifiers, and L: long double. The floats are exact
*> for every double (softfloat.cob's FIX/SCI/GEN, a decimal bignum). The
*> ROADMAP's "real" printf comes from compiling wasi-libc through cobolc.
*> =====================================================================

*> The libc-named versions just forward.
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-C-MEMCPY AS "c_memcpy".
PROCEDURE DIVISION.
    CALL "cobolc_memmove"
    GOBACK.
END PROGRAM RT-C-MEMCPY.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-C-MEMMOVE AS "c_memmove".
PROCEDURE DIVISION.
    CALL "cobolc_memmove"
    GOBACK.
END PROGRAM RT-C-MEMMOVE.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-C-MEMSET AS "c_memset".
PROCEDURE DIVISION.
    CALL "cobolc_memset"
    GOBACK.
END PROGRAM RT-C-MEMSET.

*> ---------------------------------------------------------------------
*> stdio
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-PUTCHAR AS "c_putchar".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 BV       USAGE BINARY-LONG SIGNED.
01 OUT-CH   PIC X.
PROCEDURE DIVISION.
    COMPUTE BV = FUNCTION MOD(CC-ARG(1), 256)
    MOVE FUNCTION CHAR(BV + 1) TO OUT-CH
    DISPLAY OUT-CH WITH NO ADVANCING
    MOVE BV TO CC-RET
    GOBACK.
END PROGRAM RT-PUTCHAR.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-PUTS AS "c_puts".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 PTR      USAGE BINARY-DOUBLE SIGNED.
01 N        USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO PTR
    MOVE 0 TO N
    PERFORM UNTIL CC-MEM(PTR + N + 1:1) = LOW-VALUE
        ADD 1 TO N
    END-PERFORM
    IF N > 0
        DISPLAY CC-MEM(PTR + 1:N)
    ELSE
        DISPLAY X"0A" WITH NO ADVANCING
    END-IF
    MOVE 1 TO CC-RET
    GOBACK.
END PROGRAM RT-PUTS.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-PRINTF AS "c_printf".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 FP        USAGE BINARY-DOUBLE SIGNED.
01 AI        USAGE BINARY-LONG SIGNED.
01 CNT       USAGE BINARY-DOUBLE SIGNED.
01 FC        PIC X.
01 FB        USAGE BINARY-LONG SIGNED.
01 OUT-CH    PIC X.
01 SIGN-CH   PIC X.
01 F-LEFT    PIC X.
01 F-ZERO    PIC X.
01 F-WIDTH   USAGE BINARY-LONG SIGNED.
01 F-LONGS   USAGE BINARY-LONG SIGNED.
01 F-LD      PIC X.
01 F-NEG     PIC X.
01 F-PLUS    PIC X.
01 F-SPACE   PIC X.
01 F-ALT     PIC X.
01 F-SIGNED  PIC X.
01 NV        PIC S9(38) COMP-3.
01 DIGIT     USAGE BINARY-LONG SIGNED.
01 BASE      USAGE BINARY-LONG SIGNED.
01 UPPER     PIC X.
01 TXT       PIC X(512).
01 F-PREC    USAGE BINARY-LONG SIGNED.
01 TXT-LEN   USAGE BINARY-LONG SIGNED.
01 SP-PTR    USAGE BINARY-DOUBLE SIGNED.
01 PAD-N     USAGE BINARY-LONG SIGNED.
01 I         USAGE BINARY-LONG SIGNED.
01 DIGITS-LC PIC X(16) VALUE "0123456789abcdef".
01 DIGITS-UC PIC X(16) VALUE "0123456789ABCDEF".
01 IS-STR    PIC X.
01 STR-LEN   USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO FP
    MOVE 2 TO AI
    MOVE 0 TO CNT
    PERFORM UNTIL CC-MEM(FP + 1:1) = LOW-VALUE
        MOVE CC-MEM(FP + 1:1) TO FC
        ADD 1 TO FP
        IF FC NOT = "%"
            MOVE FC TO OUT-CH
            PERFORM PUT-CH
        ELSE
            PERFORM DO-SPEC
        END-IF
    END-PERFORM
    MOVE CNT TO CC-RET
    GOBACK.

DO-SPEC.
    MOVE "N" TO F-LEFT F-ZERO F-NEG IS-STR UPPER F-PLUS F-SPACE F-ALT F-SIGNED
    MOVE 0 TO F-WIDTH F-LONGS
    MOVE "N" TO F-LD
    PERFORM UNTIL CC-MEM(FP + 1:1) NOT = "-" AND CC-MEM(FP + 1:1) NOT = "0"
              AND CC-MEM(FP + 1:1) NOT = "+" AND CC-MEM(FP + 1:1) NOT = " "
              AND CC-MEM(FP + 1:1) NOT = "#"
        EVALUATE CC-MEM(FP + 1:1)
            WHEN "-" MOVE "Y" TO F-LEFT
            WHEN "0" MOVE "Y" TO F-ZERO
            WHEN "+" MOVE "Y" TO F-PLUS
            WHEN " " MOVE "Y" TO F-SPACE
            WHEN OTHER MOVE "Y" TO F-ALT
        END-EVALUATE
        ADD 1 TO FP
    END-PERFORM
    PERFORM UNTIL CC-MEM(FP + 1:1) < "0" OR CC-MEM(FP + 1:1) > "9"
        COMPUTE F-WIDTH = F-WIDTH * 10
                        + FUNCTION ORD(CC-MEM(FP + 1:1)) - FUNCTION ORD("0")
        ADD 1 TO FP
    END-PERFORM
    MOVE -1 TO F-PREC
    IF CC-MEM(FP + 1:1) = "."
        ADD 1 TO FP
        MOVE 0 TO F-PREC
        PERFORM UNTIL CC-MEM(FP + 1:1) < "0" OR CC-MEM(FP + 1:1) > "9"
            COMPUTE F-PREC = F-PREC * 10
                + FUNCTION ORD(CC-MEM(FP + 1:1)) - FUNCTION ORD("0")
            ADD 1 TO FP
        END-PERFORM
    END-IF
    PERFORM UNTIL CC-MEM(FP + 1:1) NOT = "l" AND CC-MEM(FP + 1:1) NOT = "h"
              AND CC-MEM(FP + 1:1) NOT = "z" AND CC-MEM(FP + 1:1) NOT = "j"
              AND CC-MEM(FP + 1:1) NOT = "t" AND CC-MEM(FP + 1:1) NOT = "L"
        IF CC-MEM(FP + 1:1) = "l" ADD 1 TO F-LONGS END-IF
        IF CC-MEM(FP + 1:1) = "L" MOVE "Y" TO F-LD END-IF
        ADD 1 TO FP
    END-PERFORM
    MOVE CC-MEM(FP + 1:1) TO FC
    ADD 1 TO FP
    MOVE SPACES TO TXT
    MOVE 0 TO TXT-LEN
    EVALUATE FC
        WHEN "d" WHEN "i"
            MOVE "Y" TO F-SIGNED
            MOVE CC-ARG(AI) TO NV
            ADD 1 TO AI
            IF NV < 0
                MOVE "Y" TO F-NEG
                COMPUTE NV = 0 - NV
            END-IF
            MOVE 10 TO BASE
            PERFORM NUM-TO-TXT
        WHEN "u"
            PERFORM GET-UNSIGNED
            MOVE 10 TO BASE
            PERFORM NUM-TO-TXT
        WHEN "x"
            PERFORM GET-UNSIGNED
            MOVE 16 TO BASE
            PERFORM NUM-TO-TXT
        WHEN "X"
            PERFORM GET-UNSIGNED
            MOVE 16 TO BASE
            MOVE "Y" TO UPPER
            PERFORM NUM-TO-TXT
        WHEN "p"
            PERFORM GET-UNSIGNED
            MOVE 16 TO BASE
            PERFORM NUM-TO-TXT
            MOVE FUNCTION CONCATENATE("0x", TXT(1:TXT-LEN)) TO TXT
            ADD 2 TO TXT-LEN
        WHEN "f" WHEN "F" WHEN "e" WHEN "E" WHEN "g" WHEN "G"
            *> exact decimal expansion, courtesy of softfloat.cob
            EVALUATE FC
                WHEN "f" WHEN "F" MOVE "FIX" TO FOP-OP
                WHEN "e" WHEN "E" MOVE "SCI" TO FOP-OP
                WHEN OTHER MOVE "GEN" TO FOP-OP
            END-EVALUATE
            MOVE SPACES TO FOP-PRED
            IF F-ALT = "Y"
                MOVE "#" TO FOP-PRED(1:1)
            END-IF
            IF FC = "F" OR FC = "E" OR FC = "G"
                MOVE "U" TO FOP-PRED(2:1)
            END-IF
            IF F-LD = "Y"
                *> long double: 16 bytes in the huge-argument register
                MOVE CC-HARG(AI)(1:16) TO FOP-AQ
                MOVE 128 TO FOP-W
            ELSE
                MOVE CC-ARG(AI) TO FOP-A
                MOVE 64 TO FOP-W
            END-IF
            ADD 1 TO AI
            MOVE F-PREC TO FOP-W2
            CALL "cobolc_fop" USING FOP-BLOCK
            MOVE FOP-TXT TO TXT
            MOVE FOP-TLEN TO TXT-LEN
            MOVE "Y" TO F-SIGNED
            IF FUNCTION MOD(FOP-R, 2) = 1
                MOVE "Y" TO F-NEG
            END-IF
            IF FOP-R >= 2
                *> inf and nan pad with spaces, never zeros
                MOVE "N" TO F-ZERO
            END-IF
        WHEN "c"
            COMPUTE DIGIT = FUNCTION MOD(CC-ARG(AI), 256)
            ADD 1 TO AI
            MOVE FUNCTION CHAR(DIGIT + 1) TO TXT(1:1)
            MOVE 1 TO TXT-LEN
        WHEN "s"
            MOVE CC-ARG(AI) TO SP-PTR
            ADD 1 TO AI
            MOVE "Y" TO IS-STR
            MOVE 0 TO STR-LEN
            *> "%.5s" reads at most 5 bytes: the string needn't end in a NUL
            PERFORM UNTIL (F-PREC >= 0 AND STR-LEN >= F-PREC)
                       OR CC-MEM(SP-PTR + STR-LEN + 1:1) = LOW-VALUE
                ADD 1 TO STR-LEN
            END-PERFORM
        WHEN "%"
            MOVE "%" TO TXT(1:1)
            MOVE 1 TO TXT-LEN
        WHEN OTHER
            *> unknown conversion: print it verbatim, like a shrug
            MOVE "%" TO TXT(1:1)
            MOVE FC TO TXT(2:1)
            MOVE 2 TO TXT-LEN
    END-EVALUATE
    PERFORM EMIT-FIELD.

GET-UNSIGNED.
    MOVE CC-ARG(AI) TO NV
    ADD 1 TO AI
    IF F-LONGS >= 2
        COMPUTE NV = FUNCTION MOD(NV, 18446744073709551616)
    ELSE
        COMPUTE NV = FUNCTION MOD(NV, 4294967296)
    END-IF.

*> NV (>= 0) in BASE -> TXT/TXT-LEN
NUM-TO-TXT.
    MOVE 64 TO I
    PERFORM UNTIL NV = 0 AND I < 64
        COMPUTE DIGIT = FUNCTION MOD(NV, BASE)
        COMPUTE NV = (NV - DIGIT) / BASE
        IF UPPER = "Y"
            MOVE DIGITS-UC(DIGIT + 1:1) TO TXT(I:1)
        ELSE
            MOVE DIGITS-LC(DIGIT + 1:1) TO TXT(I:1)
        END-IF
        SUBTRACT 1 FROM I
    END-PERFORM
    COMPUTE TXT-LEN = 64 - I
    MOVE TXT(I + 1:TXT-LEN) TO TXT.

EMIT-FIELD.
    MOVE LOW-VALUE TO SIGN-CH
    IF F-NEG = "Y"
        MOVE "-" TO SIGN-CH
    ELSE IF F-SIGNED = "Y" AND F-PLUS = "Y"
        MOVE "+" TO SIGN-CH
    ELSE IF F-SIGNED = "Y" AND F-SPACE = "Y"
        MOVE " " TO SIGN-CH
    END-IF END-IF END-IF
    IF IS-STR = "Y"
        COMPUTE PAD-N = F-WIDTH - STR-LEN
    ELSE
        COMPUTE PAD-N = F-WIDTH - TXT-LEN
        IF SIGN-CH NOT = LOW-VALUE
            SUBTRACT 1 FROM PAD-N
        END-IF
    END-IF
    IF F-LEFT = "N" AND F-ZERO = "N"
        PERFORM PAD-SPACES
    END-IF
    IF SIGN-CH NOT = LOW-VALUE
        MOVE SIGN-CH TO OUT-CH
        PERFORM PUT-CH
    END-IF
    IF F-LEFT = "N" AND F-ZERO = "Y"
        MOVE "0" TO OUT-CH
        PERFORM PAD-N TIMES
            PERFORM PUT-CH
        END-PERFORM
    END-IF
    IF IS-STR = "Y"
        PERFORM VARYING I FROM 1 BY 1 UNTIL I > STR-LEN
            MOVE CC-MEM(SP-PTR + I:1) TO OUT-CH
            PERFORM PUT-CH
        END-PERFORM
    ELSE
        PERFORM VARYING I FROM 1 BY 1 UNTIL I > TXT-LEN
            MOVE TXT(I:1) TO OUT-CH
            PERFORM PUT-CH
        END-PERFORM
    END-IF
    IF F-LEFT = "Y"
        PERFORM PAD-SPACES
    END-IF.

PAD-SPACES.
    MOVE SPACE TO OUT-CH
    PERFORM PAD-N TIMES
        PERFORM PUT-CH
    END-PERFORM.

PUT-CH.
    DISPLAY OUT-CH WITH NO ADVANCING
    ADD 1 TO CNT.
END PROGRAM RT-PRINTF.

*> ---------------------------------------------------------------------
*> getchar: one byte of stdin, or -1 (EOF) from then on. ACCEPT is line-
*> oriented and eats newlines, so stdin is a record-sequential file of
*> one-byte records on /dev/stdin, as in wasi.cob: byte-exact, pipes ok.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-GETCHAR AS "c_getchar".
ENVIRONMENT DIVISION.
INPUT-OUTPUT SECTION.
FILE-CONTROL.
    SELECT STDIN-F ASSIGN TO DYNAMIC STDIN-PATH
        ORGANIZATION IS SEQUENTIAL
        FILE STATUS IS STDIN-ST.
DATA DIVISION.
FILE SECTION.
FD STDIN-F.
01 STDIN-BYTE PIC X.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 STDIN-PATH PIC X(16) VALUE "/dev/stdin".
01 STDIN-ST   PIC XX.
01 STDIN-STATE PIC X VALUE "C".
   88 STDIN-CLOSED VALUE "C".
   88 STDIN-OPEN   VALUE "O".
   88 STDIN-EOF    VALUE "E".
PROCEDURE DIVISION.
    MOVE -1 TO CC-RET
    IF STDIN-CLOSED
        OPEN INPUT STDIN-F
        IF STDIN-ST NOT = "00"
            SET STDIN-EOF TO TRUE
        ELSE
            SET STDIN-OPEN TO TRUE
        END-IF
    END-IF
    IF STDIN-OPEN
        READ STDIN-F
            AT END
                CLOSE STDIN-F
                SET STDIN-EOF TO TRUE
            NOT AT END
                COMPUTE CC-RET = FUNCTION ORD(STDIN-BYTE) - 1
        END-READ
    END-IF
    GOBACK.
END PROGRAM RT-GETCHAR.

*> ---------------------------------------------------------------------
*> process control
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-EXIT AS "c_exit".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO RETURN-CODE
    STOP RUN.
END PROGRAM RT-EXIT.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-ABORT AS "c_abort".
PROCEDURE DIVISION.
    DISPLAY "abort() called. The COBOL is disappointed." UPON SYSERR
    MOVE 134 TO RETURN-CODE
    STOP RUN.
END PROGRAM RT-ABORT.

*> ---------------------------------------------------------------------
*> strings
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-STRLEN AS "c_strlen".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 PTR      USAGE BINARY-DOUBLE SIGNED.
01 N        USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO PTR
    MOVE 0 TO N
    PERFORM UNTIL CC-MEM(PTR + N + 1:1) = LOW-VALUE
        ADD 1 TO N
    END-PERFORM
    MOVE N TO CC-RET
    GOBACK.
END PROGRAM RT-STRLEN.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-STRCMP AS "c_strcmp".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 P1       USAGE BINARY-DOUBLE SIGNED.
01 P2       USAGE BINARY-DOUBLE SIGNED.
01 B1       USAGE BINARY-LONG SIGNED.
01 B2       USAGE BINARY-LONG SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO P1
    MOVE CC-ARG(2) TO P2
    PERFORM FOREVER
        COMPUTE B1 = FUNCTION ORD(CC-MEM(P1 + 1:1)) - 1
        COMPUTE B2 = FUNCTION ORD(CC-MEM(P2 + 1:1)) - 1
        IF B1 NOT = B2 OR B1 = 0
            EXIT PERFORM
        END-IF
        ADD 1 TO P1 P2
    END-PERFORM
    COMPUTE CC-RET = B1 - B2
    GOBACK.
END PROGRAM RT-STRCMP.

*> ---------------------------------------------------------------------
*> malloc: a bump allocator from CC-BRK up toward the stack.
*> Each block has an 8-byte size header just below the pointer.
*> free() is a no-op. It is a garbage collector in the sense that it
*> is all garbage.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-MALLOC AS "c_malloc".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 N        USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO N
    IF N < 0
        MOVE 0 TO CC-RET
        GOBACK
    END-IF
    COMPUTE N = N + 15 - FUNCTION MOD(N + 15, 16)
    IF CC-BRK + 16 + N > CC-SP - 65536
        MOVE 0 TO CC-RET
        GOBACK
    END-IF
    *> header: requested size, as an i64
    MOVE CC-ARG(1) TO T64
    MOVE T64B TO CC-MEM(CC-BRK + 8 + 1:8)
    COMPUTE CC-RET = CC-BRK + 16
    COMPUTE CC-BRK = CC-BRK + 16 + N
    GOBACK.
END PROGRAM RT-MALLOC.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-CALLOC AS "c_calloc".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 N        USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    COMPUTE N = CC-ARG(1) * CC-ARG(2)
    MOVE N TO CC-ARG(1)
    CALL "c_malloc"
    IF CC-RET NOT = 0 AND N > 0
        MOVE LOW-VALUES TO CC-MEM(CC-RET + 1:N)
    END-IF
    GOBACK.
END PROGRAM RT-CALLOC.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-REALLOC AS "c_realloc".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 OLD      USAGE BINARY-DOUBLE SIGNED.
01 OLD-N    USAGE BINARY-DOUBLE SIGNED.
01 NEW-N    USAGE BINARY-DOUBLE SIGNED.
01 NEWP     USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO OLD
    MOVE CC-ARG(2) TO NEW-N
    MOVE NEW-N TO CC-ARG(1)
    CALL "c_malloc"
    MOVE CC-RET TO NEWP
    IF OLD NOT = 0 AND NEWP NOT = 0
        MOVE CC-MEM(OLD - 8 + 1:8) TO T64B
        MOVE T64 TO OLD-N
        IF OLD-N > NEW-N
            MOVE NEW-N TO OLD-N
        END-IF
        IF OLD-N > 0
            MOVE CC-MEM(OLD + 1:OLD-N) TO CC-MEM(NEWP + 1:OLD-N)
        END-IF
    END-IF
    MOVE NEWP TO CC-RET
    GOBACK.
END PROGRAM RT-REALLOC.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-FREE AS "c_free".
PROCEDURE DIVISION.
    GOBACK.
END PROGRAM RT-FREE.
