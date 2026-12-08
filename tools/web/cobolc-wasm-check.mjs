// node tools/web/cobolc-wasm-check.mjs cobolc.wasm a.ll b.ll ...
// The translator as WebAssembly (what the site runs) must write exactly what
// the native translator writes: each X.ll is translated to X.wasm.cob here,
// and compared with X.native.cob, which the caller made with build/cobolc.
import { readFileSync, writeFileSync } from "node:fs";
import { WASI, Exit } from "../../web/site/js/wasi.js";
const [wasmPath, ...lls] = process.argv.slice(2);
const module = await WebAssembly.compile(readFileSync(wasmPath));
let fail = 0;
for (const ll of lls) {
  let log = "";
  const wasi = new WASI({ args: ["cobolc", "in.ll", "out.cob"], env: { COBOLC_MEM: "4194304" }, files: { "in.ll": new Uint8Array(readFileSync(ll)) },
    stdout: (b) => { log += Buffer.from(b).toString(); }, stderr: (b) => { log += Buffer.from(b).toString(); } });
  const t = performance.now();
  let code = 0;
  try {
    const inst = await WebAssembly.instantiate(module, wasi.imports());
    wasi.memory = inst.exports.memory;
    inst.exports._start();
  } catch (e) { if (e instanceof Exit) code = e.code; else throw e; }
  const out = wasi.file("out.cob");
  const native = readFileSync(ll.replace(/\.ll$/, ".native.cob"));
  const same = out && code === 0 && Buffer.compare(Buffer.from(out), native) === 0;
  if (out) writeFileSync(ll.replace(/\.ll$/, ".wasm.cob"), out);
  console.log(`  ${ll.split("/").pop().padEnd(24)} ${same ? "identical" : `DIFFERS (exit ${code}) ${log.trim().slice(-200)}`}  ${((performance.now() - t) / 1000).toFixed(2)} s`);
  if (!same) fail++;
}
process.exit(fail ? 1 : 0);
