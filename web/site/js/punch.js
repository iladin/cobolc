// IBM 029 keypunch: 80 columns, 12 rows (12, 11, 0, 1..9), Hollerith code.
const ROWS = ["12", "11", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9"];
const CODE = { " ": [], "&": ["12"], "-": ["11"], "/": ["0", "1"], ".": ["12", "3", "8"], "<": ["12", "4", "8"], "(": ["12", "5", "8"],
  "+": ["12", "6", "8"], "|": ["12", "7", "8"], "!": ["11", "2", "8"], "$": ["11", "3", "8"], "*": ["11", "4", "8"], ")": ["11", "5", "8"],
  ";": ["11", "6", "8"], "¬": ["11", "7", "8"], ",": ["0", "3", "8"], "%": ["0", "4", "8"], "_": ["0", "5", "8"], ">": ["0", "6", "8"],
  "?": ["0", "7", "8"], ":": ["2", "8"], "#": ["3", "8"], "@": ["4", "8"], "'": ["5", "8"], "=": ["6", "8"], '"': ["7", "8"] };
for (let d = 0; d <= 9; d++) CODE[String(d)] = [String(d)];
"ABCDEFGHI".split("").forEach((c, i) => { CODE[c] = ["12", String(i + 1)]; });
"JKLMNOPQR".split("").forEach((c, i) => { CODE[c] = ["11", String(i + 1)]; });
"STUVWXYZ".split("").forEach((c, i) => { CODE[c] = ["0", String(i + 2)]; });

const W = 740, H = 330, X0 = 24, DX = 8.75, Y0 = 26, DY = 25;
const colX = (c) => X0 + c * DX;
const rowY = (r) => Y0 + r * DY;

export function cardSVG(text, { punched = 80 } = {}) {
  text = text.toUpperCase().padEnd(80).slice(0, 80);
  let s = `<path d="M 18 0 L ${W} 0 L ${W} ${H} L 0 ${H} L 0 18 Z" fill="#f2e4b8" stroke="#c9b680"/>`;
  // zones of a COBOL coding card
  const zone = (c0, c1, label) => {
    s += `<rect x="${colX(c0) - 3}" y="${H - 16}" width="${colX(c1) - colX(c0) + 6}" height="12" fill="none" stroke="#b5a06a" stroke-width="1"/>`
      + `<text x="${(colX(c0) + colX(c1)) / 2}" y="${H - 7}" font-size="8" text-anchor="middle" fill="#8a7440" font-family="Courier Prime, monospace">${label}</text>`;
  };
  zone(0, 5, "SEQUENCE"); zone(6, 6, "I"); zone(7, 10, "A"); zone(11, 71, "B"); zone(72, 79, "IDENTIFICATION");
  for (let c = 0; c < 80; c++) {
    for (let r = 2; r < 12; r++) {
      s += `<text x="${colX(c) + 2.5}" y="${rowY(r) + 4}" font-size="6.5" text-anchor="middle" fill="#a8925a" font-family="Courier Prime, monospace">${ROWS[r]}</text>`;
    }
  }
  for (let c = 0; c < Math.min(punched, 80); c++) {
    const ch = text[c];
    const holes = CODE[ch] ?? CODE["?"];
    if (ch !== " ") s += `<text x="${colX(c) + 2.5}" y="12" font-size="9" text-anchor="middle" fill="#3a3020" font-family="Courier Prime, monospace" font-weight="700">${ch.replace("&", "&amp;").replace("<", "&lt;")}</text>`;
    for (const h of holes) {
      const r = ROWS.indexOf(h);
      s += `<rect x="${colX(c)}" y="${rowY(r) - 2}" width="5" height="11" fill="#20242c"/>`;
    }
  }
  return s;
}

export function initPunch(site) {
  const svg = document.querySelector("#card"), input = document.querySelector("#card-text"), status = document.querySelector("#card-status");
  if (!svg) return;
  const draw = (n) => { svg.innerHTML = cardSVG(input.value, { punched: n }); };
  draw(80);
  input.addEventListener("input", () => draw(80));
  document.querySelector("#card-punch").addEventListener("click", () => {
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return draw(80);
    let c = 0;
    const id = setInterval(() => { draw(++c); if (c >= 80) clearInterval(id); }, 18);   // a real 029 did about 18 columns a second
    status.textContent = "Punching at 55 columns a second, which is three times faster than an IBM 029.";
  });
  document.querySelector("#card-save").addEventListener("click", () => {
    const blob = new Blob([`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}">${cardSVG(input.value)}</svg>`], { type: "image/svg+xml" });
    const a = document.createElement("a"); a.href = URL.createObjectURL(blob); a.download = "cobolc-card.svg"; a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  });
  document.querySelector("#card-deck").addEventListener("click", async () => {
    const d = site.data;
    if (!d) return;
    const fib = d.pipeline.find((s) => s.lang === "cob");
    const text = await (await fetch(fib.file)).text();
    const lines = text.split("\n").filter((l) => l.length);
    let i = 0;
    const deal = () => {
      if (i >= lines.length) {
        const mm = d.doom.cob_lines * 0.178;
        status.textContent = `fib.cob is ${lines.length} cards. DOOM's COBOL would be ${d.doom.cob_lines.toLocaleString()} cards: a stack ${(mm / 1000).toFixed(1)} metres tall, or ${Math.ceil(d.doom.cob_lines / 2000)} boxes of 2,000.`;
        return;
      }
      input.value = (String((i + 1) * 100).padStart(6, "0") + " " + lines[i].replace(/\t/g, "    ")).slice(0, 72).padEnd(72) + "FIBCOB  ";
      draw(80);
      status.textContent = `Card ${i + 1} of ${lines.length}`;
      i++;
      setTimeout(deal, matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 140);
    };
    deal();
  });
}
