# doomgeneric, for cobolc

[doomgeneric](https://github.com/ozkl/doomgeneric) at commit `e257a09527062bfb986b6e5e0780839b6cbd5b71`
(GPLv2, see `LICENSE`): id Software's DOOM, via Chocolate Doom, ported to five platform functions.

Changes for cobolc:
- Only the portable sources are here. The platform files (`doomgeneric_*.c`, SDL and Allegro sound and
  video) are left out. cobolc's platform is `tests/doom/01_doom.c`.
- `doomgeneric.h` defaults to 320x200 instead of 640x400, so no time goes into scaling.

The game data is [Freedoom](https://freedoom.github.io/) (BSD), downloaded by `tools/get-freedoom.sh`.
