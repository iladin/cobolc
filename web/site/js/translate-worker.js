// The real translator (src/cobolc.cob -> cobc -> C -> WebAssembly), run once
// per request, like the command-line program it is:  cobolc in.ll out.cob
import { WASI, Exit } from "./wasi.js";
const dec = new TextDecoder(), enc = new TextEncoder();
self.onmessage = async ({ data: { module, ll } }) => {
  let out = "";
  const wasi = new WASI({
    args: ["cobolc", "in.ll", "out.cob"],
    env: { COBOLC_MEM: "4194304" },
    files: { "in.ll": enc.encode(ll) },
    stdout: (b) => { out += dec.decode(b); }, stderr: (b) => { out += dec.decode(b); },
  });
  const t = performance.now();
  let code = 0;
  try {
    const inst = await WebAssembly.instantiate(module, wasi.imports());
    wasi.memory = inst.exports.memory;
    inst.exports._start();
  } catch (e) {
    if (e instanceof Exit) code = e.code; else { self.postMessage({ error: String(e && e.stack || e), log: out }); return; }
  }
  const cob = wasi.file("out.cob");
  self.postMessage({ code, ms: performance.now() - t, log: out, cob: cob ? dec.decode(cob) : null });
};
