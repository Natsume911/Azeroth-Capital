// Draws one share image (Open Graph, 1200×630) per page and language into
// site/assets/og/<lang>-<page>.png, from the pages build.py lists
// (python3 site/build.py --og-manifest): the page's title in Cinzel, a line
// under it, and a real screenshot of the app beside them where one fits.
// It also draws the promotional video's poster in each language
// (site/assets/video/promo-<lang>-poster.webp, 1920×1080): the home page's
// promise over the video's own ground.
// Run it after adding or renaming a page or a guide, or changing the home
// page's title, then commit the images:
//
//     node site/og.js            # every page, and the posters
//     node site/og.js en-home    # only the files whose names start so
//     node site/og.js video/     # only the posters
//
// Needs Playwright with Chromium. The PNGs are then reduced to 256 colours
// with Pillow (python3), when it is installed, to keep them small; the
// posters need Pillow (for WebP).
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

// The video's poster: dark ground, gold dust, the medallion, the promise in
// two lines (white, then gold) and a price line along the foot, as the
// video's opening card. The dust and the line are drawn from a fixed seed:
// the same picture every time.
function poster(item) {
  let seed = 20261214;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  let dust = "";
  for (let i = 0; i < 80; i++) {
    const x = rnd() * 1920, y = rnd() * 1000, r = 2 + rnd() * rnd() * 9, o = 0.12 + rnd() * 0.6;
    dust += `<circle cx="${x.toFixed(0)}" cy="${y.toFixed(0)}" r="${r.toFixed(1)}" fill="url(#mote)" opacity="${o.toFixed(2)}"/>`;
  }
  const pts = [];
  for (let x = 0, v = 0; x <= 1920; x += 32) {
    v = Math.max(-14, Math.min(14, v + (rnd() - 0.5) * 16));
    pts.push(`${x},${(916 - 52 * Math.sin((Math.PI * x) / 1920) * (0.6 + 0.4 * Math.sin(x / 520)) + v).toFixed(1)}`);
  }
  const line = "M" + pts.join(" L");
  const [l1, l2] = item.title;
  return `<!doctype html><html lang="${item.lang}"><head><meta charset="utf-8"><style>
@font-face { font-family: Cinzel; font-weight: 600; src: url("${file("fonts/cinzel-latin-600-normal.woff2")}") format("woff2"); }
html, body { margin: 0; width: 1920px; height: 1080px; overflow: hidden; background: #0B0A08; }
.c { position: relative; width: 1920px; height: 1080px; overflow: hidden;
     background: radial-gradient(30% 40% at 50% 40%, rgba(150, 112, 46, .30), transparent 72%), radial-gradient(75% 85% at 50% 45%, #19140D, #0B0A08 78%); }
svg { position: absolute; inset: 0; }
.mark { position: absolute; left: 50%; top: 284px; width: 120px; transform: translateX(-50%); filter: drop-shadow(0 0 36px rgba(217, 184, 102, .45)); }
.t { position: absolute; left: 90px; right: 90px; top: 452px; text-align: center; font: 600 98px/1.24 Cinzel, Georgia, serif; text-transform: uppercase; letter-spacing: .035em; white-space: nowrap; }
.t span { display: block; }
.l1 { color: #F4EEDF; }
.l2 { background: linear-gradient(180deg, #F8E2A2, #D9B866 55%, #B08A3C); -webkit-background-clip: text; background-clip: text; color: transparent; }
.sub { position: absolute; left: 90px; right: 90px; top: 772px; text-align: center; white-space: nowrap; font: 500 24px/1 -apple-system, "Segoe UI", Inter, Roboto, Arial, sans-serif; letter-spacing: .32em; text-transform: uppercase; color: #BDB5A6; }
</style></head><body><div class="c">
<svg viewBox="0 0 1920 1080" aria-hidden="true"><defs>
  <radialGradient id="mote"><stop offset="0" stop-color="#F6DE9A" stop-opacity="1"/><stop offset=".35" stop-color="#D9B866" stop-opacity=".55"/><stop offset="1" stop-color="#D9B866" stop-opacity="0"/></radialGradient>
  <linearGradient id="under" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#D9B866" stop-opacity=".10"/><stop offset="1" stop-color="#D9B866" stop-opacity="0"/></linearGradient>
  <filter id="glow" x="-5%" y="-50%" width="110%" height="200%"><feGaussianBlur stdDeviation="6"/></filter>
</defs>${dust}
  <path d="${line} L1920,1080 L0,1080 Z" fill="url(#under)"/>
  <path d="${line}" fill="none" stroke="#D9B866" stroke-opacity=".55" stroke-width="7" filter="url(#glow)"/>
  <path d="${line}" fill="none" stroke="#E6C677" stroke-opacity=".85" stroke-width="2.2"/>
</svg>
<img class="mark" src="${file("mark.svg")}" alt="">
<div class="t" id="t"><span class="l1">${esc(l1)}</span><span class="l2">${esc(l2)}</span></div>
<div class="sub" id="s">${esc(item.sub)}</div>
</div><script>
// Shrink the title, then the line under it, until each fits the width.
window.fit = function () {
  var t = document.getElementById("t"), s = document.getElementById("s");
  var ts = parseFloat(getComputedStyle(t).fontSize), ss = parseFloat(getComputedStyle(s).fontSize);
  function wide(el) { return Array.prototype.some.call(el.children.length ? el.children : [el], function (x) { return x.scrollWidth > el.clientWidth + 1; }); }
  while (wide(t) && ts > 50) { ts -= 2; t.style.fontSize = ts + "px"; }
  while (wide(s) && ss > 16) { ss -= 1; s.style.fontSize = ss + "px"; }
  return wide(t) || wide(s) ? "overflow" : "ok";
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
  const posters = [];  // [drawn PNG, the WebP it becomes]
  for (const item of items) {
    const [w, h] = item.poster ? [1920, 1080] : [1200, 630];
    await page.setViewportSize({ width: w, height: h });
    const name = item.file.replace(/\//g, "-").replace(/\.(png|webp)$/, "");
    const src = path.join(tmp, name + ".html");
    fs.writeFileSync(src, item.poster ? poster(item) : html(item));
    await page.goto(pathToFileURL(src).href, { waitUntil: "load" });
    await page.evaluate(() => document.fonts.ready);
    await page.evaluate(() => Promise.all([...document.images].map((i) => (i.complete ? null : new Promise((r) => { i.onload = i.onerror = r; })))));
    const fit = await page.evaluate(() => window.fit());
    if (fit !== "ok") console.warn(`${item.file}: the text does not fit`);
    const out = item.poster ? path.join(tmp, name + ".png") : path.join(OUT, item.file);
    await page.screenshot({ path: out, clip: { x: 0, y: 0, width: w, height: h } });
    if (item.poster) posters.push([out, path.join(ASSETS, item.file)]);
    else written.push(out);
  }
  await browser.close();
  // The posters as WebP (the video's poster attribute and the press kit).
  if (posters.length) {
    try {
      execFileSync("python3", ["-c", [
        "import sys",
        "from PIL import Image",
        "args = sys.argv[1:]",
        "for src, dst in zip(args[::2], args[1::2]):",
        "    Image.open(src).convert('RGB').save(dst, 'WEBP', quality=86, method=6)",
      ].join("\n"), ...posters.flat()], { stdio: "inherit" });
      for (const [, dst] of posters) console.log(`${path.relative(HERE, dst)}  ${Math.round(fs.statSync(dst).size / 1024)} KB`);
    } catch (e) {
      console.warn("Pillow not available: the posters were not written.");
    }
  }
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
