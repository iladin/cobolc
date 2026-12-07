>>SOURCE FORMAT IS FREE
*> =====================================================================
*> core.cob -- helpers every cobolc program needs, libc or no libc.
*>   cobolc_bitop     AND/OR/XOR by arithmetic
*>   cobolc_bitcount  ctlz / cttz / ctpop
*>   cobolc_memmove   llvm.memcpy / llvm.memmove
*>   cobolc_memset    llvm.memset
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


*> ---------------------------------------------------------------------
*> cobolc_bitcount: "L" leading zeros, "T" trailing zeros, "P" ones.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-BITCOUNT AS "cobolc_bitcount".
DATA DIVISION.
WORKING-STORAGE SECTION.
01 U        PIC S9(38) COMP-3.
01 FULL     PIC S9(38) COMP-3.
01 N        BINARY-LONG.
LINKAGE SECTION.
01 L-OP     PIC X.
01 L-A      USAGE BINARY-DOUBLE SIGNED.
01 L-W      USAGE BINARY-LONG SIGNED.
01 L-R      USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION USING L-OP L-A L-W L-R.
    MOVE 1 TO FULL
    PERFORM L-W TIMES
        ADD FULL TO FULL
    END-PERFORM
    COMPUTE U = FUNCTION MOD(L-A, FULL)
    MOVE 0 TO N
    EVALUATE L-OP
        WHEN "L"
            *> count the bits in U, leading zeros = width - that
            PERFORM UNTIL U = 0
                DIVIDE U BY 2 GIVING U
                ADD 1 TO N
            END-PERFORM
            COMPUTE L-R = L-W - N
        WHEN "T"
            IF U = 0
                MOVE L-W TO L-R
            ELSE
                PERFORM UNTIL FUNCTION MOD(U, 2) = 1
                    DIVIDE U BY 2 GIVING U
                    ADD 1 TO N
                END-PERFORM
                MOVE N TO L-R
            END-IF
        WHEN OTHER
            PERFORM UNTIL U = 0
                IF FUNCTION MOD(U, 2) = 1
                    ADD 1 TO N
                END-IF
                DIVIDE U BY 2 GIVING U
            END-PERFORM
            MOVE N TO L-R
    END-EVALUATE
    GOBACK.
END PROGRAM RT-BITCOUNT.

*> ---------------------------------------------------------------------
*> longjmp(buf, val): raise the flag. Every frame checks it after its
*> CALL returns and GOBACKs, until the one that called setjmp catches it.
*> jmp_buf layout (cobolc's own): +0 frame ID, +8 site, +16 stack ptr.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-LONGJMP AS "c_longjmp".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 BUF      USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    MOVE CC-ARG(1) TO BUF
    MOVE CC-MEM(BUF + 1:8) TO T64B
    MOVE T64 TO CC-LJ-FRAME
    MOVE CC-MEM(BUF + 9:8) TO T64B
    MOVE T64 TO CC-LJ-SITE
    MOVE CC-MEM(BUF + 17:8) TO T64B
    MOVE T64 TO CC-LJ-SP
    MOVE CC-ARG(2) TO CC-LJ-VAL
    IF CC-LJ-VAL = 0
        MOVE 1 TO CC-LJ-VAL
    END-IF
    MOVE 1 TO CC-LJ-ACTIVE
    GOBACK.
END PROGRAM RT-LONGJMP.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-LONGJMP2 AS "c__longjmp".
PROCEDURE DIVISION.
    CALL "c_longjmp"
    GOBACK.
END PROGRAM RT-LONGJMP2.

IDENTIFICATION DIVISION.
PROGRAM-ID. RT-SIGLONGJMP AS "c_siglongjmp".
PROCEDURE DIVISION.
    CALL "c_longjmp"
    GOBACK.
END PROGRAM RT-SIGLONGJMP.
