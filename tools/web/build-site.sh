#!/usr/bin/env bash
# build-site.sh: the GitHub Pages site, into build/site/.
#
# web/site/ is the page. Everything it shows is measured here, now, by the
# pipeline it describes: fib.c through every stage, the IR for the live
# compiler's examples, the ouroboros' sizes, DOOM and the translator as
# WebAssembly, and the git log. Assembled into build/site/data/site.json.
#
# Needs: make wasi-libc libcob-bc freedoom, and tools/web/get-wasi-sdk.sh.
# SKIP_DOOM=1 skips the DOOM build (about 20 minutes), for working on the page.
set -euo pipefail
trap 'echo "build-site: failed at line $LINENO: $BASH_COMMAND" >&2' ERR
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
OUT=build/site
WEB=build/web
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
rm -rf "$OUT"; mkdir -p "$OUT" "$WEB"
cp -r web/site/. "$OUT/"
mkdir -p "$OUT/data/pipeline" "$OUT/data/examples" "$OUT/wasm"
lines() { wc -l < "$1" | tr -d ' '; }
bytes() { wc -c < "$1" | tr -d ' '; }
make -s all > /dev/null

echo "site: fib.c, every stage"
cp tests/03_fib.c "$W/fib.c"
bin/c2cob -k "$W/fib.c" -o "$W/fib" > /dev/null
(cd "$W" && cobc -C -free -fstatic-call -frelax-syntax-checks -I "$ROOT/build/rt-4194304" -I "$ROOT/runtime" -o fib.cob.c fib.cob 2>/dev/null)
rc=0; "$W/fib" > "$W/fib.stdout" || rc=$?      # (it exits 42, of course)
printf '$ ./fib\n$ echo $?\n%s\n\n(a %s-byte executable: GnuCOBOL'"'"'s runtime, the C that cobc wrote, and the\nfunction fib, which is now a COBOL program called c_fib)\n' "$rc" "$(bytes "$W/fib")" > "$W/fib.run"
# (the IR names the temporary files it came from; nobody needs those)
clean_ll() { sed -E "s#([\"'])/tmp/[^\"']*/([^/\"']+)([\"'])#\\1\\2\\3#g" "$1"; }
clean_ll "$W/fib.ll" > "$W/fib.ll.clean" && mv "$W/fib.ll.clean" "$W/fib.ll"
cp "$W/fib.c" "$W/fib.ll" "$W/fib.cob" "$W/fib.cob.c" "$OUT/data/pipeline/"

echo "site: examples for the live compiler"
EXAMPLES=(03_fib:fib:"recursion" 05_hello:hello:"strings and puts" 10_switch:switch:"a switch becomes EVALUATE"
          15_funcptr:funcptr:"function pointers and a dispatcher" 17_float:float:"floating point, in integer COBOL"
          22_setjmp:setjmp:"setjmp and longjmp" 23_computed_goto:goto:"computed goto becomes GO TO DEPENDING ON"
          19_varargs:varargs:"a variadic function" 12_structs_malloc:structs:"structs on a malloc'd heap" 08_bits:bits:"bitwise operators")
EXJSON="["
for e in "${EXAMPLES[@]}"; do
    IFS=: read -r t id desc <<< "$e"
    cp "tests/$t.c" "$OUT/data/examples/$id.c"
    cp "tests/$t.c" "$W/$id.c"
    bin/c2cob -k -S "$W/$id.c" -o "$W/$id.cob" > /dev/null
    clean_ll "$W/$id.ll" > "$OUT/data/examples/$id.ll"
    EXJSON+="{\"id\":\"$id\",\"name\":\"$id.c\",\"desc\":\"$desc\",\"c\":\"data/examples/$id.c\",\"ll\":\"data/examples/$id.ll\"},"
done
EXJSON="${EXJSON%,}]"

echo "site: the ouroboros, measured"
OURO=build/ouro
CPP="-I$ROOT/$OURO/src/gnucobol3-3.1.2 -I$ROOT/$OURO/cob-build -I$ROOT/$OURO/include -D_WASI_EMULATED_SIGNAL"
cp tests/ouroboros/01_hello.cob "$W/hello.cob"
(cd "$W" && cobc -x -C -free -o hello.c hello.cob 2>/dev/null)
COBOLC_CPPFLAGS="$CPP" bin/c2cob -k --wasi --mem=32M "$W/hello.c" "$OURO"/libcob/*.bc "$OURO/lib/libgmp.a" "$OURO/lib/libshim.a" -o "$W/hello2" 2> /dev/null
mv "$W/hello.cob" "$W/hello2.cob"; cp tests/ouroboros/01_hello.cob "$W/hello.cob"   # (c2cob -k wrote over it)
(cd "$W" && cobc -C -free -fstatic-call -frelax-syntax-checks -I "$ROOT/build/rt-33554432" -I "$ROOT/runtime" -o hello2.c hello2.cob 2>/dev/null)
HELLO_OUT="$(cd "$W" && ./hello2 || true)"   # exits 42
OURO_JSON=$(python3 - "$W" "$HELLO_OUT" <<'PY'
import json, os, sys
w, out = sys.argv[1], sys.argv[2]
n = lambda f: sum(1 for _ in open(os.path.join(w, f), errors="replace"))
a, b, c, d = n("hello.cob"), n("hello.c"), n("hello2.cob"), n("hello2.c")
size = os.path.getsize(os.path.join(w, "hello2"))
g = lambda x, y: f"×{y / x:,.0f}" if y / x >= 10 else f"×{y / x:,.1f}"
print(json.dumps([
  {"lap": 0, "what": "hello.cob, as written", "size": f"{a:,} lines of COBOL", "caption": "Sixteen lines. It prints a greeting and multiplies 6 by 7."},
  {"lap": 1, "what": "cobc -C: GnuCOBOL writes C", "size": f"{b:,} lines of C", "growth": g(a, b), "caption": "Normal so far. This is how GnuCOBOL always works: COBOL becomes C, and gcc does the rest."},
  {"lap": 2, "what": "cobolc: that C, with libcob, GMP and musl, becomes COBOL", "size": f"{c:,} lines of COBOL", "growth": g(b, c), "caption": "Here it goes wrong, on purpose. The C needs GnuCOBOL's runtime library, which is C, so the runtime is compiled to COBOL too. So is GMP. So is the C library."},
  {"lap": 3, "what": "cobc -C again", "size": f"{d:,} lines of C", "growth": g(c, d), "caption": "GnuCOBOL's runtime, compiled to COBOL, compiled to C, about to be linked with GnuCOBOL's runtime."},
  {"lap": 4, "what": "gcc: the executable", "size": f"{size / 1048576:,.1f} MB", "growth": f"×{d / a:,.0f} lines", "caption": f"It prints: {out}"},
]))
PY
)

TRANSLATOR_LINES=$(lines src/cobolc.cob)
RUNTIME_LINES=$(cat runtime/*.cob | wc -l | tr -d ' ')

if [[ "${SKIP_DOOM:-0}" != 1 ]]; then
    echo "site: DOOM, as WebAssembly"
    tools/web/build-doom.sh
fi
echo "site: the translator, as WebAssembly"
tools/web/build-cobolc-wasm.sh
gzip -9 -c "$WEB/cobolc.wasm" > "$OUT/wasm/cobolc.wasm.gz"
if [[ -f "$WEB/doom.wasm" ]]; then
    # the COBOL behind the pixels: three programs from DOOM's COBOL, as built
    mkdir -p "$OUT/data/doom"
    for fn in FixedMul R_DrawColumn R_DrawSpan; do
        # (from the "*> C function:" comment above the program, to its END PROGRAM)
        awk -v fn="$fn" '$0 ~ "AS \"c_" fn "\"" {f=1; print p2; print p1} f {print} f && /^END PROGRAM/ {exit} {p2 = p1; p1 = $0}' \
            "$WEB/doom.cob" > "$OUT/data/doom/$fn.cob"
    done
    gzip -9 -c "$WEB/doom.wasm" > "$OUT/wasm/doom.wasm.gz"
    gzip -9 -c build/freedoom/freedoom1.wad > "$OUT/wasm/freedoom1.wad.gz"
    cp build/freedoom/COPYING-freedoom.txt "$OUT/wasm/"
    # the page's startup time and frame rate: measured here, on this machine
    echo "site: timing DOOM (tools/web/doom-verify.mjs)"
    node tools/web/doom-verify.mjs "$WEB/doom.wasm" build/freedoom/freedoom1.wad > "$W/doom-verify.txt" 2>&1 || true
fi

echo "site: site.json"
git log --reverse --format='%h%x09%ct%x09%s' > "$W/gitlog.tsv"
python3 - "$OUT" "$W" "$EXJSON" "$OURO_JSON" "$TRANSLATOR_LINES" "$RUNTIME_LINES" "$HELLO_OUT" <<'PY'
import json, os, re, subprocess, sys, datetime
out, w, ex, ouro, tl, rl, hello = sys.argv[1:8]
n = lambda p: sum(1 for _ in open(p, errors="replace"))
size = lambda p: os.path.getsize(p) if os.path.exists(p) else 0
count = lambda pat: len([f for f in os.listdir(pat[0]) if f.endswith(pat[1]) and f[:2].isdigit()])
pipe = []
for name, tool, f, lang in [("fib.c", "you", "fib.c", "c"), ("fib.ll", "clang, then opt -passes=reg2mem", "fib.ll", "ll"),
                            ("fib.cob", "cobolc, which is COBOL", "fib.cob", "cob"), ("fib.cob.c", "GnuCOBOL (cobc -C)", "fib.cob.c", "c")]:
    p = os.path.join(w, f)
    pipe.append({"name": name, "tool": tool, "file": f"data/pipeline/{f}", "lines": n(p), "bytes": size(p), "lang": lang})
run = open(os.path.join(w, "fib.run")).read()
pipe.append({"name": "./fib", "tool": "gcc, by way of cobc", "text": run, "lines": n(os.path.join(w, "fib.run")), "bytes": size(os.path.join(w, "fib")), "lang": "txt"})
web = "build/web"
doom = {}
if os.path.exists(f"{web}/doom.cob"):
    cob = open(f"{web}/doom.cob").read()
    doom = {"cob_lines": cob.count("\n"), "programs": cob.count("\nEND PROGRAM"), "paragraphs": sum(1 for l in cob.split("\n") if l.startswith("BB-")),
            "c_lines": int(open(f"{web}/doom.c.lines").read()) if os.path.exists(f"{web}/doom.c.lines") else 0,
            "wasm_bytes": size(f"{web}/doom.wasm"), "wasm_gz_bytes": size(f"{out}/wasm/doom.wasm.gz"), "wad_gz_bytes": size(f"{out}/wasm/freedoom1.wad.gz")}
    doom["snippets"] = [{"name": n, "file": f"data/doom/{n}.cob", "lines": sum(1 for _ in open(f"{out}/data/doom/{n}.cob"))}
                        for n in ("FixedMul", "R_DrawColumn", "R_DrawSpan") if os.path.exists(f"{out}/data/doom/{n}.cob")]
    doom["wasm_gz_mb"] = f'{doom["wasm_gz_bytes"] / 1048576:.0f}'
    doom["wad_gz_mb"] = f'{doom["wad_gz_bytes"] / 1048576:.0f}'
    vt = os.path.join(w, "doom-verify.txt")
    m = re.search(r"init ([\d.]+) s \((\d+) frames\); then (\d+) frames in ([\d.]+) s = ([\d.]+) fps", open(vt).read()) if os.path.exists(vt) else None
    if m:
        doom["init_s"] = f"{float(m.group(1)):.1f}"
        doom["fps"] = f"{float(m.group(5)):.0f}"
        cpu = next((l.split(":", 1)[1] for l in open("/proc/cpuinfo") if l.startswith("model name")), "a server core")
        doom["cpu"] = " ".join(re.sub(r"\((R|TM)\)|CPU|Processor", "", cpu).split())
gitlog = []
for line in open(os.path.join(w, "gitlog.tsv")):
    h, t, s = line.rstrip("\n").split("\t", 2)
    gitlog.append({"h": h, "t": int(t), "s": s})
now = datetime.datetime.now(datetime.timezone.utc)
content = json.load(open("web/content/content.json"))
tests = {"c": count(("tests", ".c")), "wasi": count(("tests/wasi", ".c")), "ouroboros": count(("tests/ouroboros", ".cob"))}
tests["total"] = tests["c"] + tests["wasi"] + tests["ouroboros"] + 1
data = {
    "commit": subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip(),
    "built": now.strftime("%Y-%m-%d %H:%M UTC"), "rundate": "RUN " + now.strftime("%m/%d/%y"),
    "tests": tests, "translator_lines": int(tl), "runtime_lines": int(rl),
    "pipeline": pipe, "fib_c_lines": pipe[0]["lines"], "fib_cob_lines": pipe[2]["lines"],
    "examples": json.loads(ex), "ouroboros": json.loads(ouro), "hello_out": hello,
    "doom": doom, "gitlog": gitlog, "bench": content["bench"], "incidents": content["incidents"],
}
json.dump(data, open(os.path.join(out, "data/site.json"), "w"), ensure_ascii=False, indent=1)
print(f"site: {out}/data/site.json ({len(gitlog)} commits, {tests['total']} tests)")
PY
du -sh "$OUT" | awk '{print "site: " $2 " is " $1}'
