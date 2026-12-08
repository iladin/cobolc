// node tools/web/doom-verify.mjs DOOM.wasm freedoom1.wad
// tests/doom/01_doom.c, but for the WebAssembly build: run Freedoom's demo1
// (-timedemo, a clock that only moves when read) and check frame 60's
// framebuffer hash against the native x86-64 build's. Same pixels, through
// C -> COBOL -> C -> WebAssembly. Exits 42 on a match, as is the custom.
import { readFileSync } from "node:fs";
import { WASI, Exit } from "../../web/site/js/wasi.js";

const NATIVE = "9d926b6d9c032a99";       // tests/doom/01_doom.c, EXPECTED
const [wasmPath, wadPath] = process.argv.slice(2);
const wasi = new WASI({
  args: ["doom"], files: { "freedoom1.wad": new Uint8Array(readFileSync(wadPath)) },
  stdout: (b) => process.stdout.write(b), stderr: (b) => process.stderr.write(b),
});
let inst, frames = 0, result = null;
const t0 = performance.now();
inst = (await WebAssembly.instantiate(readFileSync(wasmPath), {
  ...wasi.imports(),
  env: {
    js_frame: () => { frames++; },
    js_ticks: () => (performance.now() - t0) | 0,
    js_key: () => -1,
    js_mode: () => 1,
    js_verified: (hi, lo) => { result = (hi >>> 0).toString(16).padStart(8, "0") + (lo >>> 0).toString(16).padStart(8, "0"); },
  },
})).instance;
wasi.memory = inst.exports.memory;
inst.exports._initialize();
const tInit = performance.now();
inst.exports.doom_init();
const init = performance.now() - tInit;
const initFrames = frames;          // title screens and the wipe: drawn inside doom_init, and cheap
const tRun = performance.now();
try {
  while (result === null) inst.exports.doom_tick();
} catch (e) {
  if (!(e instanceof Exit)) throw e;
  console.log(`DOOM exited (${e.code}) before frame 60`);
  process.exit(1);
}
const run = (performance.now() - tRun) / 1000;
console.log(`init ${(init / 1000).toFixed(2)} s (${initFrames} frames); then ${frames - initFrames} frames in ${run.toFixed(2)} s = ${((frames - initFrames) / run).toFixed(2)} fps`);
console.log(`frame 60 hash ${result} (${result === NATIVE ? "identical to native" : "DIFFERS from native " + NATIVE})`);
process.exit(result === NATIVE ? 42 : 1);
