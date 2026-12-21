// Screenshots of the app's window for the README, the website and the
// CurseForge gallery: the Windows app's page in a browser at 1440 × 900 and
// twice the pixels, then saved as 2000-pixel JPEGs. Needs Playwright with
// Chromium, Python with Pillow, and the window's development server
// (desktop/README.md):
//
//   cargo build -p capital-desktop --features dev-server
//   (cd desktop && npm ci && npx vite build)
//   (cd desktop && ../target/debug/capital-desktop-dev --dist dist --data /tmp/ac-shots --demo) &
//   node scripts/screenshots-window.cjs en /tmp/shots
//   node scripts/screenshots-window.cjs it /tmp/shots
//
// `demo` (the default) shows the fictional demo market: the demo is turned
// on and seeded again in the language set, so the engine's sentences follow
// it too; its banner is left out of the pictures (the DEMO badge and the
// footer still say what they show). `live` shows the data the app holds:
// start the server without --demo on a data folder that has downloaded its
// prices and read a game folder, then
//
//   SHOT_ITEM=10940 node scripts/screenshots-window.cjs en /tmp/shots live
//
// with SHOT_ITEM the item whose page the Market pictures open (one of the
// house's). The language is set in the app's settings, the "ready for the
// game" banner put away, and the status line said again in that language
// (a refresh the app's own limits allow, or the time of the next one).
// KEEP_PNG=1 keeps each full-size PNG beside its JPEG (for site/webp.py).
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const BASE = process.env.WINDOW_URL || "http://127.0.0.1:4173";
const lang = process.argv[2] === "it" ? "it" : "en";
const out = path.resolve(process.argv[3] || "dist/window-shots");
const live = process.argv[4] === "live";
const item = process.env.SHOT_ITEM || (live ? "" : "900004");
if (!/^\d+$/.test(item)) throw new Error("live: SHOT_ITEM=<item id> (an item of the house shown)");
// [file, place (`?page=`: a tab by its page's id), scheme, Production's tab,
// crop height, the button to press first (its English and Italian names)]
const SHOTS = [
  ["today", "today", "dark"], ["today-light", "today", "light"],
  // Today's goal from nothing (the demo's goal, set below): the card, and
  // its detail opened from it.
  ["goal-detail", "today", "dark", null, 0, ["Details", "Dettagli"]],
  // Market › Prices, an item's page open.
  ["market", `market&item=${item}`, "dark"], ["market-light", `market&item=${item}`, "light"],
  // Professions, on All recipes and Path to 300.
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
  // The language, in the app's settings; the demo seeded again with it, or
  // the live data's banner put away and its status said in that language.
  const setup = await browser.newPage();
  await setup.goto(`${BASE}/?page=settings`, { waitUntil: "load" });
  await setup.waitForTimeout(3000);
  const select = setup.locator("select").filter({ has: setup.locator("option", { hasText: "Italiano" }) }).first();
  await select.selectOption({ label: lang === "it" ? "Italiano" : "English" });
  await setup.waitForTimeout(1500);
  if (live) {
    await api(setup, "app.dismiss_addon_ready", {});
    await api(setup, "app.refresh", { force: false });
  } else {
    await api(setup, "app.set_demo", { on: true });
    // A goal from nothing for the demo's character: 250 g in two weeks,
    // the usual time (the presets the card offers).
    const market = (await api(setup, "app.state", {})).ok?.market;
    const presets = market && (await api(setup, "goal_presets", { market, character_id: null })).ok;
    if (presets?.character_id) await api(setup, "set_zero_goal", { character_id: presets.character_id, target: 2_500_000, days: 14, chip: "usual" });
  }
  await setup.waitForTimeout(3000);
  await setup.close();
  const suffix = lang === "it" ? "-it" : "";
  // SHOT_ONLY=name: that picture alone (one that caught a page loading).
  for (const [name, page, scheme, tab, cropHeight, press] of SHOTS.filter(([n]) => !process.env.SHOT_ONLY || n === process.env.SHOT_ONLY)) {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, colorScheme: scheme, locale });
    await ctx.addInitScript((t) => { localStorage.setItem("appearance", "system"); if (t) localStorage.setItem("craftingTab", t); }, tab || null);
    const tabPage = await ctx.newPage();
    await tabPage.goto(`${BASE}/?page=${page}`, { waitUntil: "load" });
    // Until the page holds its content and no spinner has shown for three
    // seconds in a row (at most two minutes; a page still loading then is
    // opened again, once), then a moment for the charts.
    for (let attempt = 0; attempt < 2; attempt++) {
      if (attempt) await tabPage.reload({ waitUntil: "load" });
      await tabPage.waitForTimeout(1500);
      let quiet = 0;
      for (let waited = 0; quiet < 6 && waited < 240; waited++) {
        const busy = await tabPage.evaluate(() => !document.querySelector(".content") || !!document.querySelector(".spinner"));
        quiet = busy ? 0 : quiet + 1;
        await tabPage.waitForTimeout(500);
      }
      if (quiet >= 6) break;
    }
    await tabPage.waitForTimeout(1500);
    if (press) {
      await tabPage.getByRole("button", { name: press[lang === "it" ? 1 : 0], exact: true }).first().click();
      await tabPage.waitForTimeout(1500);
    }
    await tabPage.evaluate(() => {
      for (const b of document.querySelectorAll(".banner")) if (/(my data|miei dati)/i.test(b.textContent)) b.remove();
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
    if (!process.env.KEEP_PNG) fs.unlinkSync(png);
    console.log("shot", path.basename(jpg));
    await ctx.close();
  }
  await browser.close();
})();
