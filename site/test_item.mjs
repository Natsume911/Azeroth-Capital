// The item pages of a built site, read as a browser reads them: for every
// item and every house, what assets/market.js says must be what build.py
// wrote. Run: node site/test_item.mjs <dist> (scripts/test-all.sh does).
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const dist = process.argv[2] || path.join(import.meta.dirname, "dist");
const build = path.join(dist, "assets", "build");
const script = fs.readFileSync(path.join(build, fs.readdirSync(build).find((n) => /^market-.*\.js$/.test(n))), "utf8");
const code = new vm.Script(script);
const text = (html) => html.replace(/<[^>]+>/g, "").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&#x27;/g, "'").replace(/&quot;/g, '"').trim();
const json = (page, id) => (new RegExp(`<script type="application/json" id="${id}">(.*?)</script>`, "s").exec(page) || [])[1];
const inner = (page, id) => text((new RegExp(`id="${id}"[^>]*>(.*?)</(?:p|dl)>`, "s").exec(page) || ["", ""])[1]);

// The page with `house` chosen (as if remembered): the texts the script writes.
function shown(page, house) {
  const made = {};
  const element = (id) => (made[id] ??= { id, innerHTML: "", hidden: false, set textContent(v) { this.innerHTML = v; }, get textContent() { return this.innerHTML; }, setAttribute() {}, getAttribute: () => null });
  const scripts = { "ac-market": json(page, "ac-market"), "item-data": json(page, "item-data") };
  const document = {
    getElementById: (id) => (scripts[id] ? { textContent: scripts[id] } : page.includes(`id="${id}"`) && !(id in scripts) ? element(id) : null),
    querySelector: () => null, querySelectorAll: () => [], addEventListener() {},
  };
  const context = vm.createContext({ document, window: {}, console, setInterval() {}, setTimeout() {}, location: { hash: "", search: "" }, localStorage: { getItem: () => house, setItem() {} } });
  // No default house: the script writes the texts also of the page's own.
  vm.runInContext(`Object.defineProperty(this, "AC_MARKET", { configurable: true, set(v) { v.was = v.def; v.def = ""; this.held = v; }, get() { return this.held; } });`, context);
  code.runInContext(context);
  return { def: context.held.was, houses: context.held.houses.map((h) => h[0]), get: (id) => text(made[id]?.innerHTML ?? "") };
}

let pages = 0, checks = 0, failures = 0;
const fail = (...what) => { if (failures++ < 10) console.log("FAIL:", ...what); };
const items = path.join(dist, "items");
const names = fs.readdirSync(items).filter((n) => fs.existsSync(path.join(items, n, "index.html")));
for (const name of names) {
  const page = fs.readFileSync(path.join(items, name, "index.html"), "utf8");
  if (!json(page, "item-data")) continue; // a retired item: no house to choose
  pages++;
  const rows = {};
  for (const [, house, cells] of page.matchAll(/<tr data-house="([^"]+)"[^>]*>(.*?)<\/tr>/gs)) rows[house] = [...cells.matchAll(/<td[^>]*>(.*?)<\/td>/gs)].map((c) => text(c[1]));
  const { def, houses } = shown(page, null);
  for (const house of houses) {
    const now = shown(page, house), summary = now.get("ip-summary"), glance = now.get("glance"), row = rows[house];
    checks++;
    if (/undefined|NaN|null|\{\w+\}/.test(summary + glance + now.get("ip-verdict") + now.get("ip-spread"))) fail(name, house, "a hole in the text:", summary, "|", glance);
    if (house === def) {
      for (const id of ["ip-summary", "glance", "ip-verdict", "ip-spread"]) {
        const wrote = inner(page, id);
        if (now.get(id) !== wrote) fail(name, id, "\n  build.py:", wrote, "\n  market.js:", now.get(id));
      }
    }
    if (!row) { if (!/No auctions seen/.test(summary)) fail(name, house, "no row in the table, yet:", summary); continue; }
    if (row.length === 4) { if (!/No auctions at/.test(summary)) fail(name, house, "not on sale now, yet:", summary); continue; }
    // A row on sale now: market value, lowest, on sale, sold a day, change.
    for (const cell of [row[0], row[1], row[2], row[3] === "—" ? "" : row[3]]) if (!glance.includes(cell)) fail(name, house, `"${cell}" of the table is not in`, glance);
    if (!summary.includes(row[0])) fail(name, house, `the price ${row[0]} is not in`, summary);
    if (/^\d/.test(row[3])) {
      const [, n, range] = /^([\d,]+)( \(.+\))?$/.exec(row[3]);
      if (!summary.includes(`about ${n} sold a day${range ?? ""}`)) fail(name, house, `sold a day ${row[3]} is not in`, summary);
    } else if (row[3] === "—" ? !/not measured yet/.test(summary) : !/sold/.test(summary)) fail(name, house, `sold a day "${row[3]}", yet:`, summary);
  }
}
if (!pages) fail("no item page in", items);
console.log(`item pages: ${pages} pages, ${checks} houses, ${failures} failed`);
process.exit(failures ? 1 : 0);
