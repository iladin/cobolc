>>SOURCE FORMAT IS FREE
*> The executable's entry point. It is compiled with -x on its own, so
*> GnuCOBOL's 31-character limit on program names (which -x enforces)
*> never touches the generated code, which uses full C names up to 63.
IDENTIFICATION DIVISION.
PROGRAM-ID. COBOLC-MAIN.
PROCEDURE DIVISION.
    CALL "cobolc_start"
    STOP RUN.
END PROGRAM COBOLC-MAIN.
