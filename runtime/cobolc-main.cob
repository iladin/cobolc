>>SOURCE FORMAT IS FREE
*> The executable's entry point. It is compiled with -x on its own, so
*> GnuCOBOL's 31-character limit on program names (which -x enforces)
*> never touches the generated code, which uses full C names up to 63.
*>
*> It also raises the stack limit. Every C call is a COBOL CALL, and cobc's
*> C for a big function (Lua's interpreter loop is 30,000 lines) has a big
*> stack frame, so C recursion that native code does in 8 MB needs more.
*> Lua's coroutine.lua and errors.lua (C-stack-overflow tests) segfaulted.
*> Raising the soft limit lets the main thread's stack keep growing (into
*> the gap the kernel left below it at exec, 128 MB or more).
IDENTIFICATION DIVISION.
PROGRAM-ID. COBOLC-MAIN.
DATA DIVISION.
WORKING-STORAGE SECTION.
*> struct rlimit { rlim_t rlim_cur, rlim_max; } on x86-64/arm64 Linux
01 RLIM.
   05 RLIM-CUR  USAGE BINARY-DOUBLE UNSIGNED.
   05 RLIM-MAX  USAGE BINARY-DOUBLE UNSIGNED.
01 RLIMIT-STACK USAGE BINARY-LONG VALUE 3.
PROCEDURE DIVISION.
    CALL "getrlimit" USING BY VALUE RLIMIT-STACK BY REFERENCE RLIM
    IF RETURN-CODE = 0 AND RLIM-CUR < RLIM-MAX
        MOVE RLIM-MAX TO RLIM-CUR
        CALL "setrlimit" USING BY VALUE RLIMIT-STACK BY REFERENCE RLIM
    END-IF
    CALL "cobolc_start"
    STOP RUN.
END PROGRAM COBOLC-MAIN.
