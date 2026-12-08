// DOOM, in a Web Worker, because every frame is a few hundred milliseconds
// of COBOL and the page would like to keep scrolling in the meantime.
//
// The module is cobc's C for (DOOM + musl + cobolc's runtime), all of which
// was COBOL, all of which was C first. It calls these imports:
//   env.js_frame(addr)        a 320x200 XRGB framebuffer at addr
//   env.js_ticks()            milliseconds since start
//   env.js_key()              -1, or (pressed << 8) | doom key
//   env.js_mode()             0 play, 1 verify
//   env.js_verified(hi, lo)   frame 60's hash, in verify mode
// and every libc call ends up in wasi.js.
import { WASI, Exit } from "./wasi.js";

let inst, wasi, mode = 0, t0 = 0, keys = [], paused = false, frames = 0, ticking = false;
const post = (m, t) => self.postMessage(m, t || []);
const dec = new TextDecoder();

function frame(addr) {
  const src = new Uint8Array(inst.exports.memory.buffer, addr, 320 * 200 * 4);
  const out = new Uint8ClampedArray(320 * 200 * 4);
  for (let i = 0; i < out.length; i += 4) {          // XRGB little-endian -> RGBA
    out[i] = src[i + 2]; out[i + 1] = src[i + 1]; out[i + 2] = src[i]; out[i + 3] = 255;
  }
  frames++;
  post({ type: "frame", rgba: out.buffer, frames }, [out.buffer]);
}

function tick() {
  if (paused) { ticking = false; return; }
  const t = performance.now();
  try {
    inst.exports.doom_tick();
  } catch (e) {
    ticking = false;
    post({ type: "exit", code: e instanceof Exit ? e.code : null, error: e instanceof Exit ? null : String(e && e.stack || e) });
    return;
  }
  post({ type: "tick", ms: performance.now() - t, calls: Object.fromEntries(wasi.calls) });
  setTimeout(tick, 0);       // let key messages in between frames
}

self.onmessage = async ({ data: m }) => {
  if (m.type === "key") { keys.push(m.code); return; }
  if (m.type === "pause") { paused = true; return; }
  if (m.type === "resume") { if (paused) { paused = false; if (!ticking && inst) { ticking = true; tick(); } } return; }
  if (m.type !== "start") return;
  mode = m.mode;
  const line = (fd) => (bytes) => post({ type: "stdout", fd, text: dec.decode(bytes) });
  wasi = new WASI({ args: ["doom"], files: { "freedoom1.wad": new Uint8Array(m.wad) }, stdout: line(1), stderr: line(2) });
  try {
    inst = await WebAssembly.instantiate(m.module, {
      ...wasi.imports(),
      env: {
        js_frame: frame,
        js_ticks: () => (performance.now() - t0) | 0,
        js_key: () => (keys.length ? keys.shift() : -1),
        js_mode: () => mode,
        js_verified: (hi, lo) => post({ type: "verified", hash: (hi >>> 0).toString(16).padStart(8, "0") + (lo >>> 0).toString(16).padStart(8, "0") }),
      },
    });
    wasi.memory = inst.exports.memory;
    inst.exports._initialize();
    t0 = performance.now();
    const t = performance.now();
    inst.exports.doom_init();
    post({ type: "ready", ms: performance.now() - t, memory: inst.exports.memory.buffer.byteLength });
    ticking = true;
    tick();
  } catch (e) {
    post({ type: "exit", code: e instanceof Exit ? e.code : null, error: e instanceof Exit ? null : String(e && e.stack || e) });
  }
};
