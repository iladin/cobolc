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
s/   05 PHI-E OCCURS 32768\./   05 PHI-E OCCURS 4096./
s/IF PHI-N >= 32768/IF PHI-N >= 4096/
s/more than 32768 phis/more than 4096 phis/
s/   05 PE-E OCCURS 262144\./   05 PE-E OCCURS 16384./
s/IF PE-N >= 262144/IF PE-N >= 16384/
s/more than 262144 phi entries/more than 16384 phi entries/
s/   05 PH-AR              PIC X(4194304)\./   05 PH-AR              PIC X(262144)./
s/IF PH-AR-N + RP-L > 4194304/IF PH-AR-N + RP-L > 262144/
s/over 4 MB of text/over 256 KB of text/
s/   05 BK-E OCCURS 65536\./   05 BK-E OCCURS 8192./
s/IF BK-N >= 65536/IF BK-N >= 8192/
s/more than 65536 blocks/more than 8192 blocks/
s/   05 ED-E OCCURS 262144\./   05 ED-E OCCURS 32768./
s/IF ED-N >= 262144/IF ED-N >= 32768/
s/more than 262144 branch targets/more than 32768 branch targets/
s/   05 PS-E OCCURS 65536\./   05 PS-E OCCURS 8192./
s/IF PS-N >= 65536/IF PS-N >= 8192/
s/more than 65536 phi stubs/more than 8192 phi stubs/
s/   05 PX-G OCCURS 8192\./   05 PX-G OCCURS 1024./
s/IF PX-N > 8192/IF PX-N > 1024/
s/more than 8192 phis/more than 1024 phis/
