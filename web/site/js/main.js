// COBOLC's listing. Every number on this page comes from data/site.json,
// which the build that published the page measured (tools/web/build-site.sh).
import { bigText, printInto } from "./banner.js";
import { initConsole } from "./console.js";
import { initPunch } from "./punch.js";
import { initDoom } from "./doom.js";
import { initTranslate } from "./translate.js";
import { highlight } from "./listing.js";

const $ = (s, r = document) => r.querySelector(s);
const fmt = (n) => Number(n).toLocaleString("en-US");
const get = (o, path) => path.split(".").reduce((a, k) => (a == null ? a : a[k]), o);
export const site = { data: null };

async function loadData() {
  try {
    const r = await fetch("data/site.json");
    return await r.json();
  } catch {
    return null;
  }
}

function fillStats(d) {
  for (const el of document.querySelectorAll("[data-stat]")) {
    const v = get(d, el.dataset.stat);
    if (v == null) continue;
    if (el.dataset.stat === "commit") {
      el.textContent = String(v).slice(0, 7);
      el.href = `https://github.com/iladin/cobolc/commit/${v}`;
    } else el.textContent = typeof v === "number" ? fmt(v) : v;
  }
}

// ------------------------------------------------------------ page 1: banner
async function banner(d) {
  const el = $("#banner");
  const narrow = el.clientWidth < 640;     // a phone: smaller letters, so they can be bigger
  const big = bigText("COBOLC", narrow ? { sx: 1, sy: 1, gap: 2 } : { sx: 3, sy: 2, gap: 4 });
  const width = Math.max(...big.map((l) => l.length)) + 4;
  el.style.setProperty("--cols", width);
  const rule = "*".repeat(width);
  const fit = (s) => (s.length > width ? s.slice(0, width) : s);
  const tests = d ? d.tests.total : 49;
  const lines = [
    rule,
    narrow ? fit("**** JOB 00042  COBOLC".padEnd(width - 10) + "START ****")
           : fit(`**** START  JOB 00042  COBOLC  ROOM 0042  ${d?.built || ""}`.padEnd(width - 10) + "START ****"),
    rule,
    "",
    ...big.map((l) => "  " + l),
    "",
    rule,
    narrow ? fit(`  ${tests} TESTS.  ALL RC=42.`)
           : fit(`  DISTRIBUTION:  1 C COMPILER (IN COBOL)   1 DOOM (IN COBOL)   1 SNAKE   ${tests} TESTS (ALL RC=42)`),
    rule,
  ];
  await printInto(el, lines, { lps: 60 });
  const end = bigText("STOP RUN", { sx: 2, sy: 1 });
  const ew = Math.max(...end.map((l) => l.length)) + 4;
  const tb = $("#trailer-banner");
  tb.style.setProperty("--cols", ew);
  tb.textContent = ["*".repeat(ew), "", ...end.map((l) => "  " + l), "", "*".repeat(ew)].join("\n");
}

// ------------------------------------------------------------ page 2: pipeline
async function pipeline(d) {
  if (!d) return;
  const list = $("#stages"), view = $("#stage-view"), meta = $("#stage-meta");
  const cache = new Map();
  const show = async (s, btn) => {
    for (const b of list.querySelectorAll(".stage-btn")) b.setAttribute("aria-selected", b === btn ? "true" : "false");
    meta.innerHTML = `<span><b>${s.name}</b></span><span>made by ${s.tool}</span><span>${fmt(s.lines)} lines</span><span>${fmt(s.bytes)} bytes</span>`;
    let text = s.text;
    if (!text) {
      if (!cache.has(s.file)) cache.set(s.file, await (await fetch(s.file)).text());
      text = cache.get(s.file);
    }
    view.innerHTML = highlight(text.replace(/\n$/, ""), s.lang);
    view.scrollTop = 0;
  };
  d.pipeline.forEach((s, i) => {
    const li = document.createElement("li");
    const b = document.createElement("button");
    b.className = "stage-btn"; b.type = "button"; b.setAttribute("role", "tab");
    const count = s.lang === "txt" ? `${fmt(Math.round(s.bytes / 1024))} KB` : `${fmt(s.lines)} lines`;
    b.innerHTML = `<b>${s.name}</b><span class="tool">${s.tool}</span><span class="count">${count}</span>`;
    b.addEventListener("click", () => show(s, b));
    li.appendChild(b); list.appendChild(li);
    if (i === 0) show(s, b);
  });
}

// ------------------------------------------------------------ page 4: ouroboros
function ouroboros(d) {
  if (!d) return;
  const svg = $("#snake-svg"), body = $("#laps tbody"), cap = $("#lap-caption");
  const NS = "http://www.w3.org/2000/svg";
  const R = 128, C = 200;
  svg.setAttribute("viewBox", "-70 -6 540 412");
  const stations = [["COBOL", 0], ["cobc", 90], ["C", 180], ["cobolc", 270]];
  let html = `<circle cx="${C}" cy="${C}" r="${R}" fill="none" stroke="#1e2233" stroke-width="34"/>
    <circle cx="${C}" cy="${C}" r="${R}" fill="none" stroke="#dcebd8" stroke-width="26" stroke-dasharray="7 5"/>
    <g id="snake-head"><g transform="translate(${C} ${C - R})">
      <path d="M -6 -26 L 34 0 L -6 26 Z" fill="#1e2233"/><circle cx="12" cy="-7" r="4" fill="#fbfbf6"/><circle cx="13" cy="-7" r="1.8" fill="#c42b1c"/>
      <path d="M 34 0 l 12 -5 m -12 5 l 12 5" stroke="#c42b1c" stroke-width="2.5" fill="none"/></g></g>
    <path d="M ${C - 12} ${C - R - 4} l -16 -10 l 0 28 z" fill="#1e2233"/>`;
  for (const [name, a] of stations) {
    const rad = (a - 90) * Math.PI / 180, x = C + (R + 0) * Math.cos(rad), y = C + R * Math.sin(rad);
    const lx = C + (R + 30) * Math.cos(rad), ly = C + (R + 34) * Math.sin(rad);
    html += `<circle cx="${x}" cy="${y}" r="9" fill="#fbfbf6" stroke="#1e2233" stroke-width="3"/>
      <text class="seg-label" x="${lx}" y="${ly + 6}" text-anchor="${a === 90 ? "start" : a === 270 ? "end" : "middle"}" font-family="Courier Prime, monospace" font-weight="700" font-size="20" fill="#1e2233">${name}</text>`;
  }
  html += `<text x="${C}" y="${C + 8}" text-anchor="middle" font-family="Caveat, cursive" font-weight="700" font-size="30" fill="#c42b1c" id="lap-n">press me</text>`;
  svg.innerHTML = html;
  const head = svg.querySelector("#snake-head");
  const laps = d.ouroboros;
  let i = 0, angle = 0, busy = false;
  const add = (row) => {
    const tr = document.createElement("tr"); tr.className = "new";
    tr.innerHTML = `<td>${row.lap}</td><td>${row.what}</td><td class="num">${row.size}</td><td class="num">${row.growth || ""}</td>`;
    body.appendChild(tr);
    cap.textContent = row.caption || "";
  };
  add(laps[0]); i = 1;
  $("#snake").addEventListener("click", () => {
    if (busy) return;
    if (i >= laps.length) {
      cap.textContent = "That's as far as anyone has taken it. The next lap would compile 12 MB of COBOL into C that no machine on hand has the memory to compile. The snake is full.";
      return;
    }
    busy = true;
    const quick = matchMedia("(prefers-reduced-motion: reduce)").matches;
    const from = angle; angle += 90;
    const t0 = performance.now(), dur = quick ? 1 : 700;
    const step = (t) => {
      const k = Math.min(1, (t - t0) / dur), e = 1 - Math.pow(1 - k, 3);
      head.setAttribute("transform", `rotate(${from + (angle - from) * e} ${C} ${C})`);
      if (k < 1) requestAnimationFrame(step);
      else { add(laps[i]); svg.querySelector("#lap-n").textContent = `step ${i}`; i++; busy = false; }
    };
    requestAnimationFrame(step);
  });
}

// ------------------------------------------------------------ page 5: speed
function speed(d) {
  if (!d) return;
  const tb = $("#bench-table tbody"), sel = $("#race-bench");
  for (const b of d.bench) {
    const tr = document.createElement("tr");
    const ratio = b.now / b.native;
    tr.innerHTML = `<td>${b.name}</td><td>${b.what}</td><td class="num">${b.before.toFixed(3)} s</td><td class="num">${b.now.toFixed(3)} s</td><td class="num">${b.native.toFixed(3)} s</td><td class="num">about ${fmt(Math.round(ratio))}&times;</td>`;
    tb.appendChild(tr);
    const o = document.createElement("option"); o.value = b.name; o.textContent = `${b.name}: ${b.what}`; sel.appendChild(o);
  }
  const wrap = document.createElement("div"); wrap.className = "bench-scroll";
  $("#bench-table").replaceWith(wrap); wrap.appendChild(tb.parentElement);
  sel.value = "fib";
  const fib = d.bench.find((x) => x.name === "fib");
  const note = document.querySelector(".note-speed");
  if (fib && note) note.innerHTML = `${fib.now.toFixed(3)} s for fib(25).<br>we consider this<br>a win.`;
  let raf = 0;
  $("#race-go").addEventListener("click", () => {
    cancelAnimationFrame(raf);
    const b = d.bench.find((x) => x.name === sel.value);
    const SLOW = 100, tn = b.native * SLOW, tc = b.now * SLOW;
    const cn = $("#car-native"), cc = $("#car-cobol"), ln = $("#t-native"), lc = $("#t-cobol");
    const track = cn.parentElement.clientWidth - cn.clientWidth;
    const t0 = performance.now();
    const step = (t) => {
      const s = (t - t0) / 1000;
      cn.style.transform = `translateX(${Math.min(1, s / tn) * track}px)`;
      cc.style.transform = `translateX(${Math.min(1, s / tc) * track}px)`;
      ln.textContent = s >= tn ? `${b.native.toFixed(3)} s` : `${(s / SLOW).toFixed(3)} s`;
      lc.textContent = s >= tc ? `${b.now.toFixed(3)} s` : `${(s / SLOW).toFixed(3)} s`;
      if (s < tc) raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
  });
}

// ------------------------------------------------------------ page 6: incidents
function incidents(d) {
  if (!d) return;
  const host = $("#incident-list");
  d.incidents.forEach((x, i) => {
    const el = document.createElement("details");
    el.className = "incident";
    el.innerHTML = `<summary><span class="no">INC-${String(i + 1).padStart(4, "0")}</span><span class="headline">${x.headline}</span></summary>
      <dl><dt>Severity</dt><dd>${x.severity}</dd><dt>Symptom</dt><dd>${x.symptom}</dd><dt>Cause</dt><dd>${x.cause}</dd>
      <dt>Fix</dt><dd>${x.fix}</dd><dt>Test</dt><dd><code>${x.test}</code></dd>
      <dt>Status</dt><dd><span class="stamp">closed</span></dd></dl>`;
    host.appendChild(el);
  });
}

// ------------------------------------------------------------ page 9: job log
function joblog(d) {
  if (!d) return;
  const out = $("#joblog-out");
  const days = ["SUNDAY", "MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY"];
  const mon = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"];
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
  let day = "", html = `<span class="ts">J E S 2   J O B   L O G  --  S Y S T E M   C B L 1  --  N O D E   G I T H U B</span>\n\n`;
  for (const c of d.gitlog) {
    const t = new Date(c.t * 1000);
    const dkey = t.toISOString().slice(0, 10);
    if (dkey !== day) {
      day = dkey;
      html += `<span class="ts">------ ${days[t.getUTCDay()]}, ${String(t.getUTCDate()).padStart(2, "0")} ${mon[t.getUTCMonth()]} ${t.getUTCFullYear()} ------</span>\n`;
    }
    const ts = t.toISOString().slice(11, 19).replace(/:/g, ".");
    const ms = /^Milestone|DOOM|Ouroboros|cobolc compiles/.test(c.s);
    const code = ms ? "$HASP395" : "IEF403I ";
    html += `<span class="ts">${ts} JOB00042</span>  ${code} <span class="${ms ? "ms" : ""}">${esc(c.s)}</span>  <span class="ts">${c.h}</span>\n`;
  }
  html += `\n<span class="ts">${d.gitlog.length} STEPS.  MAXIMUM CONDITION CODE 0042.</span>`;
  const doom = d.gitlog.find((c) => /DOOM/.test(c.s)), self = d.gitlog.find((c) => /compiles cobolc/.test(c.s));
  if (doom) {
    const hm = (s) => `${Math.floor(s / 3600)} hours and ${Math.round((s % 3600) / 60)} minutes`;
    const t0 = d.gitlog[0].t;
    $("#log-intro").innerHTML = `From an empty repository to DOOM in ${hm(doom.t - t0)}` + (self ? `, and to compiling itself in ${hm(self.t - t0)}` : "") +
      `, going by commit timestamps. Taken from <code>git log</code> when this page was built.`;
  }
  out.innerHTML = html;
}

// ------------------------------------------------------------ DOOM's COBOL
function doomCobol(d) {
  const tabs = $("#doom-tabs"), view = $("#doom-listing");
  if (!d || !d.doom.snippets || !tabs) return;
  const show = async (s, btn) => {
    for (const b of tabs.children) b.setAttribute("aria-selected", b === btn ? "true" : "false");
    view.innerHTML = highlight((await (await fetch(s.file)).text()).replace(/\n$/, ""), "cob");
    view.scrollTop = 0;
  };
  d.doom.snippets.forEach((s, i) => {
    const b = document.createElement("button");
    b.type = "button"; b.setAttribute("role", "tab");
    b.textContent = `${s.name} (${s.lines} lines)`;
    b.addEventListener("click", () => show(s, b));
    tabs.appendChild(b);
    if (i === 0) show(s, b);
  });
}

// ------------------------------------------------------------ easter eggs
function eggs() {
  const konami = ["ArrowUp", "ArrowUp", "ArrowDown", "ArrowDown", "ArrowLeft", "ArrowRight", "ArrowLeft", "ArrowRight", "b", "a"];
  let k = 0;
  addEventListener("keydown", (e) => {
    if (e.target.closest("input, textarea, select, .crt")) return;
    k = e.key === konami[k] ? k + 1 : e.key === konami[0] ? 1 : 0;
    if (k === konami.length) {
      k = 0;
      document.body.classList.toggle("enterprise");
    }
  });
  console.log("%c" + bigText("COBOL").join("\n"), "font: 8px monospace; color: #1e2233");
  console.log("You opened the developer tools. In 1959 this was a screwdriver.\nThe source: https://github.com/iladin/cobolc");
}

(async function main() {
  const d = await loadData();
  site.data = d;
  if (d) fillStats(d);
  eggs();
  banner(d);
  pipeline(d);
  ouroboros(d);
  speed(d);
  incidents(d);
  joblog(d);
  doomCobol(d);
  initConsole(site);
  initPunch(site);
  initDoom(site);
  initTranslate(site);
})();
