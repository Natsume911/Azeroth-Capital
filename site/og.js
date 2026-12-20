// Draws one share image (Open Graph, 1200×630) per page and language into
// site/assets/og/<lang>-<page>.png, from the pages build.py lists
// (python3 site/build.py --og-manifest): the page's title in Cinzel, a line
// under it, and a real screenshot of the app beside them where one fits.
// Run it after adding or renaming a page or a guide, then commit the images:
//
//     node site/og.js            # every page
//     node site/og.js en-home    # only the files whose names start so
//
// Needs Playwright with Chromium. The PNGs are then reduced to 256 colours
// with Pillow (python3), when it is installed, to keep them small.
"use strict";
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { pathToFileURL } = require("url");

const HERE = __dirname;
const ASSETS = path.join(HERE, "assets");
const OUT = path.join(ASSETS, "og");
const file = (rel) => pathToFileURL(path.join(ASSETS, rel)).href;

function esc(s) {
  return String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
}

function html(item) {
  const shot = item.shot ? `<div class="shot"><img src="${file(item.shot)}" alt=""></div>` : `<img class="mark-bg" src="${file("mark.svg")}" alt="">`;
  return `<!doctype html><html lang="${item.lang}"><head><meta charset="utf-8"><style>
@font-face { font-family: Cinzel; font-weight: 500; src: url("${file("fonts/cinzel-latin-500-normal.woff2")}") format("woff2"); }
@font-face { font-family: Cinzel; font-weight: 600; src: url("${file("fonts/cinzel-latin-600-normal.woff2")}") format("woff2"); }
html, body { margin: 0; width: 1200px; height: 630px; overflow: hidden; background: #0F0E0C; }
.c { position: relative; width: 1200px; height: 630px; overflow: hidden; color: #EDE8DC;
     font-family: -apple-system, "Segoe UI", Inter, Roboto, "Helvetica Neue", Arial, sans-serif;
     background: radial-gradient(70% 90% at 0% 0%, rgba(217,184,102,.20), transparent 60%),
                 radial-gradient(45% 60% at 100% 100%, rgba(60,196,143,.08), transparent 70%), #0F0E0C; }
.c::after { content: ""; position: absolute; inset: 16px; border: 1px solid rgba(217,184,102,.22); border-radius: 22px; pointer-events: none; }
.text { position: absolute; left: 72px; top: 62px; bottom: 58px; width: ${item.shot ? 560 : 760}px; display: flex; flex-direction: column; }
.brand { display: flex; align-items: center; gap: 14px; font: 600 22px/1 Cinzel; letter-spacing: .16em; color: #F0D592; }
.brand img { width: 34px; height: 35px; }
.brand em { font-style: normal; font-weight: 500; color: #D9B866; font-size: .72em; letter-spacing: .38em; }
.kicker { margin-top: 44px; font: 650 15px/1.4 inherit; letter-spacing: .18em; text-transform: uppercase; color: #D9B866; }
h1 { margin: 14px 0 0; font: 600 ${item.shot ? 54 : 64}px/1.12 Cinzel; letter-spacing: .005em;
     background: linear-gradient(180deg, #FFF6DD, #F0D592 55%, #D9B866); -webkit-background-clip: text; background-clip: text; color: transparent; }
.nb { white-space: nowrap; }
.sub { margin: 22px 0 0; font-size: ${item.shot ? 23 : 26}px; line-height: 1.45; color: #ABA498; }
.foot { margin-top: auto; padding-top: 28px; display: flex; gap: 16px; align-items: center; font-size: 18px; color: #8A8377; }
.foot b { color: #D9B866; font-weight: 650; letter-spacing: .02em; }
.foot i { width: 5px; height: 5px; border-radius: 50%; background: #5a5244; }
.shot { position: absolute; left: 676px; top: 96px; width: 820px; border-radius: 16px; overflow: hidden;
        border: 1px solid rgba(217,184,102,.32); box-shadow: 0 30px 80px rgba(0,0,0,.65), 0 0 70px rgba(217,184,102,.10); }
.shot img { display: block; width: 100%; }
.mark-bg { position: absolute; right: -60px; top: 130px; width: 400px; opacity: .06; }
</style></head><body><div class="c">
${shot}
<div class="text">
  <div class="brand"><img src="${file("mark.svg")}" alt=""><span>AZEROTH <em>CAPITAL</em></span></div>
  <div class="kicker">${esc(item.kicker)}</div>
  <h1 id="t">${esc(item.title).replace(/(\d+)-(\d+)/g, '<span class="nb">$1-$2</span>')}</h1>
  <p class="sub" id="s">${esc(item.sub)}</p>
  <div class="foot"><b>azerothcapital.com</b><i></i><span>${esc(item.foot)}</span></div>
</div></div>
<script>
// Shrink the title, then the line under it, until the column fits (called
// once the fonts are in: Cinzel is wider than the fallback).
window.fit = function () {
  var box = document.querySelector(".text"), t = document.getElementById("t"), s = document.getElementById("s");
  var ts = parseFloat(getComputedStyle(t).fontSize), ss = parseFloat(getComputedStyle(s).fontSize);
  function over() { return box.scrollHeight > box.clientHeight + 1; }
  while (over() && ts > 34) { ts -= 2; t.style.fontSize = ts + "px"; }
  while (over() && ss > 17) { ss -= 1; s.style.fontSize = ss + "px"; }
  return over() ? "overflow" : "ok";
};
</script></body></html>`;
}

async function main() {
  const only = process.argv.slice(2);
  const manifest = JSON.parse(execFileSync("python3", [path.join(HERE, "build.py"), "--og-manifest"], { encoding: "utf-8" }));
  const items = manifest.filter((x) => !only.length || only.some((o) => x.file.startsWith(o)));
  fs.mkdirSync(OUT, { recursive: true });
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "og-"));
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 1 });
  const written = [];
  for (const item of items) {
    const src = path.join(tmp, item.file.replace(/\.png$/, ".html"));
    fs.writeFileSync(src, html(item));
    await page.goto(pathToFileURL(src).href, { waitUntil: "load" });
    await page.evaluate(() => document.fonts.ready);
    await page.evaluate(() => Promise.all([...document.images].map((i) => (i.complete ? null : new Promise((r) => { i.onload = i.onerror = r; })))));
    const fit = await page.evaluate(() => window.fit());
    if (fit !== "ok") console.warn(`${item.file}: the text does not fit`);
    const out = path.join(OUT, item.file);
    await page.screenshot({ path: out, clip: { x: 0, y: 0, width: 1200, height: 630 } });
    written.push(out);
  }
  await browser.close();
  fs.rmSync(tmp, { recursive: true, force: true });
  // 256 colours: a quarter of the size, the same look.
  try {
    execFileSync("python3", ["-c", [
      "import sys",
      "from PIL import Image",
      "for f in sys.argv[1:]:",
      "    im = Image.open(f).convert('RGB')",
      "    im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.FLOYDSTEINBERG).save(f, optimize=True)",
    ].join("\n"), ...written], { stdio: "inherit" });
  } catch (e) {
    console.warn("Pillow not available: the images stay full-colour.");
  }
  for (const f of written) console.log(`${path.relative(HERE, f)}  ${Math.round(fs.statSync(f).size / 1024)} KB`);
}

main().catch((e) => { console.error(e); process.exit(1); });
