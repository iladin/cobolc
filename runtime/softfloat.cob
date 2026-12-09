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
*>   FRX                  frexp(A): R = mantissa, W2 = exponent
*>   FIX SCI GEN          printf %f %e %g of the double A, precision W2
*>                        (-1: the default), PRED(1:1) "#" for the alt
*>                        form, (2:1) "U" for upper case -> TXT without
*>                        its sign; R = sign bit + 2 if not finite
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
*> %f %e %g formatting: an exact decimal bignum, limbs of 10^9, little-
*> endian. Row 1 is the numerator (then the remainder), row 2 the
*> quotient, rows 3 and 4 scratch. 600 limbs = 5,400 digits: enough for
*> long double's extremes too (2^16384 has 4,933 digits).
01 BN-ROWS.
   05 BN-ROW OCCURS 4.
      10 BN-N               BINARY-LONG.
      10 BN-L               PIC S9(18) COMP-3 OCCURS 600.
01 BN-X                  BINARY-LONG.
01 BN-Y                  BINARY-LONG.
01 BN-I                  BINARY-LONG.
01 BN-P                  BINARY-LONG.
01 BN-CH                 BINARY-LONG.
01 BN-K                  PIC S9(18) COMP-3.
01 BN-C                  PIC S9(38) COMP-3.
01 BN-T                  PIC S9(38) COMP-3.
01 BN-CMP                PIC X.
01 BN-BASE               PIC S9(18) COMP-3 VALUE 1000000000.
01 BN-NINE               PIC 9(9).
01 BN-TOP                PIC Z(8)9.
01 T10-TABLE.
   05 T10                PIC S9(18) COMP-3 OCCURS 13.
01 FM-P2D                BINARY-LONG.
01 FM-P5D                BINARY-LONG.
01 FM-P10D               BINARY-LONG.
01 FM-S10                BINARY-LONG.
01 FM-M                  BINARY-LONG.
01 FM-X                  BINARY-LONG.
01 FM-E2                 BINARY-LONG.
01 FM-TRY                BINARY-LONG.
01 FM-PREC               BINARY-LONG.
01 FM-P1                 BINARY-LONG.
01 FM-INT                BINARY-LONG.
01 FM-FRAC               BINARY-LONG.
01 FM-Z                  BINARY-LONG.
01 FM-I                  BINARY-LONG.
01 FM-PTR                BINARY-LONG.
01 FM-ALT                PIC X.
01 FM-DS                 PIC X(6000).
01 FM-DL                 BINARY-LONG.
01 FM-EXP                PIC 9(5).
01 FM-FR                 PIC X(6000).
01 FM-BYTE               BINARY-LONG.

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
        MOVE 1 TO T10(1)
        PERFORM VARYING PI FROM 2 BY 1 UNTIL PI > 13
            COMPUTE T10(PI) = T10(PI - 1) * 10
        END-PERFORM
        MOVE "Y" TO INIT-DONE
    END-IF
    EVALUATE FOP-OP
        WHEN "ADD" WHEN "SUB" WHEN "MUL" WHEN "DIV" WHEN "REM"
            PERFORM BINARY-OP
        WHEN "SQR"
            PERFORM DO-SQRT
        WHEN "FRX"
            PERFORM DO-FREXP
        WHEN "CMP"
            PERFORM DO-CMP
        WHEN "S2F" WHEN "U2F"
            PERFORM INT-TO-FLOAT
        WHEN "F2S" WHEN "F2U"
            PERFORM FLOAT-TO-INT
        WHEN "CNV"
            PERFORM CONVERT
        WHEN "FIX" WHEN "SCI" WHEN "GEN"
            PERFORM DO-FORMAT
        WHEN "FLR" WHEN "CEI" WHEN "TRC" WHEN "RND" WHEN "RNE"
            PERFORM DO-ROUND
        WHEN OTHER
            DISPLAY "cobolc_fop: unknown op " FOP-OP UPON SYSERR
            MOVE 134 TO RETURN-CODE
            STOP RUN
    END-EVALUATE
    GOBACK.

*> frexp: A = m * 2^e, |m| in [0.5, 1) -> R = m, W2 = e. Zero, inf and
*> nan come back as they are, with e = 0. Exact: only the exponent moves.
DO-FREXP.
    MOVE FOP-W TO FB-W
    PERFORM UNPACK-A
    MOVE FOP-A TO FOP-R
    MOVE 0 TO FOP-W2
    IF A-CLS = "N"
        MOVE A-S TO K-S
        MOVE A-M TO K-M
        COMPUTE K-E = 0 - FB-P
        MOVE "N" TO K-STICKY
        PERFORM PACK
        MOVE K-BITS TO FOP-R
        COMPUTE FOP-W2 = A-E + FB-P
    END-IF.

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
*> printf %f %e %g, exactly. |A| = M * 2^E. Each conversion wants some
*> integer round(|A| * 10^S) (half to even, on the exact value): S is the
*> precision for %f, and precision - X for %e, X being the decimal
*> exponent. That is a ratio of a numerator and powers of 2, 5 and 10,
*> done in the bignum below: no FLOAT-LONG, no 38-digit ceiling.
*> =====================================================================
DO-FORMAT.
    IF FOP-W = 128
        PERFORM UNPACK-Q
    ELSE
        MOVE 64 TO FB-W
        PERFORM UNPACK-A
    END-IF
    MOVE SPACES TO FOP-TXT
    MOVE 1 TO FM-PTR
    MOVE A-S TO FOP-R
    MOVE FOP-W2 TO FM-PREC
    IF FM-PREC < 0
        MOVE 6 TO FM-PREC
    END-IF
    MOVE "N" TO FM-ALT
    IF FOP-PRED(1:1) = "#"
        MOVE "Y" TO FM-ALT
    END-IF
    EVALUATE TRUE
        WHEN A-CLS = "Q"
            ADD 2 TO FOP-R
            STRING "nan" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        WHEN A-CLS = "I"
            ADD 2 TO FOP-R
            STRING "inf" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        WHEN FM-PREC > 150
            *> rule 5: a marker, not a wrong number
            STRING "(cobolc: printf precision over 150)" DELIMITED BY SIZE
                   INTO FOP-TXT WITH POINTER FM-PTR
        WHEN OTHER
            IF A-CLS = "Z"
                MOVE 0 TO A-M A-E
            END-IF
            EVALUATE FOP-OP
                WHEN "FIX" PERFORM FMT-FIXED
                WHEN "SCI" PERFORM FMT-SCI
                WHEN OTHER PERFORM FMT-GEN
            END-EVALUATE
    END-EVALUATE
    COMPUTE FOP-TLEN = FM-PTR - 1
    IF FOP-PRED(2:1) = "U"
        INSPECT FOP-TXT(1:FOP-TLEN) CONVERTING "einfa" TO "EINFA"
    END-IF.

*> FOP-AQ, 16 bytes of IEEE binary128 (long double), little-endian ->
*> A-CLS, A-S, A-M, A-E (|A| = M * 2^E; subnormals are left unnormalized)
UNPACK-Q.
    MOVE 0 TO A-S A-M A-E
    COMPUTE FM-BYTE = FUNCTION ORD(FOP-AQ(16:1)) - 1
    IF FM-BYTE >= 128
        MOVE 1 TO A-S
        SUBTRACT 128 FROM FM-BYTE
    END-IF
    COMPUTE FM-I = FM-BYTE * 256 + FUNCTION ORD(FOP-AQ(15:1)) - 1
    PERFORM VARYING FM-Z FROM 14 BY -1 UNTIL FM-Z < 1
        COMPUTE A-M = A-M * 256 + FUNCTION ORD(FOP-AQ(FM-Z:1)) - 1
    END-PERFORM
    EVALUATE TRUE
        WHEN FM-I = 32767 AND A-M = 0
            MOVE "I" TO A-CLS
        WHEN FM-I = 32767
            MOVE "Q" TO A-CLS
        WHEN FM-I = 0 AND A-M = 0
            MOVE "Z" TO A-CLS
        WHEN FM-I = 0
            MOVE "N" TO A-CLS
            COMPUTE A-E = 1 - 16383 - 112
        WHEN OTHER
            MOVE "N" TO A-CLS
            COMPUTE A-M = A-M + POW2(113)
            COMPUTE A-E = FM-I - 16383 - 112
    END-EVALUATE.

*> %f: round(|A| * 10^P), then a point P digits from the right
FMT-FIXED.
    MOVE FM-PREC TO FM-S10
    PERFORM SCALED-DIGITS
    IF FM-DL + 2 > 500
        *> 512 bytes of result (long double reaches 4,933 integer digits)
        STRING "(cobolc: %f result over 500 characters)" DELIMITED BY SIZE
               INTO FOP-TXT WITH POINTER FM-PTR
        EXIT PARAGRAPH
    END-IF
    IF FM-DL <= FM-PREC
        *> fewer digits than the precision: zeros in front, one before the point
        COMPUTE FM-Z = FM-PREC + 1 - FM-DL
        MOVE FM-DS(1:FM-DL) TO FM-FR
        MOVE ALL "0" TO FM-DS(1:FM-Z)
        MOVE FM-FR(1:FM-DL) TO FM-DS(FM-Z + 1:FM-DL)
        ADD FM-Z TO FM-DL
    END-IF
    COMPUTE FM-INT = FM-DL - FM-PREC
    STRING FM-DS(1:FM-INT) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    IF FM-PREC > 0 OR FM-ALT = "Y"
        STRING "." DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    END-IF
    IF FM-PREC > 0
        STRING FM-DS(FM-INT + 1:FM-PREC) DELIMITED BY SIZE
               INTO FOP-TXT WITH POINTER FM-PTR
    END-IF.

*> %e: P + 1 significant digits and the exponent X
FMT-SCI.
    PERFORM SCI-DIGITS
    STRING FM-DS(1:1) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    IF FM-PREC > 0 OR FM-ALT = "Y"
        STRING "." DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    END-IF
    IF FM-PREC > 0
        STRING FM-DS(2:FM-PREC) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    END-IF
    PERFORM PUT-EXPONENT.

PUT-EXPONENT.
    IF FM-X < 0
        STRING "e-" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        COMPUTE FM-EXP = 0 - FM-X
    ELSE
        STRING "e+" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        MOVE FM-X TO FM-EXP
    END-IF
    *> at least two digits (long double's go to 4,966)
    EVALUATE TRUE
        WHEN FM-EXP >= 1000
            STRING FM-EXP(2:4) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        WHEN FM-EXP >= 100
            STRING FM-EXP(3:3) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        WHEN OTHER
            STRING FM-EXP(4:2) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    END-EVALUATE.

*> %g: P significant digits (0 means 1). Style e if X < -4 or X >= P,
*> else style f with P - 1 - X decimals; trailing zeros go, unless "#".
FMT-GEN.
    IF FM-PREC = 0
        MOVE 1 TO FM-PREC
    END-IF
    MOVE FM-PREC TO FM-P1
    SUBTRACT 1 FROM FM-PREC
    PERFORM SCI-DIGITS
    *> FM-DS: FM-P1 digits, d.ddd * 10^FM-X
    IF FM-X < -4 OR FM-X >= FM-P1
        COMPUTE FM-FRAC = FM-P1 - 1
        MOVE FM-DS(2:) TO FM-FR
        PERFORM STRIP-ZEROS
        STRING FM-DS(1:1) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
        PERFORM PUT-FRACTION
        PERFORM PUT-EXPONENT
    ELSE
        IF FM-X >= 0
            COMPUTE FM-INT = FM-X + 1
            STRING FM-DS(1:FM-INT) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
            COMPUTE FM-FRAC = FM-P1 - FM-INT
            MOVE SPACES TO FM-FR
            IF FM-FRAC > 0
                MOVE FM-DS(FM-INT + 1:FM-FRAC) TO FM-FR
            END-IF
        ELSE
            STRING "0" DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
            COMPUTE FM-Z = 0 - FM-X - 1
            COMPUTE FM-FRAC = FM-Z + FM-P1
            MOVE ALL "0" TO FM-FR(1:FM-FRAC)
            MOVE FM-DS(1:FM-P1) TO FM-FR(FM-Z + 1:FM-P1)
        END-IF
        PERFORM STRIP-ZEROS
        PERFORM PUT-FRACTION
    END-IF.

*> FM-FR(1:FM-FRAC) loses its trailing zeros, unless "#"
STRIP-ZEROS.
    IF FM-ALT = "N"
        PERFORM UNTIL FM-FRAC = 0
            IF FM-FR(FM-FRAC:1) NOT = "0"
                EXIT PERFORM
            END-IF
            SUBTRACT 1 FROM FM-FRAC
        END-PERFORM
    END-IF.

PUT-FRACTION.
    IF FM-FRAC > 0 OR FM-ALT = "Y"
        STRING "." DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    END-IF
    IF FM-FRAC > 0
        STRING FM-FR(1:FM-FRAC) DELIMITED BY SIZE INTO FOP-TXT WITH POINTER FM-PTR
    END-IF.

*> FM-DS := FM-PREC + 1 digits of |A|, FM-X its decimal exponent. Guess X
*> from the binary exponent (M has 53 bits), then fix it: too many digits
*> (or a round-up to 10^(P+1)) means X was one too small.
SCI-DIGITS.
    IF A-CLS = "Z"
        MOVE 0 TO FM-X
        COMPUTE FM-DL = FM-PREC + 1
        MOVE ALL "0" TO FM-DS(1:FM-DL)
        EXIT PARAGRAPH
    END-IF
    MOVE A-M TO BL-X
    PERFORM BITLEN
    COMPUTE FM-E2 = A-E + BL-N - 1
    COMPUTE FM-X = FUNCTION INTEGER(FM-E2 * 0.30102999566398)
    PERFORM VARYING FM-TRY FROM 1 BY 1 UNTIL FM-TRY > 4
        COMPUTE FM-S10 = FM-PREC - FM-X
        PERFORM SCALED-DIGITS
        EVALUATE TRUE
            WHEN FM-DL > FM-PREC + 1
                ADD 1 TO FM-X
            WHEN FM-DL < FM-PREC + 1
                SUBTRACT 1 FROM FM-X
            WHEN OTHER
                EXIT PERFORM
        END-EVALUATE
    END-PERFORM.

*> FM-DS/FM-DL := the digits of round(M * 2^E * 10^FM-S10). Powers of 2
*> in the numerator cancel against 10s in the denominator and back, so
*> the bignum stays as small as the answer allows.
SCALED-DIGITS.
    MOVE 1 TO BN-X
    MOVE A-M TO BN-C
    PERFORM BN-SET-BIG
    MOVE 0 TO FM-P2D FM-P5D FM-P10D
    IF FM-S10 >= 0
        IF A-E >= 0
            MOVE A-E TO BN-P
            PERFORM BN-MUL-P2
            MOVE FM-S10 TO BN-P
            PERFORM BN-MUL-P10
        ELSE
            *> 10^S / 2^-E = 5^m * 10^(S - m) / 2^(-E - m), m = min(S, -E)
            COMPUTE FM-M = FUNCTION MIN(FM-S10, 0 - A-E)
            MOVE FM-M TO BN-P
            PERFORM BN-MUL-P5
            COMPUTE BN-P = FM-S10 - FM-M
            PERFORM BN-MUL-P10
            COMPUTE FM-P2D = 0 - A-E - FM-M
        END-IF
    ELSE
        IF A-E >= 0
            *> 2^E / 10^-S = 2^(E - m) / (5^m * 10^(-S - m)), m = min(E, -S)
            COMPUTE FM-M = FUNCTION MIN(A-E, 0 - FM-S10)
            COMPUTE BN-P = A-E - FM-M
            PERFORM BN-MUL-P2
            MOVE FM-M TO FM-P5D
            COMPUTE FM-P10D = 0 - FM-S10 - FM-M
        ELSE
            COMPUTE FM-P2D = 0 - A-E
            COMPUTE FM-P10D = 0 - FM-S10
        END-IF
    END-IF
    PERFORM ROUND-RATIO
    MOVE 2 TO BN-X
    PERFORM BN-TO-DIGITS.

*> row 2 := row 1 / (2^P2D * 5^P5D * 10^P10D), rounded half to even.
*> Floor by small divisions, then the remainder, doubled, against the
*> denominator. Row 1 is spent.
ROUND-RATIO.
    MOVE BN-ROW(1) TO BN-ROW(2)
    IF FM-P2D = 0 AND FM-P5D = 0 AND FM-P10D = 0
        EXIT PARAGRAPH
    END-IF
    MOVE 2 TO BN-X
    PERFORM BN-DIV-DEN
    MOVE BN-ROW(2) TO BN-ROW(3)
    MOVE 3 TO BN-X
    PERFORM BN-MUL-DEN
    MOVE 1 TO BN-X
    MOVE 3 TO BN-Y
    PERFORM BN-SUB
    MOVE 2 TO BN-K
    PERFORM BN-MULS
    MOVE 4 TO BN-X
    MOVE 1 TO BN-K
    PERFORM BN-SET
    PERFORM BN-MUL-DEN
    MOVE 1 TO BN-X
    MOVE 4 TO BN-Y
    PERFORM BN-COMPARE
    IF BN-CMP = ">" OR (BN-CMP = "=" AND FUNCTION MOD(BN-L(2, 1), 2) = 1)
        MOVE 2 TO BN-X
        MOVE 1 TO BN-K
        PERFORM BN-ADD-SMALL
    END-IF.

BN-MUL-DEN.
    MOVE FM-P2D TO BN-P
    PERFORM BN-MUL-P2
    MOVE FM-P5D TO BN-P
    PERFORM BN-MUL-P5
    MOVE FM-P10D TO BN-P
    PERFORM BN-MUL-P10.

*> floor(floor(n / a) / b) = floor(n / (a * b)), so chunk by chunk
BN-DIV-DEN.
    MOVE FM-P2D TO BN-P
    PERFORM UNTIL BN-P = 0
        COMPUTE BN-CH = FUNCTION MIN(BN-P, 29)
        MOVE POW2(BN-CH + 1) TO BN-K
        PERFORM BN-DIVS
        SUBTRACT BN-CH FROM BN-P
    END-PERFORM
    MOVE FM-P5D TO BN-P
    PERFORM UNTIL BN-P = 0
        COMPUTE BN-CH = FUNCTION MIN(BN-P, 12)
        COMPUTE BN-K = 5 ** BN-CH
        PERFORM BN-DIVS
        SUBTRACT BN-CH FROM BN-P
    END-PERFORM
    MOVE FM-P10D TO BN-P
    PERFORM UNTIL BN-P = 0
        COMPUTE BN-CH = FUNCTION MIN(BN-P, 9)
        MOVE T10(BN-CH + 1) TO BN-K
        PERFORM BN-DIVS
        SUBTRACT BN-CH FROM BN-P
    END-PERFORM.

BN-MUL-P2.
    PERFORM UNTIL BN-P = 0
        COMPUTE BN-CH = FUNCTION MIN(BN-P, 29)
        MOVE POW2(BN-CH + 1) TO BN-K
        PERFORM BN-MULS
        SUBTRACT BN-CH FROM BN-P
    END-PERFORM.

BN-MUL-P5.
    PERFORM UNTIL BN-P = 0
        COMPUTE BN-CH = FUNCTION MIN(BN-P, 12)
        COMPUTE BN-K = 5 ** BN-CH
        PERFORM BN-MULS
        SUBTRACT BN-CH FROM BN-P
    END-PERFORM.

BN-MUL-P10.
    PERFORM UNTIL BN-P = 0
        COMPUTE BN-CH = FUNCTION MIN(BN-P, 9)
        MOVE T10(BN-CH + 1) TO BN-K
        PERFORM BN-MULS
        SUBTRACT BN-CH FROM BN-P
    END-PERFORM.

*> row BN-X := BN-K (< 10^18)
BN-SET.
    DIVIDE BN-K BY BN-BASE GIVING BN-C REMAINDER BN-L(BN-X, 1)
    MOVE BN-C TO BN-L(BN-X, 2)
    MOVE 2 TO BN-N(BN-X)
    PERFORM BN-TRIM.

*> row BN-X := BN-C (up to 38 digits: a binary128 significand)
BN-SET-BIG.
    MOVE 0 TO BN-N(BN-X)
    PERFORM UNTIL BN-C = 0 AND BN-N(BN-X) > 0
        ADD 1 TO BN-N(BN-X)
        DIVIDE BN-C BY BN-BASE GIVING BN-C REMAINDER BN-L(BN-X, BN-N(BN-X))
    END-PERFORM.

BN-TRIM.
    PERFORM UNTIL BN-N(BN-X) = 1
        IF BN-L(BN-X, BN-N(BN-X)) NOT = 0
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM BN-N(BN-X)
    END-PERFORM.

*> row BN-X *= BN-K (<= 10^9)
BN-MULS.
    MOVE 0 TO BN-C
    PERFORM VARYING BN-I FROM 1 BY 1 UNTIL BN-I > BN-N(BN-X)
        COMPUTE BN-T = BN-L(BN-X, BN-I) * BN-K + BN-C
        DIVIDE BN-T BY BN-BASE GIVING BN-C REMAINDER BN-L(BN-X, BN-I)
    END-PERFORM
    PERFORM UNTIL BN-C = 0
        IF BN-N(BN-X) >= 600
            DISPLAY "cobolc_fop: printf bignum overflow (600 limbs)" UPON SYSERR
            MOVE 134 TO RETURN-CODE
            STOP RUN
        END-IF
        ADD 1 TO BN-N(BN-X)
        DIVIDE BN-C BY BN-BASE GIVING BN-C REMAINDER BN-L(BN-X, BN-N(BN-X))
    END-PERFORM
    PERFORM BN-TRIM.

*> row BN-X := floor(row BN-X / BN-K), BN-K <= 10^9
BN-DIVS.
    MOVE 0 TO BN-C
    PERFORM VARYING BN-I FROM BN-N(BN-X) BY -1 UNTIL BN-I < 1
        COMPUTE BN-T = BN-C * BN-BASE + BN-L(BN-X, BN-I)
        DIVIDE BN-T BY BN-K GIVING BN-L(BN-X, BN-I) REMAINDER BN-C
    END-PERFORM
    PERFORM BN-TRIM.

*> row BN-X += BN-K (< 10^9)
BN-ADD-SMALL.
    MOVE BN-K TO BN-C
    PERFORM VARYING BN-I FROM 1 BY 1 UNTIL BN-C = 0
        IF BN-I > BN-N(BN-X)
            MOVE BN-I TO BN-N(BN-X)
            MOVE 0 TO BN-L(BN-X, BN-I)
        END-IF
        COMPUTE BN-T = BN-L(BN-X, BN-I) + BN-C
        DIVIDE BN-T BY BN-BASE GIVING BN-C REMAINDER BN-L(BN-X, BN-I)
    END-PERFORM.

*> row BN-X -= row BN-Y (row BN-X >= row BN-Y)
BN-SUB.
    MOVE 0 TO BN-C
    PERFORM VARYING BN-I FROM 1 BY 1 UNTIL BN-I > BN-N(BN-X)
        COMPUTE BN-T = BN-L(BN-X, BN-I) - BN-C
        IF BN-I <= BN-N(BN-Y)
            SUBTRACT BN-L(BN-Y, BN-I) FROM BN-T
        END-IF
        MOVE 0 TO BN-C
        IF BN-T < 0
            ADD BN-BASE TO BN-T
            MOVE 1 TO BN-C
        END-IF
        MOVE BN-T TO BN-L(BN-X, BN-I)
    END-PERFORM
    PERFORM BN-TRIM.

*> BN-CMP := "<", "=" or ">" for row BN-X against row BN-Y (both trimmed)
BN-COMPARE.
    MOVE "=" TO BN-CMP
    EVALUATE TRUE
        WHEN BN-N(BN-X) > BN-N(BN-Y) MOVE ">" TO BN-CMP
        WHEN BN-N(BN-X) < BN-N(BN-Y) MOVE "<" TO BN-CMP
        WHEN OTHER
            PERFORM VARYING BN-I FROM BN-N(BN-X) BY -1
                    UNTIL BN-I < 1 OR BN-CMP NOT = "="
                EVALUATE TRUE
                    WHEN BN-L(BN-X, BN-I) > BN-L(BN-Y, BN-I) MOVE ">" TO BN-CMP
                    WHEN BN-L(BN-X, BN-I) < BN-L(BN-Y, BN-I) MOVE "<" TO BN-CMP
                END-EVALUATE
            END-PERFORM
    END-EVALUATE.

*> row BN-X -> FM-DS(1:FM-DL), decimal, no leading zeros ("0" for zero)
BN-TO-DIGITS.
    MOVE BN-L(BN-X, BN-N(BN-X)) TO BN-TOP
    MOVE SPACES TO FM-DS
    MOVE 0 TO FM-Z
    INSPECT BN-TOP TALLYING FM-Z FOR LEADING SPACES
    COMPUTE FM-DL = 9 - FM-Z
    MOVE BN-TOP(FM-Z + 1:FM-DL) TO FM-DS(1:FM-DL)
    PERFORM VARYING BN-I FROM BN-N(BN-X) BY -1 UNTIL BN-I < 2
        MOVE BN-L(BN-X, BN-I - 1) TO BN-NINE
        MOVE BN-NINE TO FM-DS(FM-DL + 1:9)
        ADD 9 TO FM-DL
    END-PERFORM.
END PROGRAM RT-SOFTFLOAT.
