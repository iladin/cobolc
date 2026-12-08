>>SOURCE FORMAT IS FREE
*> The ouroboros (ROADMAP 23): this program is compiled by cobc to C, and
*> that C, with all of libcob and GMP, is compiled by cobolc back to COBOL,
*> which cobc compiles to C again. GnuCOBOL's runtime, running as COBOL,
*> runs this.
IDENTIFICATION DIVISION.
PROGRAM-ID. HELLO.
DATA DIVISION.
WORKING-STORAGE SECTION.
01 N     PIC 9(4) VALUE 6.
01 TOTAL PIC 9(6).
PROCEDURE DIVISION.
    COMPUTE TOTAL = N * 7
    DISPLAY "HELLO FROM COBOL, VIA C, VIA COBOL. 6 * 7 = " TOTAL
    MOVE TOTAL TO RETURN-CODE
    STOP RUN.
