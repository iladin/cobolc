      * c2cob-cobc: -fixed -fsign=EBCDIC -fnotrunc -fbinary-size=2-4-8
      *----------------------------------------------------------------*
      * The same kind of legacy program, built with a vendor's settings
      * (the audit's A/C recipes name SIGN=EBCDIC and NOTRUNC):
      *   -fsign=EBCDIC         a signed display number overpunches its
      *                         last digit the mainframe way, even in
      *                         ASCII: +0..+9 are { A-I, -0..-9 are } J-R
      *   -fnotrunc             binary items keep what fits in their
      *                         bytes, not just their PICTURE's digits
      *   -fbinary-size=2-4-8   PIC 99 COMP takes 2 bytes, not 1
      * 56_vendor_layout.c lays the record out for exactly these.
      *----------------------------------------------------------------*
       IDENTIFICATION DIVISION.
       PROGRAM-ID. VENDOR-POST.
       DATA DIVISION.
       LINKAGE SECTION.
       01  POST-REC.
           05  PR-QTY            PIC S9(5).
           05  PR-BAL            PIC S9(7)V99.
           05  PR-COUNT          PIC 99           COMP.
           05  PR-SCALED         PIC 9(4)         COMP.
       PROCEDURE DIVISION USING POST-REC.
       POST-PARA.
           COMPUTE PR-BAL = PR-BAL + PR-QTY
           ADD 1 TO PR-COUNT
           COMPUTE PR-SCALED = PR-SCALED * 3
           GOBACK.
       END PROGRAM VENDOR-POST.
