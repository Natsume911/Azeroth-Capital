// Tests of the share page's script (assets/share.js) without a browser: what
// it reads in the pasted text, what it says of it in both languages, that
// the secret is never in what is sent, and the page the build wrote.
//   node site/test_share_page.mjs [folder of the built site]
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import vm from "node:vm";
import { readCard } from "./functions/api/share.js";

const here = (path) => new URL(path, import.meta.url);
const context = vm.createContext({});
vm.runInContext(readFileSync(here("assets/share.js"), "utf8"), context);
const { read, describe, reason } = context.AzerothShare;
const BODY = readFileSync(here("../fixtures/share_body.json"), "utf8");
const KEY = "DemoSecret00000000000000000000000000000Card";
// The addon's text (Share.lua): the body, with the secret under the id.
const PASTED = BODY.replace(/("id": "\w+",\n)/, `$1  "key": "${KEY}",\n`);

const card = read("\n" + PASTED + "  ");
assert.equal(card.id, "Demo0000000000000Card1");
assert.equal(card.key, KEY);
assert.ok(!card.body.includes(KEY) && !card.body.includes('"key"'), "the secret is not sent as the card");
assert.deepEqual(JSON.parse(card.body), JSON.parse(BODY));
for (const c of JSON.parse(card.body).cards) readCard(c); // the site takes it
for (const bad of ["", "hello", PASTED.slice(0, -20), BODY, "null", "[]", '{"id":1}', PASTED.replace(/"cards"[^]*$/, '"cards": []}')]) {
  assert.equal(read(bad), null, bad.slice(0, 40));
}

// Each language's words, as the build puts them in the page.
const dist = process.argv[2];
for (const lang of dist ? ["en", "it"] : []) {
  const file = join(dist, lang === "it" ? "it/share/index.html" : "share/index.html");
  assert.ok(existsSync(file), file);
  const page = readFileSync(file, "utf8");
  const found = /data-words="([^"]*)"/.exec(page);
  const text = found[1].replace(/&quot;/g, '"').replace(/&#x27;|&#39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
  const w = JSON.parse(text);
  const said = describe(card.cards[1], w);
  assert.match(said.title, /52.*2026/);
  assert.equal(said.lines.length, 6, "a line for each thing in the card");
  assert.ok(![said.title, said.about, ...said.lines].some((x) => /[{}]|undefined|NaN/.test(x)), JSON.stringify(said));
  assert.ok(said.about.includes("35") && said.about.includes("39"));
  assert.ok(said.lines[2].includes("4 (1 "), said.lines[2]);
  assert.equal(describe({ week: "2026-W01", region: "x", house: "x", level: null, version: "0.0.0" }, w).lines.length, 0);
  assert.equal(reason({ ok: false, error: "week" }, w), w.errors.week);
  assert.equal(reason({ ok: false, error: "constructor" }, w), w.errors.other);
  assert.equal(reason(null, w), w.errors.other);
  const src = /src="[^"]*(build\/share-[0-9a-f]{12}\.js)"/.exec(page);
  assert.ok(src && existsSync(join(dist, "assets", src[1])), "the script is published");
}
console.log(`share page tests: passed${dist ? "" : " (no built site given)"}`);
