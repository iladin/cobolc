>>SOURCE FORMAT IS FREE
*> The adapter: a C function on one side (CC-ARG, CC-RET, CC-MEM), a
*> COBOL CALL on the other. 55_legacy_call.cbl is the legacy program; it
*> gets real COBOL parameters: BY REFERENCE a slice of C's memory (a C
*> pointer p is CC-MEM(p + 1:len)), BY VALUE a binary item, RETURNING.
*>
*> int price_order(struct order *, struct rates *, int tax_bp, char *disc,
*>                 unsigned char *region, char *total, unsigned char *tax,
*>                 char *msg, short *lines, long long *check)
IDENTIFICATION DIVISION.
PROGRAM-ID. PRICE-ORDER AS "c_price_order".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 TAX-N  PIC S9(9) COMP-5.
01 RC-N   PIC S9(9) COMP-5.
PROCEDURE DIVISION.
    MOVE CC-ARG(3) TO TAX-N
    *> ten arguments: the measured call surface is 4-7 typically, 8+ often
    CALL "LEGACY-PRICE" USING
        BY REFERENCE CC-MEM(CC-ARG(1) + 1:21)   *> ORDER-REC, a group
                     CC-MEM(CC-ARG(2) + 1:34)   *> RATE-TABLE, OCCURS 4
        BY VALUE     TAX-N                      *> PIC S9(9) COMP-5
        BY REFERENCE CC-MEM(CC-ARG(4) + 1:1)    *> DISC-FLAG
                     CC-MEM(CC-ARG(5) + 1:2)    *> REGION, COMP: big-endian
                     CC-MEM(CC-ARG(6) + 1:11)   *> OUT-TOTAL, zoned decimal
                     CC-MEM(CC-ARG(7) + 1:5)    *> OUT-TAX, packed
                     CC-MEM(CC-ARG(8) + 1:24)   *> OUT-MSG
                     CC-MEM(CC-ARG(9) + 1:2)    *> OUT-LINES, COMP-5: native
                     CC-MEM(CC-ARG(10) + 1:8)   *> OUT-CHECK, COMP-5: native
        RETURNING RC-N
    END-CALL
    MOVE RC-N TO CC-RET
    GOBACK.
END PROGRAM PRICE-ORDER.
