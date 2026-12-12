>>SOURCE FORMAT IS FREE
*> void vendor_post(struct post *): the adapter for 56_vendor_layout.cbl.
*> The adapter itself is built with c2cob's own settings; only the .cbl
*> carries the vendor's. The record is C's memory either way.
IDENTIFICATION DIVISION.
PROGRAM-ID. VENDOR-POST-ADAPTER AS "c_vendor_post".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    CALL "VENDOR-POST" USING BY REFERENCE CC-MEM(CC-ARG(1) + 1:18)
    GOBACK.
END PROGRAM VENDOR-POST-ADAPTER.
