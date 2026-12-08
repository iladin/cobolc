/* DOOM's platform layer for the browser, compiled to COBOL with the rest
 * of DOOM (and with musl, its C library).
 *
 * The browser can't block, so main() only sets DOOM up and returns. After
 * that the page calls doom_tick() (bridge.cob) once per animation frame,
 * which calls web_tick() here, which runs one iteration of DOOM's loop.
 *
 * Everything that touches the outside world is a js_*() function. cobolc
 * turns each call into CALL "c_js_..." with the arguments in CC-ARG, and
 * web/doom/bridge.cob, hand-written COBOL, turns those into WebAssembly
 * imports that JavaScript provides. Yes, the JavaScript bridge is COBOL.
 *
 * Two modes, chosen by the page (js_mode):
 *   0  play: real clock, the keyboard, Freedoom's title loop
 *   1  verify: tests/doom/01_doom.c in the browser. -timedemo demo1 with a
 *      clock that only moves when read, and at frame 60 the framebuffer's
 *      FNV-1a hash, which must equal the native x86-64 build's. */
#include "../../third_party/doomgeneric/doomgeneric.h"
#include <stdint.h>

extern int js_mode(void);
extern void js_frame(uint32_t *framebuffer);
extern uint32_t js_ticks(void);
extern int js_key(void);                  /* -1, or (pressed << 8) | doom key */
extern void js_verified(uint32_t hi, uint32_t lo);

/* WASI has no shell; I_Error would use one to show a dialog */
int system(const char *command) { return command ? -1 : 0; }

static int mode;
static uint32_t fake_ticks;
static int frames;

void DG_Init(void) {}
void DG_SleepMs(uint32_t ms) { if (mode == 1) fake_ticks += ms; }
uint32_t DG_GetTicksMs(void) { return mode == 1 ? (fake_ticks += 1) : js_ticks(); }
void DG_SetWindowTitle(const char *title) { (void)title; }

int DG_GetKey(int *pressed, unsigned char *key) {
    if (mode == 1) return 0;
    int k = js_key();
    if (k < 0) return 0;
    *pressed = (k >> 8) & 1;
    *key = (unsigned char)(k & 255);
    return 1;
}

void DG_DrawFrame(void) {
    js_frame(DG_ScreenBuffer);
    if (mode == 1 && ++frames == 60) {
        uint64_t h = 1469598103934665603ull;   /* FNV-1a, as in tests/doom/01_doom.c */
        for (int i = 0; i < DOOMGENERIC_RESX * DOOMGENERIC_RESY; i++) h = (h ^ DG_ScreenBuffer[i]) * 1099511628211ull;
        js_verified((uint32_t)(h >> 32), (uint32_t)h);
    }
}

void web_tick(void) { doomgeneric_Tick(); }

int main(void) {
    mode = js_mode();
    if (mode == 1) {
        char *argv[] = { "doom", "-iwad", "freedoom1.wad", "-timedemo", "demo1", "-nosound", "-nomusic", 0 };
        doomgeneric_Create(7, argv);
    } else {
        char *argv[] = { "doom", "-iwad", "freedoom1.wad", "-nosound", "-nomusic", 0 };
        doomgeneric_Create(5, argv);
    }
    return 0;
}
