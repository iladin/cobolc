// DOOM on COBOL, the page half: download, keyboard, canvas, numbers.
const KEYS = {
  ArrowUp: 0xad, ArrowDown: 0xaf, ArrowLeft: 0xac, ArrowRight: 0xae,
  Control: 0xa3, " ": 0xa2, Shift: 0x80 + 0x36, Alt: 0x80 + 0x38, Enter: 13, Escape: 27, Tab: 9, Backspace: 0x7f,
  ",": 0xa0, ".": 0xa1, "-": 0x2d, "=": 0x3d,
  F1: 0x80 + 0x3b, F2: 0x80 + 0x3c, F3: 0x80 + 0x3d, F4: 0x80 + 0x3e, F5: 0x80 + 0x3f, F6: 0x80 + 0x40,
  F7: 0x80 + 0x41, F8: 0x80 + 0x42, F9: 0x80 + 0x43, F10: 0x80 + 0x44, F11: 0x80 + 0x57,
};
const doomKey = (e) => {
  if (e.key in KEYS) return KEYS[e.key];
  if (e.key.length === 1) {
    const c = e.key.toLowerCase().charCodeAt(0);
    if (c >= 32 && c < 127) return c;
  }
  return null;
};

async function fetchGz(url, onProgress) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(`${url}: HTTP ${r.status}`);
  const total = Number(r.headers.get("content-length")) || 0;
  let got = 0;
  const counted = r.body.pipeThrough(new TransformStream({
    transform(chunk, ctl) { got += chunk.length; onProgress(got, total); ctl.enqueue(chunk); },
  }));
  const plain = url.endsWith(".gz") ? counted.pipeThrough(new DecompressionStream("gzip")) : counted;
  return await new Response(plain).arrayBuffer();
}

export function initDoom(site) {
  const canvas = document.querySelector("#doom-canvas");
  if (!canvas) return;
  const ctx = canvas.getContext("2d");
  const overlay = document.querySelector("#doom-overlay"), loading = document.querySelector("#doom-loading");
  const log = document.querySelector("#doom-log"), bar = document.querySelector("#doom-bar");
  const led = document.querySelector("#doom-led"), cons = document.querySelector("#doom-console");
  const result = document.querySelector("#verify-result"), crt = canvas.closest(".crt");
  const st = { fps: document.querySelector("#st-fps"), ms: document.querySelector("#st-ms"), frames: document.querySelector("#st-frames"), reads: document.querySelector("#st-reads") };
  let worker = null, running = false, frameTimes = [], lastFrame = 0;
  const logLines = [];
  const say = (s) => { logLines.push(s); while (logLines.length > 14) logLines.shift(); log.textContent = logLines.join("\n"); };
  let partial = "";
  const mb = (n) => (n / 1048576).toFixed(1);

  // paint a test card so the monitor is not just black
  ctx.fillStyle = "#000"; ctx.fillRect(0, 0, 320, 200);

  const sendKey = (code, pressed) => worker && worker.postMessage({ type: "key", code: (pressed ? 256 : 0) | code });
  window.__doom = {
    running: () => running,
    type: (s) => { for (const ch of s) { const c = ch.charCodeAt(0); sendKey(c, true); sendKey(c, false); } },
  };

  const keyHandler = (pressed) => (e) => {
    if (!running) return;
    if (!crt.matches(":hover, :focus-within") && document.fullscreenElement !== crt && document.activeElement !== canvas) return;
    const k = doomKey(e);
    if (k == null) return;
    e.preventDefault();
    if (e.repeat) return;
    sendKey(k, pressed);
  };
  addEventListener("keydown", keyHandler(true));
  addEventListener("keyup", keyHandler(false));

  for (const b of document.querySelectorAll("#touchpad button")) {
    const k = Number(b.dataset.k);
    b.addEventListener("pointerdown", (e) => { e.preventDefault(); sendKey(k, true); });
    for (const ev of ["pointerup", "pointerleave", "pointercancel"]) b.addEventListener(ev, () => sendKey(k, false));
  }

  document.querySelector("#doom-full").addEventListener("click", () => {
    if (document.fullscreenElement) document.exitFullscreen(); else crt.requestFullscreen?.();
    canvas.focus();
  });
  canvas.tabIndex = 0;

  // stop burning CPU on COBOL nobody is watching
  new IntersectionObserver(([e]) => {
    if (!worker) return;
    worker.postMessage({ type: e.isIntersecting ? "resume" : "pause" });
    led.className = "led " + (e.isIntersecting ? "on" : "busy");
  }).observe(crt);

  async function start(mode) {
    const d = site.data;
    overlay.hidden = true; loading.hidden = false; led.className = "led busy";
    result.textContent = ""; logLines.length = 0; log.textContent = ""; partial = "";
    cons.hidden = false; cons.textContent = "";
    if (matchMedia("(pointer: coarse)").matches && mode === 0) document.querySelector("#touchpad").hidden = false;
    say("IEF236I ALLOC. FOR DOOM");
    say(`        ${d ? d.doom.cob_lines.toLocaleString() : "287,374"} LINES OF COBOL, COMPILED TO WEBASSEMBLY AT BUILD TIME`);
    try {
      let wasmGot = 0, wadGot = 0;
      const wasmTotal = d?.doom.wasm_gz_bytes || 1, wadTotal = d?.doom.wad_gz_bytes || 1;
      const progress = () => {
        const k = (wasmGot + wadGot) / (wasmTotal + wadTotal);
        bar.style.width = `${Math.min(100, k * 100).toFixed(1)}%`;
      };
      say("IEC161I MOUNT VOL=DOOM01 (doom.wasm) AND VOL=WAD001 (freedoom1.wad)");
      const [wasm, wad] = await Promise.all([
        fetchGz("wasm/doom.wasm.gz", (g) => { wasmGot = g; progress(); }),
        fetchGz("wasm/freedoom1.wad.gz", (g) => { wadGot = g; progress(); }),
      ]);
      say(`        ${mb(wasm.byteLength)} MB OF WEBASSEMBLY, ${mb(wad.byteLength)} MB OF WAD`);
      say("IGY0000I COMPILING WEBASSEMBLY (YOUR BROWSER IS NOW A COBOL SHOP)");
      const module = await WebAssembly.compile(wasm);
      say("IEF403I DOOM - STARTED. GNUCOBOL RUNTIME INITIALIZING. CC-MEM: PIC X(67108864).");
      const timer = document.querySelector("#doom-timer"), t0 = performance.now();
      const tick = setInterval(() => {
        timer.textContent = `DOOM_INIT: ${((performance.now() - t0) / 1000).toFixed(0)} S OF COBOL SO FAR (USUALLY ABOUT 30)`;
      }, 500);
      worker = new Worker(new URL("./doom-worker.js", import.meta.url), { type: "module" });
      worker.onmessage = ({ data: m }) => {
        if (m.type === "stdout") {
          cons.textContent += m.text; cons.scrollTop = cons.scrollHeight;
          if (!running) {
            const lines = (partial + m.text).split("\n");
            partial = lines.pop();
            for (const l of lines) if (l.trim()) say("  " + l.trim());
          }
        } else if (m.type === "ready") {
          clearInterval(tick); timer.textContent = "";
          say(`DOOM_INIT TOOK ${(m.ms / 1000).toFixed(1)} S OF COBOL.`);
          running = true; loading.hidden = true; led.className = "led on";
          canvas.focus({ preventScroll: true });
        } else if (m.type === "frame") {
          ctx.putImageData(new ImageData(new Uint8ClampedArray(m.rgba), 320, 200), 0, 0);
          const now = performance.now();
          if (lastFrame) frameTimes.push(now - lastFrame);
          if (frameTimes.length > 20) frameTimes.shift();
          lastFrame = now;
          const avg = frameTimes.reduce((a, b) => a + b, 0) / (frameTimes.length || 1);
          st.fps.textContent = frameTimes.length ? (1000 / avg).toFixed(1) : "–";
          st.frames.textContent = m.frames.toLocaleString();
        } else if (m.type === "tick") {
          st.ms.textContent = Math.round(m.ms).toLocaleString();
          st.reads.textContent = (m.calls.fd_read || 0).toLocaleString();
        } else if (m.type === "verified") {
          const want = "9d926b6d9c032a99";
          const ok = m.hash === want;
          result.className = "verify-result " + (ok ? "ok" : "bad");
          result.textContent = ok
            ? `Frame 60 hash ${m.hash}: identical to DOOM compiled natively by gcc on x86-64. Every pixel survived the trip through COBOL.`
            : `Frame 60 hash ${m.hash}, but the native build says ${want}. Something is wrong; please open an issue.`;
        } else if (m.type === "exit") {
          clearInterval(tick); timer.textContent = "";
          running = false; led.className = "led";
          loading.hidden = true; overlay.hidden = false;
          overlay.querySelector(".insert").textContent = m.error ? "ABEND" : `STOP RUN (${m.code})`;
          if (m.error) { cons.textContent += "\n" + m.error; console.error(m.error); }
        }
      };
      worker.postMessage({ type: "start", mode, module, wad }, [wad]);
    } catch (e) {
      say(`IEC145I 413-18 ${String(e.message || e).toUpperCase()}`);
      led.className = "led";
    }
  }
  const go = (mode) => () => { if (!worker) start(mode); };
  document.querySelector("#doom-play").addEventListener("click", go(0));
  document.querySelector("#doom-verify").addEventListener("click", go(1));
}
