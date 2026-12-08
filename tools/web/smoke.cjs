// node tools/web/smoke.cjs URL: the page, in Chromium. It must load without
// errors, fill in its numbers, and its live compiler must turn fib's IR into
// COBOL (the real translator, in WebAssembly, in the browser).
const { chromium } = require("playwright");
(async () => {
  const url = process.argv[2];
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  const problems = [];
  page.on("pageerror", (e) => problems.push(`page error: ${e.message}`));
  page.on("console", (m) => { if (m.type() === "error") problems.push(`console: ${m.text()}`); });
  page.on("requestfailed", (r) => { if (new URL(r.url()).hostname === "localhost") problems.push(`failed: ${r.url()}`); });
  await page.goto(url, { waitUntil: "networkidle" });
  const steps = await page.locator("#stages .stage-btn").count();
  if (steps < 5) problems.push(`pipeline shows ${steps} stages`);
  const incidents = await page.locator(".incident").count();
  if (incidents < 5) problems.push(`${incidents} incidents`);
  await page.click("#translate");
  await page.waitForFunction(() => /Done\.|stopped/.test(document.querySelector("#translate-status").textContent), null, { timeout: 120000 });
  const status = await page.textContent("#translate-status");
  const cob = await page.textContent("#cob-out");
  if (!/^Done\./.test(status) || !cob.includes('PROGRAM-ID. CFN-0001 AS "c_fib"')) problems.push(`live compiler: ${status}`);
  console.log(`page: ${steps} pipeline stages, ${incidents} incidents; live compiler: ${status}`);
  await browser.close();
  if (problems.length) { console.error(problems.join("\n")); process.exit(1); }
})();
