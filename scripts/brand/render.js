// Renders the brand SVGs to PNG with Chromium, and builds preview sheets.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const OUT = process.env.BRAND_OUT || path.join(__dirname, 'out');

async function shot(page, html, file, w, h, transparent = true) {
  await page.setViewportSize({ width: w, height: h });
  await page.setContent(`<html><body style="margin:0;background:transparent">${html}</body></html>`);
  await page.screenshot({ path: file, omitBackground: transparent, clip: { x: 0, y: 0, width: w, height: h } });
}

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  const names = ['midnight', 'emerald', 'obsidian'];
  for (const n of names) {
    const icon = fs.readFileSync(path.join(OUT, `icon-${n}.svg`), 'utf8');
    await shot(page, icon, path.join(OUT, `icon-${n}-1024.png`), 1024, 1024);
    for (const t of ['dark', 'light']) {
      const svg = fs.readFileSync(path.join(OUT, `logo-${n}-${t}.svg`), 'utf8');
      const m = svg.match(/width="(\d+)" height="(\d+)"/);
      await shot(page, svg, path.join(OUT, `logo-${n}-${t}.png`), +m[1], +m[2], false);
    }
  }
  // Preview sheet: each variant at large size, Dock size and small sizes,
  // on a light and a dark desktop, plus the logotype.
  const img = (f) => 'data:image/png;base64,' + fs.readFileSync(path.join(OUT, f)).toString('base64');
  const rows = names.map((n) => `
    <div class="row">
      <div class="title">${n}</div>
      <div class="pair">
        <div class="desk light"><img src="${img(`icon-${n}-1024.png`)}" width="300"><img src="${img(`icon-${n}-1024.png`)}" width="128"><img src="${img(`icon-${n}-1024.png`)}" width="64"><img src="${img(`icon-${n}-1024.png`)}" width="32"><img src="${img(`icon-${n}-1024.png`)}" width="16"></div>
        <div class="desk dark"><img src="${img(`icon-${n}-1024.png`)}" width="300"><img src="${img(`icon-${n}-1024.png`)}" width="128"><img src="${img(`icon-${n}-1024.png`)}" width="64"><img src="${img(`icon-${n}-1024.png`)}" width="32"><img src="${img(`icon-${n}-1024.png`)}" width="16"></div>
      </div>
      <div class="pair logos"><img src="${img(`logo-${n}-dark.png`)}" height="150"><img src="${img(`logo-${n}-light.png`)}" height="150"></div>
    </div>`).join('');
  const html = `<style>
    body{margin:0;font:600 20px -apple-system,Helvetica,sans-serif;background:#d9d6cf}
    .row{padding:28px 36px;border-bottom:1px solid #bbb}
    .title{text-transform:uppercase;letter-spacing:.2em;color:#333;margin-bottom:14px}
    .pair{display:flex;gap:24px}
    .desk{display:flex;align-items:center;gap:26px;padding:18px 26px;border-radius:14px}
    .light{background:#ECEBF0}.dark{background:#1E1E22}
    .logos{margin-top:18px}.logos img{border-radius:10px}
  </style>${rows}`;
  await page.setViewportSize({ width: 1900, height: 1200 });
  await page.setContent(html);
  const h = await page.evaluate(() => document.body.scrollHeight);
  await page.setViewportSize({ width: 1900, height: h });
  await page.screenshot({ path: path.join(OUT, 'preview-all.png'), fullPage: true });
  await browser.close();
  console.log('rendered');
})();
