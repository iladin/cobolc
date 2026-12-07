>>SOURCE FORMAT IS FREE
*> =====================================================================
*> libcobolc -- the C standard library, abridged, in COBOL.
*>
*> Every routine here speaks the cobolc ABI (cobolc-abi.cpy): arguments
*> arrive in CC-ARG(1..n), the result leaves in CC-RET, pointers are
*> offsets into CC-MEM. External names are "c_<name>" so generated code
*> can CALL "c_printf" and land here.
*>
*> Contents:  cobolc_bitop  cobolc_memmove  cobolc_memset
*>            putchar puts printf exit abort strlen strcmp
*>            memcpy memmove memset malloc calloc realloc free
*>
*> printf is a hand-rolled subset: %d %i %u %x %X %c %s %p %f %%, with
*> flags '-' and '0', a width, a .precision (for %f), and l/ll/h/z
*> length modifiers. %f is exact (it uses softfloat.cob's FIX). The
*> ROADMAP's "real" printf comes from compiling wasi-libc through cobolc.
*> =====================================================================

*> ---------------------------------------------------------------------
*> cobolc_bitop: AND / OR / XOR without bitwise operators.
*> Peels bits off with MOD 2 and halving. Slow. Honest. Period-correct.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-BITOP AS "cobolc_bitop".
DATA DIVISION.
WORKING-STORAGE SECTION.
01 FULL     PIC S9(38) COMP-3.
01 UA       PIC S9(38) COMP-3.
01 UB       PIC S9(38) COMP-3.
01 RES      PIC S9(38) COMP-3.
01 PLACE    PIC S9(38) COMP-3.
01 BA       PIC S9(1)  COMP-3.
01 BB       PIC S9(1)  COMP-3.
01 BIT-ON   PIC X.
LINKAGE SECTION.
01 L-OP     PIC X.
01 L-A      USAGE BINARY-DOUBLE SIGNED.
01 L-B      USAGE BINARY-DOUBLE SIGNED.
01 L-W      USAGE BINARY-LONG SIGNED.
01 L-R      USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION USING L-OP L-A L-B L-W L-R.
    COMPUTE FULL = 2 ** L-W
    COMPUTE UA = FUNCTION MOD(L-A, FULL)
    COMPUTE UB = FUNCTION MOD(L-B, FULL)
    MOVE 0 TO RES
    MOVE 1 TO PLACE
    PERFORM L-W TIMES
        IF UA = 0 AND UB = 0
            EXIT PERFORM
        END-IF
        COMPUTE BA = FUNCTION MOD(UA, 2)
        COMPUTE BB = FUNCTION MOD(UB, 2)
        MOVE "N" TO BIT-ON
        EVALUATE L-OP
            WHEN "A"
                IF BA = 1 AND BB = 1 MOVE "Y" TO BIT-ON END-IF
            WHEN "O"
                IF BA = 1 OR BB = 1 MOVE "Y" TO BIT-ON END-IF
            WHEN "X"
                IF BA NOT = BB MOVE "Y" TO BIT-ON END-IF
        END-EVALUATE
        IF BIT-ON = "Y"
            ADD PLACE TO RES
        END-IF
        COMPUTE UA = (UA - BA) / 2
        COMPUTE UB = (UB - BB) / 2
        MULTIPLY 2 BY PLACE
    END-PERFORM
    IF L-W > 1 AND RES * 2 >= FULL
        SUBTRACT FULL FROM RES
    END-IF
    MOVE RES TO L-R
    GOBACK.
END PROGRAM RT-BITOP.

*> ---------------------------------------------------------------------
*> memmove(dst, src, n) -- byte loop, direction-aware. Also memcpy for
*> llvm.memcpy, because "overlap is UB" is not a promise we need.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-MEMMOVE AS "cobolc_memmove".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 D        USAGE BINARY-DOUBLE SIGNED.
01 S        USAGE BINARY-DOUBLE SIGNED.
01 N        USAGE BINARY-DOUBLE SIGNED.
01 I        USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO D
    MOVE CC-ARG(2) TO S
    MOVE CC-ARG(3) TO N
    MOVE D TO CC-RET
    IF N <= 0 OR D = S
        GOBACK
    END-IF
    IF D + N <= S OR S + N <= D
        *> no overlap: one reference-modified MOVE does the lot
        MOVE CC-MEM(S + 1:N) TO CC-MEM(D + 1:N)
    ELSE
        IF D < S
            PERFORM VARYING I FROM 1 BY 1 UNTIL I > N
                MOVE CC-MEM(S + I:1) TO CC-MEM(D + I:1)
            END-PERFORM
        ELSE
            PERFORM VARYING I FROM N BY -1 UNTIL I < 1
                MOVE CC-MEM(S + I:1) TO CC-MEM(D + I:1)
            END-PERFORM
        END-IF
    END-IF
    GOBACK.
END PROGRAM RT-MEMMOVE.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-MEMSET AS "cobolc_memset".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 D        USAGE BINARY-DOUBLE SIGNED.
01 N        USAGE BINARY-DOUBLE SIGNED.
01 BV       USAGE BINARY-LONG SIGNED.
01 DONE     USAGE BINARY-DOUBLE SIGNED.
01 CHUNK    USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO D
    COMPUTE BV = FUNCTION MOD(CC-ARG(2), 256)
    MOVE CC-ARG(3) TO N
    MOVE D TO CC-RET
    IF N > 0
        *> one byte, then keep doubling the filled prefix (no overlap)
        MOVE FUNCTION CHAR(BV + 1) TO CC-MEM(D + 1:1)
        MOVE 1 TO DONE
        PERFORM UNTIL DONE >= N
            COMPUTE CHUNK = FUNCTION MIN(DONE, N - DONE)
            MOVE CC-MEM(D + 1:CHUNK) TO CC-MEM(D + DONE + 1:CHUNK)
            ADD CHUNK TO DONE
        END-PERFORM
    END-IF
    GOBACK.
END PROGRAM RT-MEMSET.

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
01 F-LEFT    PIC X.
01 F-ZERO    PIC X.
01 F-WIDTH   USAGE BINARY-LONG SIGNED.
01 F-LONGS   USAGE BINARY-LONG SIGNED.
01 F-NEG     PIC X.
01 NV        PIC S9(38) COMP-3.
01 DIGIT     USAGE BINARY-LONG SIGNED.
01 BASE      USAGE BINARY-LONG SIGNED.
01 UPPER     PIC X.
01 TXT       PIC X(128).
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
    MOVE "N" TO F-LEFT F-ZERO F-NEG IS-STR UPPER
    MOVE 0 TO F-WIDTH F-LONGS
    PERFORM UNTIL CC-MEM(FP + 1:1) NOT = "-" AND
                  CC-MEM(FP + 1:1) NOT = "0"
        IF CC-MEM(FP + 1:1) = "-" MOVE "Y" TO F-LEFT END-IF
        IF CC-MEM(FP + 1:1) = "0" MOVE "Y" TO F-ZERO END-IF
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
              AND CC-MEM(FP + 1:1) NOT = "t"
        IF CC-MEM(FP + 1:1) = "l" ADD 1 TO F-LONGS END-IF
        ADD 1 TO FP
    END-PERFORM
    MOVE CC-MEM(FP + 1:1) TO FC
    ADD 1 TO FP
    MOVE SPACES TO TXT
    MOVE 0 TO TXT-LEN
    EVALUATE FC
        WHEN "d" WHEN "i"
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
        WHEN "f" WHEN "F"
            *> exact decimal expansion, courtesy of softfloat.cob
            MOVE "FIX" TO FOP-OP
            MOVE CC-ARG(AI) TO FOP-A
            ADD 1 TO AI
            IF F-PREC < 0
                MOVE 6 TO FOP-W2
            ELSE
                MOVE F-PREC TO FOP-W2
            END-IF
            CALL "cobolc_fop" USING FOP-BLOCK
            MOVE FOP-TXT TO TXT
            MOVE FOP-TLEN TO TXT-LEN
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
            PERFORM UNTIL CC-MEM(SP-PTR + STR-LEN + 1:1) = LOW-VALUE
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
    IF IS-STR = "Y"
        COMPUTE PAD-N = F-WIDTH - STR-LEN
    ELSE
        COMPUTE PAD-N = F-WIDTH - TXT-LEN
        IF F-NEG = "Y"
            SUBTRACT 1 FROM PAD-N
        END-IF
    END-IF
    IF F-LEFT = "N" AND F-ZERO = "N"
        PERFORM PAD-SPACES
    END-IF
    IF F-NEG = "Y"
        MOVE "-" TO OUT-CH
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
