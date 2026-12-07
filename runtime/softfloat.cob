>>SOURCE FORMAT IS FREE
*> =====================================================================
*> softfloat.cob -- IEEE 754 binary32/binary64, in COBOL, exactly.
*>
*> Why not just use FLOAT-LONG? Because GnuCOBOL does float arithmetic
*> through decimals: 0.1 + 0.2 comes out 2 ULP away from IEEE, and
*> 1e300 * 1e300 is a SIZE ERROR instead of infinity. C programs notice.
*>
*> So every float is carried as its raw bit pattern (a canonical signed
*> integer, like any other SSA value), and every operation unpacks it to
*> an exact integer significand M and power-of-two exponent E
*> (value = (-1)^S * M * 2^E), does exact integer arithmetic with
*> 38-digit COMP-3, and packs the result back with round-to-nearest-even.
*> This is how softfloat libraries work. They are not usually written
*> in COBOL. That part is new.
*>
*> CALL "cobolc_fop" USING FOP-BLOCK   (see cobolc-fop.cpy)
*>   ADD SUB MUL DIV REM  A op B, width W (32/64)        -> R bits
*>   SQR                  sqrt(A), width W               -> R bits
*>   CMP                  fcmp FOP-PRED, A, B, width W   -> R 0/1
*>   S2F U2F              int A of width W2 -> float W   -> R bits
*>   F2S F2U              float A of width W -> int W2   -> R (canonical)
*>   CNV                  float A width W -> float width W2
*>   FIX                  printf("%.<W2>f", A) (A is a double) -> TXT
*>   FLR CEI TRC RND RNE  floor ceil trunc round(half away) rint(half even)
*>
*> Never use ** here for big powers: GnuCOBOL computes 2 ** 125 as 0.
*> POW2 is built by doubling, which is exact. POW2(k + 1) = 2^k.
*> =====================================================================
IDENTIFICATION DIVISION.
PROGRAM-ID. RT-SOFTFLOAT AS "cobolc_fop".
DATA DIVISION.
WORKING-STORAGE SECTION.
01 INIT-DONE             PIC X VALUE "N".
01 POW2-TABLE.
   05 POW2               PIC S9(38) COMP-3 OCCURS 127.
01 PI                    BINARY-LONG.
*> ------------------------------------------------------------- format
01 FB-W                  BINARY-LONG.
01 FB-FRAC               BINARY-LONG.
01 FB-P                  BINARY-LONG.
01 FB-BIAS               BINARY-LONG.
01 FB-EMAX               BINARY-LONG.
*> ------------------------------------------------------------- unpack
*> class: Z zero, N finite non-zero, I infinity, Q NaN
01 UP-BITS               BINARY-DOUBLE SIGNED.
01 UP-CLS                PIC X.
01 UP-S                  BINARY-LONG.
01 UP-M                  PIC S9(38) COMP-3.
01 UP-E                  BINARY-LONG.
01 A-CLS                 PIC X.
01 A-S                   BINARY-LONG.
01 A-M                   PIC S9(38) COMP-3.
01 A-E                   BINARY-LONG.
01 B-CLS                 PIC X.
01 B-S                   BINARY-LONG.
01 B-M                   PIC S9(38) COMP-3.
01 B-E                   BINARY-LONG.
01 SW-CLS                PIC X.
01 SW-S                  BINARY-LONG.
01 SW-M                  PIC S9(38) COMP-3.
01 SW-E                  BINARY-LONG.
*> --------------------------------------------------------------- pack
01 K-S                   BINARY-LONG.
01 K-M                   PIC S9(38) COMP-3.
01 K-E                   BINARY-LONG.
01 K-STICKY              PIC X.
01 K-BITS                BINARY-DOUBLE SIGNED.
*> ------------------------------------------------------------ scratch
01 U                     PIC S9(38) COMP-3.
01 EF                    PIC S9(38) COMP-3.
01 FR                    PIC S9(38) COMP-3.
01 N                     PIC S9(38) COMP-3.
01 R                     PIC S9(38) COMP-3.
01 X                     PIC S9(38) COMP-3.
01 Y                     PIC S9(38) COMP-3.
01 T                     PIC S9(38) COMP-3.
01 HALF                  PIC S9(38) COMP-3.
01 KA                    PIC S9(38) COMP-3.
01 KB                    PIC S9(38) COMP-3.
01 D                     BINARY-LONG.
01 SH                    BINARY-LONG.
01 TOPE                  BINARY-LONG.
01 QE                    BINARY-LONG.
01 UNORD                 PIC X.
01 CMP-RES               PIC X.
*> bit length
01 BL-X                  PIC S9(38) COMP-3.
01 BL-N                  BINARY-LONG.
01 BL-LO                 BINARY-LONG.
01 BL-HI                 BINARY-LONG.
01 BL-MID                BINARY-LONG.
*> modular power
01 PM-BASE               PIC S9(38) COMP-3.
01 PM-RES                PIC S9(38) COMP-3.
01 PM-MOD                PIC S9(38) COMP-3.
01 PM-EXP                BINARY-LONG.
*> integer square root
01 IS-N                  PIC S9(38) COMP-3.
01 IS-X                  PIC S9(38) COMP-3.
01 IS-Y                  PIC S9(38) COMP-3.
*> %f formatting
01 FX-PREC               BINARY-LONG.
01 FX-T10                PIC S9(38) COMP-3.
01 FX-DIG                PIC 9(38).
01 FX-DIGX REDEFINES FX-DIG PIC X(38).
01 FX-FIRST              BINARY-LONG.
01 FX-ND                 BINARY-LONG.
01 FX-INT                BINARY-LONG.
01 FX-I                  BINARY-LONG.
01 FX-PTR                BINARY-LONG.

LINKAGE SECTION.
01 FOP-BLOCK.
   COPY "cobolc-fop.cpy".

PROCEDURE DIVISION USING FOP-BLOCK.
MAIN-ENTRY.
    IF INIT-DONE = "N"
        MOVE 1 TO POW2(1)
        PERFORM VARYING PI FROM 2 BY 1 UNTIL PI > 127
            COMPUTE POW2(PI) = POW2(PI - 1) + POW2(PI - 1)
        END-PERFORM
        MOVE "Y" TO INIT-DONE
    END-IF
    EVALUATE FOP-OP
        WHEN "ADD" WHEN "SUB" WHEN "MUL" WHEN "DIV" WHEN "REM"
            PERFORM BINARY-OP
        WHEN "SQR"
            PERFORM DO-SQRT
        WHEN "CMP"
            PERFORM DO-CMP
        WHEN "S2F" WHEN "U2F"
            PERFORM INT-TO-FLOAT
        WHEN "F2S" WHEN "F2U"
            PERFORM FLOAT-TO-INT
        WHEN "CNV"
            PERFORM CONVERT
        WHEN "FIX"
            PERFORM DO-FIXED
        WHEN "FLR" WHEN "CEI" WHEN "TRC" WHEN "RND" WHEN "RNE"
            PERFORM DO-ROUND
        WHEN OTHER
            DISPLAY "cobolc_fop: unknown op " FOP-OP UPON SYSERR
            MOVE 134 TO RETURN-CODE
            STOP RUN
    END-EVALUATE
    GOBACK.

*> =====================================================================
*> Formats
*> =====================================================================
SET-FMT.
    IF FB-W = 64
        MOVE 52   TO FB-FRAC
        MOVE 53   TO FB-P
        MOVE 1023 TO FB-BIAS
        MOVE 2047 TO FB-EMAX
    ELSE
        MOVE 23   TO FB-FRAC
        MOVE 24   TO FB-P
        MOVE 127  TO FB-BIAS
        MOVE 255  TO FB-EMAX
    END-IF.

*> UP-BITS (width FB-W) -> UP-CLS, UP-S, UP-M, UP-E. Finite non-zero
*> values come out NORMALIZED: UP-M always has exactly FB-P bits, even
*> for subnormals (whose E then goes below the minimum).
UNPACK.
    PERFORM SET-FMT
    COMPUTE U = FUNCTION MOD(UP-BITS, POW2(FB-W + 1))
    IF U >= POW2(FB-W)
        MOVE 1 TO UP-S
        SUBTRACT POW2(FB-W) FROM U
    ELSE
        MOVE 0 TO UP-S
    END-IF
    DIVIDE U BY POW2(FB-FRAC + 1) GIVING EF REMAINDER FR
    MOVE 0 TO UP-M UP-E
    EVALUATE TRUE
        WHEN EF = FB-EMAX
            IF FR = 0
                MOVE "I" TO UP-CLS
            ELSE
                MOVE "Q" TO UP-CLS
            END-IF
        WHEN EF = 0 AND FR = 0
            MOVE "Z" TO UP-CLS
        WHEN EF = 0
            *> subnormal: normalize the significand to FB-P bits
            MOVE "N" TO UP-CLS
            MOVE FR TO UP-M BL-X
            COMPUTE UP-E = 1 - FB-BIAS - FB-FRAC
            PERFORM BITLEN
            COMPUTE SH = FB-P - BL-N
            COMPUTE UP-M = UP-M * POW2(SH + 1)
            SUBTRACT SH FROM UP-E
        WHEN OTHER
            MOVE "N" TO UP-CLS
            COMPUTE UP-M = FR + POW2(FB-FRAC + 1)
            COMPUTE UP-E = EF - FB-BIAS - FB-FRAC
    END-EVALUATE.

UNPACK-A.
    MOVE FOP-A TO UP-BITS
    PERFORM UNPACK
    MOVE UP-CLS TO A-CLS
    MOVE UP-S TO A-S
    MOVE UP-M TO A-M
    MOVE UP-E TO A-E.

UNPACK-B.
    MOVE FOP-B TO UP-BITS
    PERFORM UNPACK
    MOVE UP-CLS TO B-CLS
    MOVE UP-S TO B-S
    MOVE UP-M TO B-M
    MOVE UP-E TO B-E.

*> (-1)^K-S * (K-M + sticky) * 2^K-E -> K-BITS at width FB-W, rounded
*> to nearest, ties to even. K-STICKY = "Y" means the true value is a
*> little MORE than K-M (some nonzero bits were already lost below it).
PACK.
    PERFORM SET-FMT
    IF K-M = 0
        PERFORM PACK-ZERO
        EXIT PARAGRAPH
    END-IF
    MOVE K-M TO BL-X
    PERFORM BITLEN
    *> keep at least 3 bits below the last kept one, so sticky can't
    *> be lost (it only matters below the rounding point)
    IF K-STICKY = "Y" AND BL-N < FB-P + 3
        COMPUTE SH = FB-P + 3 - BL-N
        COMPUTE K-M = K-M * POW2(SH + 1)
        SUBTRACT SH FROM K-E
        ADD SH TO BL-N
    END-IF
    COMPUTE TOPE = K-E + BL-N - 1
    COMPUTE QE = TOPE - FB-FRAC
    IF QE < 1 - FB-BIAS - FB-FRAC
        *> below the normal range: subnormal quantum
        COMPUTE QE = 1 - FB-BIAS - FB-FRAC
    END-IF
    COMPUTE SH = QE - K-E
    IF SH > 0
        IF SH > BL-N
            *> everything is below half an ulp
            MOVE 0 TO R
        ELSE
            DIVIDE K-M BY POW2(SH + 1) GIVING R REMAINDER X
            MOVE POW2(SH) TO HALF
            IF X > HALF
               OR (X = HALF AND (K-STICKY = "Y" OR FUNCTION MOD(R, 2) = 1))
                ADD 1 TO R
            END-IF
        END-IF
    ELSE
        COMPUTE R = K-M * POW2(1 - SH)
    END-IF
    IF R = POW2(FB-P + 1)
        *> rounding carried into a new bit
        MOVE POW2(FB-P) TO R
        ADD 1 TO QE
    END-IF
    IF R >= POW2(FB-P)
        COMPUTE EF = QE + FB-FRAC + FB-BIAS
        COMPUTE FR = R - POW2(FB-P)
        IF EF >= FB-EMAX
            PERFORM PACK-INF
            EXIT PARAGRAPH
        END-IF
    ELSE
        MOVE 0 TO EF
        MOVE R TO FR
    END-IF
    COMPUTE U = EF * POW2(FB-FRAC + 1) + FR
    PERFORM SIGN-BITS.

*> U = magnitude bits, K-S = sign -> K-BITS (canonical signed)
SIGN-BITS.
    IF K-S = 1
        COMPUTE K-BITS = U - POW2(FB-W)
    ELSE
        MOVE U TO K-BITS
    END-IF.

PACK-ZERO.
    PERFORM SET-FMT
    MOVE 0 TO U
    PERFORM SIGN-BITS.

PACK-INF.
    PERFORM SET-FMT
    COMPUTE U = FB-EMAX * POW2(FB-FRAC + 1)
    PERFORM SIGN-BITS.

PACK-NAN.
    PERFORM SET-FMT
    MOVE 0 TO K-S
    COMPUTE U = FB-EMAX * POW2(FB-FRAC + 1) + POW2(FB-FRAC)
    PERFORM SIGN-BITS.

*> BL-X (>= 1) -> BL-N = number of bits. Binary search over POW2.
BITLEN.
    MOVE 0 TO BL-LO
    MOVE 126 TO BL-HI
    PERFORM UNTIL BL-LO >= BL-HI
        COMPUTE BL-MID = (BL-LO + BL-HI + 1) / 2
        IF POW2(BL-MID + 1) <= BL-X
            MOVE BL-MID TO BL-LO
        ELSE
            COMPUTE BL-HI = BL-MID - 1
        END-IF
    END-PERFORM
    COMPUTE BL-N = BL-LO + 1.

*> =====================================================================
*> Arithmetic
*> =====================================================================
BINARY-OP.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    PERFORM UNPACK-B
    MOVE "N" TO K-STICKY
    EVALUATE FOP-OP
        WHEN "ADD"
            PERFORM DO-ADD
        WHEN "SUB"
            COMPUTE B-S = 1 - B-S
            PERFORM DO-ADD
        WHEN "MUL"
            PERFORM DO-MUL
        WHEN "DIV"
            PERFORM DO-DIV
        WHEN "REM"
            PERFORM DO-REM
    END-EVALUATE
    MOVE K-BITS TO FOP-R.

DO-ADD.
    EVALUATE TRUE
        WHEN A-CLS = "Q" OR B-CLS = "Q"
            PERFORM PACK-NAN
        WHEN A-CLS = "I" AND B-CLS = "I"
            IF A-S NOT = B-S
                PERFORM PACK-NAN
            ELSE
                MOVE A-S TO K-S
                PERFORM PACK-INF
            END-IF
        WHEN A-CLS = "I"
            MOVE A-S TO K-S
            PERFORM PACK-INF
        WHEN B-CLS = "I"
            MOVE B-S TO K-S
            PERFORM PACK-INF
        WHEN A-CLS = "Z" AND B-CLS = "Z"
            *> -0 + -0 = -0, anything else = +0
            IF A-S = 1 AND B-S = 1
                MOVE 1 TO K-S
            ELSE
                MOVE 0 TO K-S
            END-IF
            PERFORM PACK-ZERO
        WHEN A-CLS = "Z"
            MOVE B-S TO K-S
            MOVE B-M TO K-M
            MOVE B-E TO K-E
            PERFORM PACK
        WHEN B-CLS = "Z"
            MOVE A-S TO K-S
            MOVE A-M TO K-M
            MOVE A-E TO K-E
            PERFORM PACK
        WHEN OTHER
            PERFORM ADD-FINITE
    END-EVALUATE.

ADD-FINITE.
    IF A-E < B-E
        MOVE A-S TO SW-S
        MOVE A-M TO SW-M
        MOVE A-E TO SW-E
        MOVE B-S TO A-S
        MOVE B-M TO A-M
        MOVE B-E TO A-E
        MOVE SW-S TO B-S
        MOVE SW-M TO B-M
        MOVE SW-E TO B-E
    END-IF
    COMPUTE D = A-E - B-E
    IF D > 70
        *> B is far below A's last bit: it only nudges the rounding
        MOVE A-S TO K-S
        IF A-S = B-S
            COMPUTE K-M = A-M * 8
        ELSE
            COMPUTE K-M = A-M * 8 - 1
        END-IF
        COMPUTE K-E = A-E - 3
        MOVE "Y" TO K-STICKY
        PERFORM PACK
        EXIT PARAGRAPH
    END-IF
    COMPUTE X = A-M * (1 - 2 * A-S)
    COMPUTE Y = B-M * (1 - 2 * B-S)
    COMPUTE N = X * POW2(D + 1) + Y
    MOVE B-E TO K-E
    EVALUATE TRUE
        WHEN N = 0
            MOVE 0 TO K-S
            PERFORM PACK-ZERO
        WHEN N < 0
            MOVE 1 TO K-S
            COMPUTE K-M = 0 - N
            PERFORM PACK
        WHEN OTHER
            MOVE 0 TO K-S
            MOVE N TO K-M
            PERFORM PACK
    END-EVALUATE.

DO-MUL.
    COMPUTE K-S = FUNCTION MOD(A-S + B-S, 2)
    EVALUATE TRUE
        WHEN A-CLS = "Q" OR B-CLS = "Q"
            PERFORM PACK-NAN
        WHEN (A-CLS = "I" AND B-CLS = "Z") OR (A-CLS = "Z" AND B-CLS = "I")
            PERFORM PACK-NAN
        WHEN A-CLS = "I" OR B-CLS = "I"
            PERFORM PACK-INF
        WHEN A-CLS = "Z" OR B-CLS = "Z"
            PERFORM PACK-ZERO
        WHEN OTHER
            COMPUTE K-M = A-M * B-M
            COMPUTE K-E = A-E + B-E
            PERFORM PACK
    END-EVALUATE.

DO-DIV.
    COMPUTE K-S = FUNCTION MOD(A-S + B-S, 2)
    EVALUATE TRUE
        WHEN A-CLS = "Q" OR B-CLS = "Q"
            PERFORM PACK-NAN
        WHEN (A-CLS = "I" AND B-CLS = "I") OR (A-CLS = "Z" AND B-CLS = "Z")
            PERFORM PACK-NAN
        WHEN A-CLS = "I" OR B-CLS = "Z"
            PERFORM PACK-INF
        WHEN B-CLS = "I" OR A-CLS = "Z"
            PERFORM PACK-ZERO
        WHEN OTHER
            *> both significands have FB-P bits, so the quotient of
            *> A-M * 2^(P+3) / B-M has P+3 or P+4 bits: enough to round
            COMPUTE N = A-M * POW2(FB-P + 4)
            DIVIDE N BY B-M GIVING K-M REMAINDER R
            IF R NOT = 0
                MOVE "Y" TO K-STICKY
            END-IF
            COMPUTE K-E = A-E - B-E - FB-P - 3
            PERFORM PACK
    END-EVALUATE.

*> C's fmod: A - trunc(A/B)*B, which is always exactly representable.
*> 2^D mod M by square-and-multiply keeps the numbers small even when
*> the exponents are a thousand apart.
DO-REM.
    EVALUATE TRUE
        WHEN A-CLS = "Q" OR B-CLS = "Q" OR A-CLS = "I" OR B-CLS = "Z"
            PERFORM PACK-NAN
        WHEN B-CLS = "I" OR A-CLS = "Z"
            PERFORM PACK-A-BACK
        WHEN A-E >= B-E
            COMPUTE PM-EXP = A-E - B-E
            MOVE B-M TO PM-MOD
            PERFORM POWMOD2
            COMPUTE R = FUNCTION MOD(A-M * PM-RES, B-M)
            MOVE B-E TO K-E
            PERFORM REM-RESULT
        WHEN B-E - A-E > 60
            *> |A| < |B|
            PERFORM PACK-A-BACK
        WHEN OTHER
            COMPUTE Y = B-M * POW2(B-E - A-E + 1)
            COMPUTE R = FUNCTION MOD(A-M, Y)
            MOVE A-E TO K-E
            PERFORM REM-RESULT
    END-EVALUATE.

REM-RESULT.
    MOVE A-S TO K-S
    IF R = 0
        PERFORM PACK-ZERO
    ELSE
        MOVE R TO K-M
        PERFORM PACK
    END-IF.

PACK-A-BACK.
    MOVE A-S TO K-S
    IF A-CLS = "Z"
        PERFORM PACK-ZERO
    ELSE
        MOVE A-M TO K-M
        MOVE A-E TO K-E
        PERFORM PACK
    END-IF.

*> PM-RES = 2^PM-EXP mod PM-MOD
POWMOD2.
    MOVE 1 TO PM-RES
    COMPUTE PM-BASE = FUNCTION MOD(2, PM-MOD)
    PERFORM UNTIL PM-EXP = 0
        IF FUNCTION MOD(PM-EXP, 2) = 1
            COMPUTE PM-RES = FUNCTION MOD(PM-RES * PM-BASE, PM-MOD)
        END-IF
        COMPUTE PM-BASE = FUNCTION MOD(PM-BASE * PM-BASE, PM-MOD)
        DIVIDE PM-EXP BY 2 GIVING PM-EXP
    END-PERFORM.

DO-SQRT.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    MOVE "N" TO K-STICKY
    MOVE A-S TO K-S
    EVALUATE TRUE
        WHEN A-CLS = "Q"
            PERFORM PACK-NAN
        WHEN A-CLS = "Z"
            *> sqrt(-0) = -0
            PERFORM PACK-ZERO
        WHEN A-S = 1
            PERFORM PACK-NAN
        WHEN A-CLS = "I"
            PERFORM PACK-INF
        WHEN OTHER
            IF FUNCTION MOD(A-E, 2) NOT = 0
                COMPUTE A-M = A-M * 2
                SUBTRACT 1 FROM A-E
            END-IF
            *> ~114-bit radicand -> ~57-bit root: room for rounding
            COMPUTE IS-N = A-M * POW2(61)
            PERFORM ISQRT
            MOVE IS-X TO K-M
            IF IS-X * IS-X NOT = IS-N
                MOVE "Y" TO K-STICKY
            END-IF
            COMPUTE K-E = (A-E - 60) / 2
            PERFORM PACK
    END-EVALUATE
    MOVE K-BITS TO FOP-R.

*> IS-X = floor(sqrt(IS-N)), Newton's method from above
ISQRT.
    MOVE IS-N TO BL-X
    PERFORM BITLEN
    COMPUTE PI = (BL-N + 1) / 2
    MOVE POW2(PI + 1) TO IS-X
    PERFORM FOREVER
        DIVIDE IS-N BY IS-X GIVING T
        COMPUTE IS-Y = IS-X + T
        DIVIDE IS-Y BY 2 GIVING IS-Y
        IF IS-Y >= IS-X
            EXIT PERFORM
        END-IF
        MOVE IS-Y TO IS-X
    END-PERFORM.

*> floor/ceil/trunc/round/rint: split |A| into integer part X and the
*> fraction R (scaled by 2^SH), nudge X by the mode, keep the sign.
DO-ROUND.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    MOVE FOP-A TO FOP-R
    IF A-CLS NOT = "N" OR A-E >= 0
        *> zero, inf, NaN, or already an integer
        EXIT PARAGRAPH
    END-IF
    COMPUTE SH = 0 - A-E
    IF SH > 126
        MOVE 0 TO X
        MOVE A-M TO R
        MOVE 1 TO HALF
        PERFORM VARYING PI FROM 1 BY 1 UNTIL PI > 126
            ADD HALF TO HALF
        END-PERFORM
    ELSE
        DIVIDE A-M BY POW2(SH + 1) GIVING X REMAINDER R
        MOVE POW2(SH) TO HALF
    END-IF
    EVALUATE FOP-OP
        WHEN "FLR"
            IF A-S = 1 AND R NOT = 0 ADD 1 TO X END-IF
        WHEN "CEI"
            IF A-S = 0 AND R NOT = 0 ADD 1 TO X END-IF
        WHEN "RND"
            IF R >= HALF ADD 1 TO X END-IF
        WHEN "RNE"
            IF R > HALF OR (R = HALF AND FUNCTION MOD(X, 2) = 1)
                ADD 1 TO X
            END-IF
    END-EVALUATE
    MOVE A-S TO K-S
    MOVE "N" TO K-STICKY
    IF X = 0
        PERFORM PACK-ZERO
    ELSE
        MOVE X TO K-M
        MOVE 0 TO K-E
        PERFORM PACK
    END-IF
    MOVE K-BITS TO FOP-R.

*> =====================================================================
*> Comparison
*> =====================================================================
*> For non-NaN values, the magnitude bits order exactly like the values,
*> so a signed "key" (+mag or -mag; both zeros -> 0) compares correctly.
DO-CMP.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    PERFORM UNPACK-B
    IF A-CLS = "Q" OR B-CLS = "Q"
        MOVE "Y" TO UNORD
    ELSE
        MOVE "N" TO UNORD
    END-IF
    MOVE FOP-A TO UP-BITS
    PERFORM CMP-KEY
    MOVE U TO KA
    MOVE FOP-B TO UP-BITS
    PERFORM CMP-KEY
    MOVE U TO KB
    MOVE "N" TO CMP-RES
    EVALUATE FOP-PRED
        WHEN "tru"
            MOVE "Y" TO CMP-RES
        WHEN "fal"
            MOVE "N" TO CMP-RES
        WHEN "ord"
            IF UNORD = "N" MOVE "Y" TO CMP-RES END-IF
        WHEN "uno"
            IF UNORD = "Y" MOVE "Y" TO CMP-RES END-IF
        WHEN OTHER
            IF UNORD = "Y"
                IF FOP-PRED(1:1) = "u" MOVE "Y" TO CMP-RES END-IF
            ELSE
                EVALUATE FOP-PRED(2:2)
                    WHEN "eq" IF KA =  KB MOVE "Y" TO CMP-RES END-IF
                    WHEN "ne" IF KA NOT = KB MOVE "Y" TO CMP-RES END-IF
                    WHEN "gt" IF KA >  KB MOVE "Y" TO CMP-RES END-IF
                    WHEN "ge" IF KA >= KB MOVE "Y" TO CMP-RES END-IF
                    WHEN "lt" IF KA <  KB MOVE "Y" TO CMP-RES END-IF
                    WHEN "le" IF KA <= KB MOVE "Y" TO CMP-RES END-IF
                END-EVALUATE
            END-IF
    END-EVALUATE
    IF CMP-RES = "Y"
        MOVE 1 TO FOP-R
    ELSE
        MOVE 0 TO FOP-R
    END-IF.

CMP-KEY.
    COMPUTE U = FUNCTION MOD(UP-BITS, POW2(FB-W + 1))
    IF U >= POW2(FB-W)
        COMPUTE U = 0 - (U - POW2(FB-W))
    END-IF.

*> =====================================================================
*> Conversions
*> =====================================================================
INT-TO-FLOAT.
    MOVE FOP-W TO FB-W
    MOVE "N" TO K-STICKY
    IF FOP-OP = "U2F"
        COMPUTE X = FUNCTION MOD(FOP-A, POW2(FOP-W2 + 1))
    ELSE
        MOVE FOP-A TO X
        *> i1 is held as 0/1, but as a SIGNED 1-bit number true is -1
        IF FOP-W2 = 1 AND X = 1
            MOVE -1 TO X
        END-IF
    END-IF
    EVALUATE TRUE
        WHEN X = 0
            MOVE 0 TO K-S
            PERFORM PACK-ZERO
        WHEN X < 0
            MOVE 1 TO K-S
            COMPUTE K-M = 0 - X
            MOVE 0 TO K-E
            PERFORM PACK
        WHEN OTHER
            MOVE 0 TO K-S
            MOVE X TO K-M
            MOVE 0 TO K-E
            PERFORM PACK
    END-EVALUATE
    MOVE K-BITS TO FOP-R.

*> Truncates toward zero. NaN, infinity and out-of-range are undefined
*> behaviour in C (poison in LLVM); we answer 0, quietly-ish.
FLOAT-TO-INT.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    MOVE 0 TO X
    IF A-CLS = "N"
        EVALUATE TRUE
            WHEN A-E > 70
                MOVE 0 TO X
            WHEN A-E >= 0
                COMPUTE X = A-M * POW2(A-E + 1)
            WHEN 0 - A-E > 126
                MOVE 0 TO X
            WHEN OTHER
                DIVIDE A-M BY POW2(1 - A-E) GIVING X
        END-EVALUATE
        IF A-S = 1
            COMPUTE X = 0 - X
        END-IF
    END-IF
    IF FOP-W2 = 1
        COMPUTE FOP-R = FUNCTION MOD(X, 2)
    ELSE
        COMPUTE FOP-R = FUNCTION MOD(X + POW2(FOP-W2), POW2(FOP-W2 + 1))
                      - POW2(FOP-W2)
    END-IF.

*> fpext / fptrunc
CONVERT.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    MOVE FOP-W2 TO FB-W
    MOVE A-S TO K-S
    MOVE "N" TO K-STICKY
    EVALUATE A-CLS
        WHEN "Q"
            PERFORM PACK-NAN
        WHEN "I"
            PERFORM PACK-INF
        WHEN "Z"
            PERFORM PACK-ZERO
        WHEN OTHER
            MOVE A-M TO K-M
            MOVE A-E TO K-E
            PERFORM PACK
    END-EVALUATE
    MOVE K-BITS TO FOP-R.

*> =====================================================================
*> printf("%.Nf") for a double: round(|A| * 10^N) exactly, then digits.
*> Exact while the scaled value fits in 38 digits; past that we print
*> a marker rather than a wrong number (rule 5: fail loudly).
*> =====================================================================
DO-FIXED.
    MOVE 64 TO FB-W
    PERFORM UNPACK-A
    MOVE FOP-W2 TO FX-PREC
    IF FX-PREC > 20
        MOVE 20 TO FX-PREC
    END-IF
    MOVE SPACES TO FOP-TXT
    MOVE 1 TO FX-PTR
    IF A-S = 1 AND A-CLS NOT = "Q"
        STRING "-" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FX-PTR
    END-IF
    EVALUATE A-CLS
        WHEN "Q"
            STRING "nan" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FX-PTR
        WHEN "I"
            STRING "inf" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FX-PTR
        WHEN OTHER
            PERFORM FIXED-DIGITS
    END-EVALUATE
    COMPUTE FOP-TLEN = FX-PTR - 1.

FIXED-DIGITS.
    MOVE 1 TO FX-T10
    PERFORM FX-PREC TIMES
        MULTIPLY 10 BY FX-T10
    END-PERFORM
    MOVE 0 TO X
    IF A-CLS = "N"
        COMPUTE Y = A-M * FX-T10
        IF A-E >= 0
            MOVE Y TO BL-X
            PERFORM BITLEN
            IF BL-N + A-E > 125
                STRING "(cobolc: too large for %f)" DELIMITED BY SIZE
                       INTO FOP-TXT WITH POINTER FX-PTR
                EXIT PARAGRAPH
            END-IF
            COMPUTE X = Y * POW2(A-E + 1)
        ELSE
            COMPUTE SH = 0 - A-E
            IF SH > 126
                MOVE 0 TO X
            ELSE
                DIVIDE Y BY POW2(SH + 1) GIVING X REMAINDER R
                MOVE POW2(SH) TO HALF
                IF R > HALF OR (R = HALF AND FUNCTION MOD(X, 2) = 1)
                    ADD 1 TO X
                END-IF
            END-IF
        END-IF
    END-IF
    *> X = the digits, with FX-PREC of them after the point
    MOVE X TO FX-DIG
    MOVE 38 TO FX-FIRST
    PERFORM VARYING FX-I FROM 1 BY 1 UNTIL FX-I > 38
        IF FX-DIGX(FX-I:1) NOT = "0"
            MOVE FX-I TO FX-FIRST
            EXIT PERFORM
        END-IF
    END-PERFORM
    *> always at least one digit before the point
    IF FX-FIRST > 38 - FX-PREC
        COMPUTE FX-FIRST = 38 - FX-PREC
    END-IF
    COMPUTE FX-INT = 38 - FX-PREC - FX-FIRST + 1
    STRING FX-DIGX(FX-FIRST:FX-INT) DELIMITED BY SIZE
           INTO FOP-TXT WITH POINTER FX-PTR
    IF FX-PREC > 0
        STRING "." DELIMITED BY SIZE
               FX-DIGX(38 - FX-PREC + 1:FX-PREC) DELIMITED BY SIZE
               INTO FOP-TXT WITH POINTER FX-PTR
    END-IF.
END PROGRAM RT-SOFTFLOAT.
