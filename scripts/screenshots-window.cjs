// Screenshots of the app's window for the README, the website and the
// CurseForge gallery: the Windows app's page in a browser, on the fictional
// demo market, at 1440 × 900 and twice the pixels, then saved as 2000-pixel
// JPEGs. Needs Playwright with Chromium, Python with Pillow, and the window's
// development server (desktop/README.md):
//
//   cargo build -p capital-desktop --features dev-server
//   (cd desktop && npm ci && npx vite build)
//   (cd desktop && ../target/debug/capital-desktop-dev --dist dist --data /tmp/ac-shots --demo) &
//   node scripts/screenshots-window.cjs en /tmp/shots
//   node scripts/screenshots-window.cjs it /tmp/shots
//
// The language is set in the app's own settings and the demo seeded again,
// so the engine's sentences follow it too. The demo's banner is left out of
// the pictures: the DEMO badge and the footer still say what they show.
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const BASE = process.env.WINDOW_URL || "http://127.0.0.1:4173";
const lang = process.argv[2] === "it" ? "it" : "en";
const out = path.resolve(process.argv[3] || "dist/window-shots");
// [file, place (`?page=`: a tab by its page's id), scheme, Production's tab, crop height]
const SHOTS = [
  ["today", "today", "dark"], ["today-light", "today", "light"],
  // Market › Prices, an item's page open.
  ["market", "market&item=900004", "dark"], ["market-light", "market&item=900004", "light"],
  // Professions, on Production's Plan and Path to 300.
  ["production", "crafting", "dark", "lab"],
  ["path-to-300", "crafting", "dark", "path"], ["path-to-300-light", "crafting", "light", "path"],
  // Market › Cross-market; Wealth › Overview; Explore › Atlas.
  ["cross-market", "markets", "dark"], ["dashboard", "dashboard", "dark"],
  ["where-to-farm", "atlas", "dark", null, 805],
  // Trade › Services (the enchanting requests and services).
  ["services", "services", "dark"], ["services-light", "services", "light"],
];

async function api(page, method, args) {
  return page.evaluate(async ([m, a]) => {
    const r = await fetch("/api", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ method: m, args: a }) });
    return r.json();
  }, [method, args]);
}

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch();
  const locale = lang === "it" ? "it-IT" : "en-US";
  // The language, in the app's settings; the demo seeded again with it.
  const setup = await browser.newPage();
  await setup.goto(`${BASE}/?page=settings`, { waitUntil: "load" });
  await setup.waitForTimeout(3000);
  const select = setup.locator("select").filter({ has: setup.locator("option", { hasText: "Italiano" }) }).first();
  await select.selectOption({ label: lang === "it" ? "Italiano" : "English" });
  await setup.waitForTimeout(1500);
  await api(setup, "app.set_demo", { on: true });
  await setup.waitForTimeout(3000);
  await setup.close();
  const suffix = lang === "it" ? "-it" : "";
  // SHOT_ONLY=name: that picture alone (one that caught a page loading).
  for (const [name, page, scheme, tab, cropHeight] of SHOTS.filter(([n]) => !process.env.SHOT_ONLY || n === process.env.SHOT_ONLY)) {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, colorScheme: scheme, locale });
    await ctx.addInitScript((t) => { localStorage.setItem("appearance", "system"); if (t) localStorage.setItem("craftingTab", t); }, tab || null);
    const tabPage = await ctx.newPage();
    await tabPage.goto(`${BASE}/?page=${page}`, { waitUntil: "load" });
    // Until the page holds its content and no spinner has shown for three
    // seconds in a row (at most two minutes), then a moment for the charts.
    await tabPage.waitForTimeout(1500);
    for (let quiet = 0, waited = 0; quiet < 6 && waited < 240; waited++) {
      const busy = await tabPage.evaluate(() => !document.querySelector(".content") || !!document.querySelector(".spinner"));
      quiet = busy ? 0 : quiet + 1;
      await tabPage.waitForTimeout(500);
    }
    await tabPage.waitForTimeout(1500);
    await tabPage.evaluate(() => {
      for (const b of document.querySelectorAll(".banner")) if (/(own data|tuoi dati)/i.test(b.textContent)) b.remove();
    });
    const png = path.join(out, `${name}${suffix}.png`);
    await tabPage.screenshot({ path: png });
    const jpg = png.replace(/\.png$/, ".jpg");
    execFileSync("python3", ["-c", [
      "import sys; from PIL import Image",
      "im = Image.open(sys.argv[1]).convert('RGB')",
      "h = int(sys.argv[3])",
      "im = im.crop((0, 0, im.size[0], h * 2)) if h else im",
      "im = im.resize((2000, round(im.size[1] * 2000 / im.size[0])), Image.LANCZOS)",
      "im.save(sys.argv[2], quality=82, optimize=True, progressive=True)",
    ].join("\n"), png, jpg, String(cropHeight || 0)]);
    fs.unlinkSync(png);
    console.log("shot", path.basename(jpg));
    await ctx.close();
  }
  await browser.close();
})();
