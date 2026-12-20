// Draws the background of the Mac disk image's window: Obsidian, a gold
// line of text ("Drag Azeroth Capital to Applications") and a bronze plate
// under each of the two icons, for its name. No arrow, no picture of anyone else's: shapes and
// the brand's typeface (Cinzel, SIL OFL) only.
//
//   node scripts/brand/dmg-background.js     → apple/Support/dmg-background.png (660 × 400)
//                                              apple/Support/dmg-background@2x.png (1320 × 800)
//
// Needs node with playwright (Chromium) and Python with Pillow (the files
// are saved again, smaller, the same pixels). scripts/build-macos.sh lays the
// window out on it: 660 × 400 points, icons 112 points, the app's centre at
// (170, 190) and Applications' at (490, 190): keep LAYOUT below and the
// script's numbers the same.
//
// The Finder writes the icons' names in black in the light appearance and
// in white in the dark one, whatever is behind them: the plate under each
// name is a mid-tone bronze that both read on (4.5:1 each way).
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const ROOT = path.resolve(__dirname, "..", "..");
const OUT = path.join(ROOT, "apple", "Support");
const LAYOUT = { width: 660, height: 400, icon: 112, y: 190, app: 170, applications: 490 };

const font = (file) => "data:font/ttf;base64," + fs.readFileSync(path.join(OUT, "Fonts", file)).toString("base64");
const { width: W, height: H, icon, y, app, applications } = LAYOUT;
// The plates: from just under the icons to under their names.
const plateTop = y + icon / 2 + 3;
const plateHeight = 30;
const plateWidth = 220;

const html = `<!doctype html><html><head><style>
  @font-face { font-family: "Cinzel"; font-weight: 600; src: url("${font("Cinzel-SemiBold.ttf")}") format("truetype"); }
  @font-face { font-family: "Cinzel"; font-weight: 500; src: url("${font("Cinzel-Medium.ttf")}") format("truetype"); }
  html, body { margin: 0; width: ${W}px; height: ${H}px; overflow: hidden; background: #0f0e0c; }
  svg { display: block; }
  text { font-family: "Cinzel", serif; text-anchor: middle; }
</style></head><body>
<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">
  <defs>
    <radialGradient id="glow" cx="50%" cy="46%" r="75%">
      <stop offset="0" stop-color="#24211d"/><stop offset="0.55" stop-color="#151310"/><stop offset="1" stop-color="#0b0a09"/>
    </radialGradient>
    <linearGradient id="gold" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#d9b866" stop-opacity="0"/><stop offset="0.5" stop-color="#d9b866" stop-opacity="0.75"/><stop offset="1" stop-color="#d9b866" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="plate" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#86724b" stop-opacity="0"/><stop offset="0.2" stop-color="#86724b"/><stop offset="0.8" stop-color="#86724b"/><stop offset="1" stop-color="#86724b" stop-opacity="0"/>
    </linearGradient>
  </defs>
  <rect width="${W}" height="${H}" fill="url(#glow)"/>
  <!-- A hairline frame, as the app's cards. -->
  <rect x="10.5" y="10.5" width="${W - 21}" height="${H - 21}" rx="10" fill="none" stroke="#d9b866" stroke-opacity="0.16"/>
  <text x="${W / 2}" y="62" font-size="19" font-weight="600" letter-spacing="2.2" fill="#d9b866">DRAG AZEROTH CAPITAL TO APPLICATIONS</text>
  <rect x="${W / 2 - 150}" y="78" width="300" height="1" fill="url(#gold)"/>
  <!-- Where the two icons stand, and between them three coins: no arrow. -->
  <circle cx="${app}" cy="${y}" r="${icon / 2 + 14}" fill="none" stroke="#d9b866" stroke-opacity="0.14"/>
  <circle cx="${applications}" cy="${y}" r="${icon / 2 + 14}" fill="none" stroke="#d9b866" stroke-opacity="0.14"/>
  ${[-22, 0, 22].map((dx, i) => `<circle cx="${W / 2 + dx}" cy="${y}" r="${3 + i * 0.9}" fill="none" stroke="#d9b866" stroke-opacity="${0.4 + i * 0.2}" stroke-width="1.4"/>`).join("")}
  <!-- The plate under each icon's name. -->
  ${[app, applications].map((x) => `<rect x="${x - plateWidth / 2}" y="${plateTop}" width="${plateWidth}" height="${plateHeight}" rx="4" fill="url(#plate)"/>`).join("")}
  <text x="${W / 2}" y="${H - 44}" font-size="11.5" font-weight="500" letter-spacing="1.6" fill="#ece6d8" fill-opacity="0.62">THEN OPEN IT FROM YOUR APPLICATIONS FOLDER</text>
</svg></body></html>`;

(async () => {
  const browser = await chromium.launch();
  for (const [scale, name] of [[1, "dmg-background.png"], [2, "dmg-background@2x.png"]]) {
    const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: scale });
    await page.setContent(html, { waitUntil: "load" });
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path: path.join(OUT, name), clip: { x: 0, y: 0, width: W, height: H } });
    await page.close();
    execFileSync("python3", ["-c", "import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[1], optimize=True)", path.join(OUT, name)]);
  }
  await browser.close();
  console.log(`dmg background written to apple/Support (${W} × ${H} and twice that)`);
})();
