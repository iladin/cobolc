>>SOURCE FORMAT IS FREE
*> The JavaScript bridge, in COBOL.
*>
*> JavaScript calls doom_init and doom_tick (WebAssembly exports). DOOM's
*> platform layer (doom_web.c, compiled to COBOL) calls c_js_* with its
*> arguments in CC-ARG; these call JavaScript back with a static CALL,
*> which cobc compiles to a plain C call, which wasm-ld turns into an
*> import from "env". COBOL has been calling things it doesn't understand
*> since 1959. This is just the first time it was a browser.

IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-INIT AS "doom_init".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> what cobolc_start does, minus the STOP RUN: the browser has more
    *> frames to draw, and STOP RUN would end the WebAssembly instance.
    MOVE FUNCTION LENGTH(CC-MEM) TO CC-SP
    CALL "cobolc_init_globals"
    MOVE 0 TO CC-ARG(1)
    MOVE 1020 TO CC-ARG(2)
    CALL "c_main"
    MOVE CC-RET TO RETURN-CODE
    GOBACK.
END PROGRAM WEB-INIT.

IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-TICK AS "doom_tick".
PROCEDURE DIVISION.
    CALL "c_web_tick"
    MOVE 0 TO RETURN-CODE
    GOBACK.
END PROGRAM WEB-TICK.

*> js_frame(uint32_t *framebuffer): a C pointer is an offset into CC-MEM,
*> and JavaScript wants an address in WebAssembly memory, so add where
*> CC-MEM itself lives. (On the host cobc thinks a POINTER is 8 bytes; on
*> wasm32 the low 4 are the address and the rest stay zero.)
IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-FRAME AS "c_js_frame".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 MEM-PTR   USAGE POINTER.
01 MEM-ADDR  REDEFINES MEM-PTR USAGE BINARY-DOUBLE UNSIGNED.
01 FB-ADDR   USAGE BINARY-LONG UNSIGNED.
PROCEDURE DIVISION.
    SET MEM-PTR TO ADDRESS OF CC-MEM
    COMPUTE FB-ADDR = MEM-ADDR + CC-ARG(1)
    CALL "js_frame" USING BY VALUE FB-ADDR
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM WEB-FRAME.

IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-TICKS AS "c_js_ticks".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 MS        USAGE BINARY-LONG SIGNED.
PROCEDURE DIVISION.
    CALL "js_ticks" RETURNING MS
    MOVE MS TO CC-RET
    GOBACK.
END PROGRAM WEB-TICKS.

IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-KEY AS "c_js_key".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 K         USAGE BINARY-LONG SIGNED.
PROCEDURE DIVISION.
    CALL "js_key" RETURNING K
    MOVE K TO CC-RET
    GOBACK.
END PROGRAM WEB-KEY.

IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-MODE AS "c_js_mode".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 M         USAGE BINARY-LONG SIGNED.
PROCEDURE DIVISION.
    CALL "js_mode" RETURNING M
    MOVE M TO CC-RET
    GOBACK.
END PROGRAM WEB-MODE.

*> js_verified(hi, lo): canonical signed i32s in CC-ARG, unsigned to JavaScript
IDENTIFICATION DIVISION.
PROGRAM-ID. WEB-VERIFIED AS "c_js_verified".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 HI        USAGE BINARY-LONG UNSIGNED.
01 LO        USAGE BINARY-LONG UNSIGNED.
PROCEDURE DIVISION.
    COMPUTE HI = FUNCTION MOD(CC-ARG(1), 4294967296)
    COMPUTE LO = FUNCTION MOD(CC-ARG(2), 4294967296)
    CALL "js_verified" USING BY VALUE HI LO
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM WEB-VERIFIED.
