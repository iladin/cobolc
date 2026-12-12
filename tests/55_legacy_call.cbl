      * c2cob-cobc: -fixed
      *----------------------------------------------------------------*
      * A COBOL program the way the old ones are written: fixed format,
      * columns 8-72, no "c_" name, no idea that C exists. It takes its
      * order as a group, its rates as a table of records, one argument
      * BY VALUE, ten parameters in all, and answers in RETURN-CODE,
      * which the caller's CALL ... RETURNING receives. (GnuCOBOL 3.1
      * has no PROCEDURE DIVISION ... RETURNING for programs.)
      * 55_legacy_call.cob is the adapter that lets C call it; this file
      * must compile exactly as a mainframe shop would have left it.
      *----------------------------------------------------------------*
       IDENTIFICATION DIVISION.
       PROGRAM-ID. LEGACY-PRICE.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
       01  WS-IX                 PIC 9(2)         COMP-5.
       01  WS-PCT                PIC 9V999        VALUE ZERO.
       01  WS-NET                PIC S9(9)V99     COMP-3.
       01  WS-REGION-ED          PIC Z9.
       01  WS-FOUND              PIC X            VALUE "N".
           88  RATE-FOUND                         VALUE "Y".
       LINKAGE SECTION.
       01  ORDER-REC.
           05  ORD-ID            PIC 9(6).
           05  ORD-QTY           PIC S9(5).
           05  ORD-PRICE         PIC S9(7)V99     COMP-3.
           05  ORD-CODE          PIC X(4).
           05  FILLER            PIC X.
       01  RATE-TABLE.
           05  RT-COUNT          PIC 99.
           05  RT-ENTRY          OCCURS 4.
               10  RT-CODE       PIC X(4).
               10  RT-PCT        PIC 9V999.
       01  TAX-BP                PIC S9(9)        COMP-5.
       01  DISC-FLAG             PIC X.
           88  DISCOUNTED                         VALUE "Y".
       01  REGION                PIC 9(4)         COMP.
       01  OUT-TOTAL             PIC S9(9)V99.
       01  OUT-TAX               PIC S9(7)V99     COMP-3.
       01  OUT-MSG               PIC X(24).
       01  OUT-LINES             PIC S9(4)        COMP-5.
       01  OUT-CHECK             PIC S9(18)       COMP-5.
       PROCEDURE DIVISION USING ORDER-REC RATE-TABLE
                                BY VALUE TAX-BP
                                BY REFERENCE DISC-FLAG REGION
                                OUT-TOTAL OUT-TAX OUT-MSG OUT-LINES
                                OUT-CHECK.
       MAIN-PARA.
           MOVE SPACES TO OUT-MSG
           MOVE ZERO TO OUT-TOTAL OUT-TAX
           ADD 1 TO OUT-LINES
           MOVE "N" TO WS-FOUND
           PERFORM VARYING WS-IX FROM 1 BY 1
                   UNTIL WS-IX > RT-COUNT OR RATE-FOUND
               IF RT-CODE (WS-IX) = ORD-CODE
                   MOVE RT-PCT (WS-IX) TO WS-PCT
                   MOVE "Y" TO WS-FOUND
               END-IF
           END-PERFORM
           IF NOT RATE-FOUND
               MOVE "NO RATE FOR " TO OUT-MSG
               MOVE ORD-CODE TO OUT-MSG (13:4)
               MOVE 4 TO RETURN-CODE
               GOBACK
           END-IF
           COMPUTE WS-NET = ORD-QTY * ORD-PRICE
           IF DISCOUNTED
               COMPUTE WS-NET ROUNDED = WS-NET * (1 - WS-PCT)
           END-IF
           COMPUTE OUT-TAX ROUNDED = WS-NET * TAX-BP / 10000
           COMPUTE OUT-TOTAL = WS-NET + OUT-TAX
           MOVE REGION TO WS-REGION-ED
           STRING "ORDER " ORD-ID " REGION " WS-REGION-ED
                  DELIMITED BY SIZE INTO OUT-MSG
           END-STRING
           COMPUTE OUT-CHECK = OUT-CHECK * 31 + ORD-ID
           MOVE 0 TO RETURN-CODE
           GOBACK.
       END PROGRAM LEGACY-PRICE.
