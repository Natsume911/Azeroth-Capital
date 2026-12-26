// The prices page of a built site as a browser runs it, with a connection
// that is slow or fails: a house's name and its prices always belong
// together, and the search works again after a failure.
// Run: node site/test_prices.mjs <dist> (scripts/test-all.sh does).
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const dist = process.argv[2] || path.join(import.meta.dirname, "dist");
const build = path.join(dist, "assets", "build");
const code = new vm.Script(fs.readFileSync(path.join(build, fs.readdirSync(build).find((n) => /^market-.*\.js$/.test(n))), "utf8"));
const page = fs.readFileSync(path.join(dist, "prices", "index.html"), "utf8");
const cfg = /<script type="application\/json" id="ac-market">(.*?)<\/script>/s.exec(page)[1];
const read = (name) => JSON.parse(fs.readFileSync(path.join(dist, "prices", name), "utf8"));
const DATA = read("data.json"), SEARCH = read("search.json");
const settle = () => new Promise((r) => setImmediate(r));

class El {
  constructor(attrs = {}, parts = {}) { Object.assign(this, { attrs, parts, innerHTML: "", textContent: "", value: "", hidden: false, on: {} }); }
  getAttribute(n) { return this.attrs[n] ?? null; }
  hasAttribute(n) { return n in this.attrs; }
  setAttribute(n, v) { this.attrs[n] = v; }
  removeAttribute(n) { delete this.attrs[n]; }
  querySelector(s) { return (this.parts[s] ??= new El()); }
  addEventListener(n, f) { (this.on[n] ??= []).push(f); }
  contains() { return false; }
  fire(n, e = {}) { (this.on[n] || []).forEach((f) => f({ preventDefault() {}, ...e })); }
}

function open() {
  const box = new El(), search = new El(), house = new El(), sorry = new El();
  const cards = [...page.matchAll(/data-card="(\w+)"/g)].map((m) => new El({ "data-card": m[1] }));
  sorry.hidden = true;
  const asked = [], stored = {};
  const document = {
    getElementById: (id) => (id === "ac-market" ? { textContent: cfg } : null),
    querySelector: (s) => (s === "[data-house-sorry]" ? sorry : null),
    querySelectorAll: (s) => ({ "[data-card]": cards, ".house-picker": [box], ".price-search": [search], "[data-house-label]": [house] })[s] || [],
    addEventListener() {},
  };
  const context = vm.createContext({
    document, window: {}, console, setInterval() {}, setTimeout() {}, URLSearchParams, location: { hash: "", search: "" },
    localStorage: { getItem: (k) => stored[k] ?? null, setItem: (k, v) => (stored[k] = v) },
    fetch: (url) => new Promise((yes, no) => asked.push({ url, come: (d) => yes({ ok: true, json: async () => d }), fail: () => no(new Error("offline")), refuse: () => yes({ ok: false, status: 503, json: async () => ({}) }) })),
  });
  code.runInContext(context);
  const choose = (key) => {
    const h = context.AC_MARKET.houses.find((x) => x[0] === key);
    for (const [i, f] of ["region", "ruleset", "faction"].entries()) box.querySelector(`[name="${f}"]`).value = h[i + 1];
    box.querySelector('[name="faction"]').fire("change");
  };
  // Whose prices the lists hold: the houses with that very list.
  const list = () => cards.map((c) => c.querySelector("ol").innerHTML).join("|");
  const picked = () => /value="([^"]+)" selected/.exec(box.querySelector('[name="faction"]').innerHTML)[1];
  return { context, asked, house, sorry, list, choose, search, picked };
}

const first = open();
const def = first.context.AC_MARKET.def;
const houses = first.context.AC_MARKET.houses.filter((h) => DATA.lists[h[0]] && h[0] !== def);
const label = (key) => { const p = open(); p.choose(key); p.asked[0].come(DATA); return settle().then(settle).then(() => [p.house.textContent, p.list()]); };
const same = houses.find((h) => h[1] === first.context.AC_MARKET.houses.find((x) => x[0] === def)[1]) || houses[0];
const other = same[0];
const [NAME, LIST] = await label(other);
assert.ok(NAME && LIST.length > 200, "a house chosen: its name and its prices");

// Slow: the name waits for the prices.
let p = open();
p.choose(other);
await settle();
assert.equal(p.house.textContent, "", "the name does not change before the prices");
p.asked[0].come(DATA);
await settle(); await settle();
assert.deepEqual([p.house.textContent, p.list()], [NAME, LIST]);

// Back to the first house before the file comes: the page stays as it was.
p = open();
p.choose(other);
p.choose(def);
p.asked[0].come(DATA);
await settle(); await settle();
assert.deepEqual([p.house.textContent, p.list().replaceAll("|", "")], ["", ""], "the late file does not put another house's prices");

// No connection, or an error page: said, the menu back to the house shown,
// and the same choice asks again.
for (const how of ["fail", "refuse"]) {
  p = open();
  p.choose(other);
  p.asked[0][how]();
  await settle(); await settle();
  assert.equal(p.house.textContent, "");
  assert.equal(p.list().replaceAll("|", ""), "");
  assert.ok(!p.sorry.hidden && p.sorry.textContent.includes(NAME), p.sorry.textContent);
  assert.equal(p.picked(), first.context.AC_MARKET.houses.find((x) => x[0] === def)[3], "the menu says the house shown");
  p.choose(other);
  assert.equal(p.asked.length, 2, "asked again");
  p.asked[1].come(DATA);
  await settle(); await settle();
  assert.deepEqual([p.house.textContent, p.list(), p.sorry.hidden], [NAME, LIST, true]);
}

// The search: a failure is not for ever, and a late answer is not shown
// under other words.
p = open();
const input = p.search.querySelector("input"), found = p.search.querySelector("ul");
const type = async (q) => { input.value = q; input.fire("input"); await settle(); await settle(); };
const word = SEARCH[0][1].slice(0, 5).toLowerCase();
await type(word);
p.asked[0].fail();
await settle(); await settle();
await type(word);
assert.equal(p.asked.length, 2, "asked again after a failure");
await type("");
p.asked[1].come(SEARCH);
await settle(); await settle();
assert.equal(found.innerHTML, "", "the box emptied meanwhile stays empty");
await type(word);
assert.ok(found.innerHTML.includes("<li"), "and it finds");
assert.equal(p.asked.length, 2, "one file, asked once");
console.log("the prices page with a slow or failing connection: the name and the prices belong together");
