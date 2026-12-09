>>SOURCE FORMAT IS FREE
*> =====================================================================
*> core.cob -- helpers every cobolc program needs, libc or no libc.
*>   cobolc_bitcount  ctlz / cttz / ctpop
*>   cobolc_memmove   llvm.memcpy / llvm.memmove
*>   cobolc_memset    llvm.memset
*>   cobolc_hop       arithmetic on integers wider than 120 bits
*> (AND/OR/XOR used to live here as cobolc_bitop, a MOD-2 loop. The
*> translator now calls GnuCOBOL's CBL_AND/CBL_OR/CBL_XOR inline.)
*> =====================================================================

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
*> L-OP: "L" ctlz, "T" cttz, "P" ctpop, "R" bitreverse (of the low L-W bits)
DATA DIVISION.
WORKING-STORAGE SECTION.
01 U        PIC S9(38) COMP-3.
01 FULL     PIC S9(38) COMP-3.
01 N        BINARY-LONG.
01 REV      PIC S9(38) COMP-3.
01 LOWBIT   PIC S9(38) COMP-3.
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
        WHEN "R"
            *> llvm.bitreverse: the low W bits back to front, then
            *> canonical signed for W bits (an i1 stays 0 or 1)
            MOVE 0 TO REV
            PERFORM L-W TIMES
                DIVIDE U BY 2 GIVING U REMAINDER LOWBIT
                COMPUTE REV = REV * 2 + LOWBIT
            END-PERFORM
            IF L-W > 1 AND REV * 2 >= FULL
                SUBTRACT FULL FROM REV
            END-IF
            MOVE REV TO L-R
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

*> ---------------------------------------------------------------------
*> cobolc_hop: arithmetic on integers of 121 to 256 bits (i128 is the one
*> you meet: __int128). Values are the translator's 32-byte slots, two's
*> complement, little-endian, sign-extended from bit N-1 to 256 bits.
*> L-OP is one character and the width in bytes, "+016" (i128):
*>   + - *            mod 2^N
*>   u U  s S         udiv urem  sdiv srem (C truncation; /0 gives 0)
*>   < r a            shl lshr ashr by B (>= N: poison, given as 0)
*>   c C              compare unsigned / signed: "<", "=" or ">" in R(1:1)
*>   A B  D E  M N    {s,u}add {s,u}sub {s,u}mul .with.overflow: R as for
*>                    + - *, and F(1:1) "1" if the true result does not
*>                    fit in N bits (signed or unsigned), else "0"
*> Every call passes all five (F is scratch for the others): a wasm
*> import called with the wrong number of arguments traps.
*> The work is done in 32-bit limbs, BINARY-LONG UNSIGNED views of the
*> bytes, with products and quotients in COMP-3 (38 digits, exact). Then
*> R is cut to N bits and sign-extended again, like every other slot.
*> Grade-school arithmetic, in a language from 1959, for a type from 2010.
*> ---------------------------------------------------------------------
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-HOP AS "cobolc_hop".
DATA DIVISION.
WORKING-STORAGE SECTION.
01 WA       PIC X(36).
01 WA-LIMBS REDEFINES WA.
   05 WA-L  USAGE BINARY-LONG UNSIGNED OCCURS 9.
01 WB       PIC X(36).
01 WB-LIMBS REDEFINES WB.
   05 WB-L  USAGE BINARY-LONG UNSIGNED OCCURS 9.
01 WQ       PIC X(36).
01 WQ-LIMBS REDEFINES WQ.
   05 WQ-L  USAGE BINARY-LONG UNSIGNED OCCURS 9.
01 WR       PIC X(36).
01 WR-LIMBS REDEFINES WR.
   05 WR-L  USAGE BINARY-LONG UNSIGNED OCCURS 9.
01 WX       PIC X(36).
01 WX-LIMBS REDEFINES WX.
   05 WX-L  USAGE BINARY-LONG UNSIGNED OCCURS 9.
01 P32      PIC S9(38) COMP-3 VALUE 4294967296.
01 P2T.
   05 P2    PIC S9(38) COMP-3 OCCURS 33.
01 P2-READY PIC X VALUE "N".
01 S        PIC S9(38) COMP-3.
01 T        PIC S9(38) COMP-3.
01 CUR      PIC S9(38) COMP-3.
01 QL       PIC S9(38) COMP-3.
01 D        PIC S9(38) COMP-3.
01 C        PIC S9(38) COMP-3.
01 NB       USAGE BINARY-LONG SIGNED.
01 NL       USAGE BINARY-LONG SIGNED.
01 NL1      USAGE BINARY-LONG SIGNED.
01 I        USAGE BINARY-LONG SIGNED.
01 J        USAGE BINARY-LONG SIGNED.
01 K        USAGE BINARY-LONG SIGNED.
01 B        USAGE BINARY-LONG SIGNED.
01 Q        USAGE BINARY-LONG SIGNED.
01 RR       USAGE BINARY-LONG SIGNED.
01 DT       USAGE BINARY-LONG SIGNED.
01 SIGNL    PIC S9(38) COMP-3.
01 NEG-A    PIC X.
01 NEG-B    PIC X.
01 CMP      PIC X.
01 NBIT     PIC 9.
01 OPC      PIC X.
LINKAGE SECTION.
01 L-OP.
   05 L-OPC PIC X.
   05 L-NB  PIC 999.
01 L-A      PIC X(32).
01 L-AL REDEFINES L-A.
   05 L-A-L USAGE BINARY-LONG UNSIGNED OCCURS 8.
01 L-B      PIC X(32).
01 L-BL REDEFINES L-B.
   05 L-B-L USAGE BINARY-LONG UNSIGNED OCCURS 8.
01 L-R      PIC X(32).
01 L-RL REDEFINES L-R.
   05 L-R-L USAGE BINARY-LONG UNSIGNED OCCURS 8.
01 L-F      PIC X(32).
PROCEDURE DIVISION USING L-OP L-A L-B L-R L-F.
    IF P2-READY = "N"
        MOVE 1 TO P2(1)
        PERFORM VARYING I FROM 2 BY 1 UNTIL I > 33
            COMPUTE P2(I) = P2(I - 1) * 2
        END-PERFORM
        MOVE "Y" TO P2-READY
    END-IF
    MOVE L-NB TO NB
    COMPUTE NL = (NB + 3) / 4
    MOVE L-OPC TO OPC
    IF L-OPC = "A" OR "B" OR "D" OR "E" OR "M" OR "N"
        PERFORM HOP-OVERFLOW
        GOBACK
    END-IF
    MOVE LOW-VALUES TO WA WB
    MOVE L-A TO WA(1:32)
    MOVE L-B TO WB(1:32)
    PERFORM HOP-ARITH
    PERFORM HOP-REFILL
    GOBACK.

*> + - * u U s S < r a c C on WA/WB (copies of A and B) -> L-R
HOP-ARITH.
    EVALUATE OPC
        WHEN "+" WHEN "-"
            MOVE 0 TO C
            PERFORM VARYING K FROM 1 BY 1 UNTIL K > NL
                IF OPC = "+"
                    COMPUTE S = WA-L(K) + WB-L(K) + C
                ELSE
                    COMPUTE S = WA-L(K) - WB-L(K) - C
                END-IF
                MOVE 0 TO C
                IF S >= P32
                    SUBTRACT P32 FROM S
                    MOVE 1 TO C
                END-IF
                IF S < 0
                    ADD P32 TO S
                    MOVE 1 TO C
                END-IF
                MOVE S TO L-R-L(K)
            END-PERFORM
        WHEN "*"
            *> column by column: limb k of the product is the sum of a(i) * b(j)
            *> with i + j = k + 1, plus the carry (8 products < 2^67: exact)
            MOVE 0 TO C
            PERFORM VARYING K FROM 1 BY 1 UNTIL K > NL
                MOVE C TO S
                PERFORM VARYING I FROM 1 BY 1 UNTIL I > K
                    COMPUTE S = S + WA-L(I) * WB-L(K - I + 1)
                END-PERFORM
                DIVIDE S BY P32 GIVING C REMAINDER T
                MOVE T TO L-R-L(K)
            END-PERFORM
        WHEN "u" WHEN "U" WHEN "s" WHEN "S"
            PERFORM HOP-DIVIDE
        WHEN "<" WHEN "r" WHEN "a"
            PERFORM HOP-SHIFT
        WHEN "c" WHEN "C"
            PERFORM HOP-COMPARE
            MOVE CMP TO L-R(1:1)
            MOVE 0 TO NB
    END-EVALUATE.

*> cut L-R to N bits and sign-extend again (NB = 0: a compare, leave it)
HOP-REFILL.
    IF NB > 0 AND NB < 32
        IF L-R(NB:1) >= X"80"
            MOVE ALL X"FF" TO L-R(NB + 1:32 - NB)
        ELSE
            MOVE LOW-VALUES TO L-R(NB + 1:32 - NB)
        END-IF
    END-IF.

*> with.overflow: extend both operands to 256 bits by their signedness,
*> do + - * in all 8 limbs (exact for N <= 128: a product of two 128-bit
*> numbers fits in 256), and see whether the result survives the trip
*> to N bits and back
HOP-OVERFLOW.
    MOVE LOW-VALUES TO WA WB
    IF L-OPC = "A" OR "D" OR "M"
        MOVE L-A TO WA(1:32)
        MOVE L-B TO WB(1:32)
    ELSE
        MOVE L-A(1:NB) TO WA(1:NB)
        MOVE L-B(1:NB) TO WB(1:NB)
    END-IF
    EVALUATE L-OPC
        WHEN "A" WHEN "B" MOVE "+" TO OPC
        WHEN "D" WHEN "E" MOVE "-" TO OPC
        WHEN OTHER        MOVE "*" TO OPC
    END-EVALUATE
    MOVE 8 TO NL
    PERFORM HOP-ARITH
    MOVE "0" TO L-F(1:1)
    IF NB < 32
        IF L-OPC = "A" OR "D" OR "M"
            IF L-R(NB:1) >= X"80"
                IF L-R(NB + 1:32 - NB) NOT = ALL X"FF"
                    MOVE "1" TO L-F(1:1)
                END-IF
            ELSE
                IF L-R(NB + 1:32 - NB) NOT = LOW-VALUES
                    MOVE "1" TO L-F(1:1)
                END-IF
            END-IF
        ELSE
            IF L-R(NB + 1:32 - NB) NOT = LOW-VALUES
                MOVE "1" TO L-F(1:1)
            END-IF
        END-IF
    END-IF
    PERFORM HOP-REFILL.

*> WA, WB := the operands as unsigned N-bit numbers (zero-extended)
HOP-UNSIGNED.
    MOVE LOW-VALUES TO WA WB
    MOVE L-A(1:NB) TO WA(1:NB)
    MOVE L-B(1:NB) TO WB(1:NB).

*> WX := 2^256 - WX (two's complement over all 8 limbs)
HOP-NEGATE-WX.
    MOVE 1 TO C
    PERFORM VARYING K FROM 1 BY 1 UNTIL K > 8
        COMPUTE S = 4294967295 - WX-L(K) + C
        MOVE 0 TO C
        IF S = P32
            MOVE 0 TO S
            MOVE 1 TO C
        END-IF
        MOVE S TO WX-L(K)
    END-PERFORM.

*> udiv/urem on magnitudes; sdiv/srem fix the signs after (C truncates
*> toward zero: the quotient is negative when the signs differ, the
*> remainder has the dividend's sign)
HOP-DIVIDE.
    MOVE "N" TO NEG-A NEG-B
    IF L-OPC = "u" OR L-OPC = "U"
        PERFORM HOP-UNSIGNED
    ELSE
        MOVE LOW-VALUES TO WA WB
        MOVE L-A TO WX(1:32)
        IF L-A(32:1) >= X"80"
            MOVE "Y" TO NEG-A
            PERFORM HOP-NEGATE-WX
        END-IF
        MOVE WX(1:32) TO WA(1:32)
        MOVE L-B TO WX(1:32)
        IF L-B(32:1) >= X"80"
            MOVE "Y" TO NEG-B
            PERFORM HOP-NEGATE-WX
        END-IF
        MOVE WX(1:32) TO WB(1:32)
        *> (a magnitude is at most 2^(N-1): still N bits, still NL limbs)
    END-IF
    MOVE LOW-VALUES TO WQ WR
    MOVE 0 TO DT
    PERFORM VARYING K FROM NL BY -1 UNTIL K < 1 OR DT > 0
        IF WB-L(K) NOT = 0
            MOVE K TO DT
        END-IF
    END-PERFORM
    EVALUATE TRUE
        WHEN DT = 0
            *> division by zero is UB; 0 beats a hang
            CONTINUE
        WHEN DT < 3 OR (DT = 3 AND WB-L(3) < 1073741824)
            *> the divisor is under 2^94: long division one limb at a time,
            *> each step R * 2^32 + limb < 2^126, inside COMP-3's 38 digits
            MOVE 0 TO D
            PERFORM VARYING K FROM DT BY -1 UNTIL K < 1
                COMPUTE D = D * P32 + WB-L(K)
            END-PERFORM
            MOVE 0 TO CUR
            PERFORM VARYING K FROM NL BY -1 UNTIL K < 1
                COMPUTE T = CUR * P32 + WA-L(K)
                DIVIDE T BY D GIVING QL REMAINDER CUR
                MOVE QL TO WQ-L(K)
            END-PERFORM
            PERFORM VARYING K FROM 1 BY 1 UNTIL K > 3
                DIVIDE CUR BY P32 GIVING CUR REMAINDER T
                MOVE T TO WR-L(K)
            END-PERFORM
        WHEN OTHER
            PERFORM HOP-DIVIDE-BITS
    END-EVALUATE
    EVALUATE L-OPC
        WHEN "u"
            MOVE WQ(1:32) TO L-R
        WHEN "U"
            MOVE WR(1:32) TO L-R
        WHEN "s"
            MOVE WQ(1:32) TO WX(1:32)
            IF NEG-A NOT = NEG-B
                PERFORM HOP-NEGATE-WX
            END-IF
            MOVE WX(1:32) TO L-R
        WHEN OTHER
            MOVE WR(1:32) TO WX(1:32)
            IF NEG-A = "Y"
                PERFORM HOP-NEGATE-WX
            END-IF
            MOVE WX(1:32) TO L-R
    END-EVALUATE.

*> a big divisor: restoring division, one bit at a time, the remainder in
*> NL + 1 limbs (it can reach twice the divisor before the subtraction)
HOP-DIVIDE-BITS.
    COMPUTE NL1 = NL + 1
    PERFORM VARYING J FROM NL BY -1 UNTIL J < 1
        MOVE WA-L(J) TO CUR
        MOVE 0 TO QL
        PERFORM VARYING B FROM 32 BY -1 UNTIL B < 1
            IF CUR >= P2(B)
                SUBTRACT P2(B) FROM CUR
                MOVE 1 TO NBIT
            ELSE
                MOVE 0 TO NBIT
            END-IF
            *> R := R * 2 + bit
            MOVE NBIT TO C
            PERFORM VARYING K FROM 1 BY 1 UNTIL K > NL1
                COMPUTE S = WR-L(K) * 2 + C
                MOVE 0 TO C
                IF S >= P32
                    SUBTRACT P32 FROM S
                    MOVE 1 TO C
                END-IF
                MOVE S TO WR-L(K)
            END-PERFORM
            *> R >= D?
            MOVE "=" TO CMP
            PERFORM VARYING K FROM NL1 BY -1 UNTIL K < 1 OR CMP NOT = "="
                EVALUATE TRUE
                    WHEN WR-L(K) > WB-L(K) MOVE ">" TO CMP
                    WHEN WR-L(K) < WB-L(K) MOVE "<" TO CMP
                END-EVALUATE
            END-PERFORM
            COMPUTE QL = QL * 2
            IF CMP NOT = "<"
                ADD 1 TO QL
                MOVE 0 TO C
                PERFORM VARYING K FROM 1 BY 1 UNTIL K > NL1
                    COMPUTE S = WR-L(K) - WB-L(K) - C
                    MOVE 0 TO C
                    IF S < 0
                        ADD P32 TO S
                        MOVE 1 TO C
                    END-IF
                    MOVE S TO WR-L(K)
                END-PERFORM
            END-IF
        END-PERFORM
        MOVE QL TO WQ-L(J)
    END-PERFORM.

*> shift by k = 32q + r, limb by limb. Right shifts read past the top as
*> zeros (lshr, after zero-extending) or as the sign (ashr).
HOP-SHIFT.
    MOVE LOW-VALUES TO WX
    IF L-B(5:28) NOT = LOW-VALUES OR L-B-L(1) >= NB * 8
        MOVE LOW-VALUES TO L-R
        EXIT PARAGRAPH
    END-IF
    DIVIDE L-B-L(1) BY 32 GIVING Q REMAINDER RR
    IF L-OPC = "r"
        PERFORM HOP-UNSIGNED
    ELSE
        MOVE LOW-VALUES TO WA
        MOVE L-A TO WA(1:32)
    END-IF
    MOVE 0 TO SIGNL
    IF L-OPC = "a" AND L-A(32:1) >= X"80"
        MOVE 4294967295 TO SIGNL
    END-IF
    PERFORM VARYING J FROM 1 BY 1 UNTIL J > 8
        IF L-OPC = "<"
            COMPUTE I = J - Q
            MOVE 0 TO S
            IF I >= 1
                COMPUTE T = WA-L(I) * P2(RR + 1)
                DIVIDE T BY P32 GIVING CUR REMAINDER S
                IF I >= 2 AND RR > 0
                    COMPUTE S = S + WA-L(I - 1) / P2(33 - RR)
                END-IF
            END-IF
        ELSE
            COMPUTE I = J + Q
            IF I <= 8
                MOVE WA-L(I) TO CUR
            ELSE
                MOVE SIGNL TO CUR
            END-IF
            COMPUTE S = CUR / P2(RR + 1)
            IF RR > 0
                IF I + 1 <= 8
                    MOVE WA-L(I + 1) TO CUR
                ELSE
                    MOVE SIGNL TO CUR
                END-IF
                COMPUTE T = CUR * P2(33 - RR)
                DIVIDE T BY P32 GIVING CUR REMAINDER T
                ADD T TO S
            END-IF
        END-IF
        MOVE S TO L-R-L(J)
    END-PERFORM.

*> CMP := "<", "=" or ">"
HOP-COMPARE.
    MOVE "=" TO CMP
    IF L-OPC = "C"
        *> signed: different signs decide; equal signs compare as unsigned
        EVALUATE TRUE
            WHEN L-A(32:1) >= X"80" AND L-B(32:1) < X"80"
                MOVE "<" TO CMP
            WHEN L-A(32:1) < X"80" AND L-B(32:1) >= X"80"
                MOVE ">" TO CMP
        END-EVALUATE
        IF CMP NOT = "="
            EXIT PARAGRAPH
        END-IF
        MOVE LOW-VALUES TO WA WB
        MOVE L-A TO WA(1:32)
        MOVE L-B TO WB(1:32)
        MOVE 8 TO NL
    ELSE
        PERFORM HOP-UNSIGNED
    END-IF
    PERFORM VARYING K FROM NL BY -1 UNTIL K < 1 OR CMP NOT = "="
        EVALUATE TRUE
            WHEN WA-L(K) > WB-L(K) MOVE ">" TO CMP
            WHEN WA-L(K) < WB-L(K) MOVE "<" TO CMP
        END-EVALUATE
    END-PERFORM.
END PROGRAM RT-HOP.
