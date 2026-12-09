# The translator with smaller tables, for places with less memory than a
# workstation: stage 2 (tools/ouroboros/stage2.sh) and the browser
# (tools/web/build-site.sh). The bound checks shrink with the tables, so an
# overflow is still a FATAL, never a scribble.
s/BODY-LINE          PIC X(256) OCCURS 400000\./BODY-LINE          PIC X(256) OCCURS 20000./
s/IF BODY-N >= 400000/IF BODY-N >= 20000/
s/more than 400000 /more than 20000 /
s/INIT-LINE          PIC X(256) OCCURS 200000\./INIT-LINE          PIC X(256) OCCURS 20000./
s/IF INIT-N >= 200000/IF INIT-N >= 20000/
s/more than 200000 /more than 20000 /
s/SYM-ENTRY OCCURS 131072\./SYM-ENTRY OCCURS 32768./
s/IF SYM-N >= 131072/IF SYM-N >= 32768/
