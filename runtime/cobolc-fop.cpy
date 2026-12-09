*> =================================================================
*> cobolc-fop.cpy -- the parameter block for cobolc_fop (softfloat).
*> Level-05 items only: COPY it under your own 01, e.g.
*>     01 FOP-BLOCK.
*>        COPY "cobolc-fop.cpy".
*> =================================================================
    05 FOP-OP                PIC X(3).
    05 FOP-PRED              PIC X(3).
    05 FOP-W                 USAGE BINARY-LONG SIGNED.
    05 FOP-W2                USAGE BINARY-LONG SIGNED.
    05 FOP-A                 USAGE BINARY-DOUBLE SIGNED.
    05 FOP-B                 USAGE BINARY-DOUBLE SIGNED.
    05 FOP-R                 USAGE BINARY-DOUBLE SIGNED.
    05 FOP-TLEN              USAGE BINARY-LONG SIGNED.
    05 FOP-TXT               PIC X(512).
    05 FOP-AQ                PIC X(16).
