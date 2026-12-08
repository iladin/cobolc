// c2cob: --wasi --mem=64M third_party/doomgeneric/*.c
/* Milestone 22: DOOM, on COBOL.
 *
 * The doomgeneric platform for cobolc: no window, no keyboard, no clock.
 * It plays Freedoom's first demo (-timedemo demo1), and at frame FRAMES it
 * prints the screen as ASCII art and a hash of the 320x200 framebuffer.
 * The hash must equal the one from a native build of the same sources
 * (gcc, x86-64): every pixel of the frame, computed by fixed-point C
 * compiled to COBOL compiled to C. The WAD comes from tools/get-freedoom.sh
 * (make freedoom), via 01_doom.files/ -> build/freedoom. */
#include "../../third_party/doomgeneric/doomgeneric.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

#ifndef FRAMES
#define FRAMES 60
#endif
/* frame 60, from a native build of these exact sources */
#define EXPECTED 0x9d926b6d9c032a99ull

/* WASI has no shell; I_Error would use one to show a dialog */
int system(const char *command) { return command ? -1 : 0; }

static uint32_t ticks;
static int frames;

void DG_Init(void) {}
void DG_SleepMs(uint32_t ms) { ticks += ms; }
uint32_t DG_GetTicksMs(void) { return ticks += 1; }   /* time only moves when asked */
int DG_GetKey(int *pressed, unsigned char *key) { (void)pressed; (void)key; return 0; }
void DG_SetWindowTitle(const char *title) { (void)title; }

static void ascii(void) {
    static const char ramp[] = " .:-=+*#%@";
    for (int y = 0; y < DOOMGENERIC_RESY; y += 8) {
        char line[DOOMGENERIC_RESX / 4 + 1];
        for (int x = 0; x < DOOMGENERIC_RESX; x += 4) {
            uint32_t p = DG_ScreenBuffer[y * DOOMGENERIC_RESX + x];
            unsigned l = (((p >> 16) & 255) * 3 + ((p >> 8) & 255) * 6 + (p & 255)) / 10;
            line[x / 4] = ramp[l * 9 / 255];
        }
        line[DOOMGENERIC_RESX / 4] = 0;
        printf("%s\n", line);
    }
}

void DG_DrawFrame(void) {
    if (++frames < FRAMES) return;
    uint64_t h = 1469598103934665603ull;
    for (int i = 0; i < DOOMGENERIC_RESX * DOOMGENERIC_RESY; i++) h = (h ^ DG_ScreenBuffer[i]) * 1099511628211ull;
    ascii();
    printf("frame %d hash %08x%08x (%s)\n", frames, (unsigned)(h >> 32), (unsigned)h,
           h == EXPECTED ? "identical to native" : "DIFFERS from native");
    exit(h == EXPECTED ? 42 : 1);
}

int main(void) {
    char *argv[] = { "doom", "-iwad", "freedoom1.wad", "-timedemo", "demo1", "-nosound", "-nomusic", NULL };
    doomgeneric_Create(7, argv);
    for (;;) doomgeneric_Tick();
}
