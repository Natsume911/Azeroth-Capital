// Tests for the shared results' function, over a real SQLite in memory (what
// D1 is): no network. Run: node site/test_share.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { handle, onRequest, parseWeek, readCard, weekIndex, OLDEST } from "./functions/api/share.js";

// The calls of a D1 database the function uses.
function d1() {
  const db = new DatabaseSync(":memory:");
  const statement = (sql, values = []) => ({
    bind: (...v) => statement(sql, v),
    run: async () => ({ meta: { changes: Number(db.prepare(sql).run(...values).changes) } }),
    first: async () => db.prepare(sql).get(...values) ?? null,
    all: async () => ({ results: db.prepare(sql).all(...values) }),
  });
  return { raw: db, prepare: (sql) => statement(sql), batch: async (list) => { const out = []; for (const s of list) out.push(await s.run()); return out; } };
}

const URL_ = "https://azerothcapital.com/api/share";
const NOW = Date.UTC(2026, 11, 23, 12);
const WEEK = 7 * 86_400_000;
const READ = "read-key-of-the-daily-job-0123456789";
// The very text the app and the addon write (fixtures/share_body.json).
const BODY = readFileSync(new URL("../fixtures/share_body.json", import.meta.url), "utf8");
const GOOD = JSON.parse(BODY);
const KEY = "DemoSecret00000000000000000000000000000Card";
let from = 0;

function post(body, { key = KEY, headers = {} } = {}) {
  return new Request(URL_, { method: "POST", headers: { "Content-Type": "application/json", "X-Share-Key": key, "CF-Connecting-IP": `192.0.2.${++from % 250}`, ...headers }, body: typeof body === "string" ? body : JSON.stringify(body) });
}
function remove(id, key) {
  return new Request(URL_, { method: "DELETE", headers: { "X-Share-Id": id, "X-Share-Key": key } });
}
function read(key, after) {
  return new Request(URL_ + (after ? `?after=${after}` : ""), { headers: { Authorization: `Bearer ${key}` } });
}
const clone = (v) => JSON.parse(JSON.stringify(v));
const env = () => ({ SHARE_DB: d1(), SHARE_READ_KEY: READ });

let passed = 0;
async function test(name, fn) {
  try {
    await fn();
  } catch (e) {
    e.message = `${name}: ${e.message}`;
    throw e;
  }
  passed++;
}

await test("open only with the database, and not when switched off", async () => {
  const ask = async (e) => (await handle(new Request(URL_), e, NOW)).json();
  assert.deepEqual(await ask({}), { open: false, v: 1, oldest: OLDEST });
  assert.deepEqual(await ask(undefined), { open: false, v: 1, oldest: OLDEST });
  assert.deepEqual(await ask(env()), { open: true, v: 1, oldest: OLDEST });
  assert.equal((await ask({ ...env(), SHARE_OPEN: "off" })).open, false);
  assert.equal((await handle(post(BODY), {}, NOW)).status, 503);
  assert.equal((await handle(post(BODY), { ...env(), SHARE_OPEN: "off" }, NOW)).status, 503);
});

await test("weeks are the calendar's", () => {
  for (const [day, name] of [["2026-12-20", "2026-W51"], ["2026-12-21", "2026-W52"], ["2027-01-03", "2026-W53"], ["2027-01-04", "2027-W01"], ["2024-12-30", "2025-W01"]]) {
    assert.equal(parseWeek(name), weekIndex(Date.parse(day)), name);
  }
  assert.equal(parseWeek("2027-W53"), null);
  assert.equal(parseWeek("2026-W00"), null);
});

await test("the app's own text is taken, one row a week, and replaced while the week is open", async () => {
  const e = env();
  const res = await handle(post(BODY), e, NOW);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true, stored: 2, cards: 2 });
  const again = clone(GOOD);
  again.cards = [again.cards[1]];
  again.cards[0].farm[0].minutes = 50;
  assert.deepEqual(await (await handle(post(again), e, NOW)).json(), { ok: true, stored: 1, cards: 2 });
  const rows = e.SHARE_DB.raw.prepare("SELECT * FROM cards ORDER BY week").all();
  assert.equal(rows.length, 2);
  assert.equal(JSON.parse(rows[1].card).farm[0].minutes, 50);
  assert.deepEqual(JSON.parse(rows[0].card), GOOD.cards[0]);
  // Nothing of the install itself, of its secret or of the address is kept.
  const kept = JSON.stringify(rows);
  for (const private_ of [GOOD.id, KEY, "192.0.2."]) assert.ok(!kept.includes(private_));
  assert.deepEqual(Object.keys(rows[0]).sort(), ["card", "install", "secret", "week"]);
});

await test("a closed week is final, one to come is refused", async () => {
  const e = env();
  await handle(post(BODY), e, NOW);
  const changed = clone(GOOD);
  changed.cards[0].crates = [{ crate: 1, favor: 1, n: 1 }];
  // The week after, the older card is skipped and the other one taken.
  assert.deepEqual(await (await handle(post(changed), e, NOW + WEEK)).json(), { ok: true, stored: 1, cards: 2 });
  assert.deepEqual(JSON.parse(e.SHARE_DB.raw.prepare("SELECT card FROM cards ORDER BY week").get().card), GOOD.cards[0]);
  assert.equal((await handle(post(BODY), e, NOW + 2 * WEEK)).status, 409);
  assert.equal((await handle(post(BODY), e, NOW - 3 * WEEK)).status, 409);
});

await test("another secret can neither replace nor delete", async () => {
  const e = env();
  await handle(post(BODY), e, NOW);
  const other = "x".repeat(43);
  assert.equal((await handle(post(BODY, { key: other }), e, NOW)).status, 403);
  assert.equal((await handle(remove(GOOD.id, other), e, NOW)).status, 403);
  assert.equal((await handle(post(BODY, { key: "short" }), e, NOW)).status, 400);
  assert.deepEqual(await (await handle(remove(GOOD.id, KEY), { ...e, SHARE_OPEN: "off" }, NOW)).json(), { ok: true, deleted: 2 });
  assert.equal(e.SHARE_DB.raw.prepare("SELECT COUNT(*) AS n FROM cards").get().n, 0);
  assert.deepEqual(await (await handle(remove(GOOD.id, KEY), e, NOW)).json(), { ok: true, deleted: 0 });
});

await test("every field is held to its bounds and an unknown one refuses the card", async () => {
  const bad = {
    "a name": (c) => (c.name = "x"),
    "a field missing": (c) => delete c.level,
    "a week no year has": (c) => (c.week = "2026-W54"),
    "a level out of its band": (c) => (c.level = 37),
    "a region": (c) => (c.region = "moon"),
    "a kind of house": (c) => (c.house = "Realm 1"),
    "a version": (c) => (c.version = "0.20.0-<b>"),
    "a build": (c) => (c.build = -1),
    "a place's name": (c) => (c.farm[0].zone = "Redridge"),
    "too few minutes": (c) => (c.farm[0].minutes = 9),
    "more minutes than a week": (c) => (c.farm[0].minutes = 10_081),
    "too many kills": (c) => (c.farm[0].sources.c117 = 31 * c.farm[0].minutes),
    "fewer kills than those named": (c) => (c.farm[0].kills = 61),
    "nodes no minute can hold": (c) => (c.farm[0].nodes = 30 * c.farm[0].minutes),
    "no count of the casts": (c) => delete c.farm[0].casts,
    "a source seen twice": (c) => (c.farm[0].sources.c118 = 2),
    "a source by name": (c) => (c.farm[0].sources = { Liraen: 50 }),
    "a source with zeros without end": (c) => (c.farm[0].sources = { ["h" + "0".repeat(20000) + "1"]: 50 }),
    "source zero": (c) => (c.farm[0].sources = { h0: 50 }),
    "no source": (c) => (c.farm[0].sources = {}),
    "too much loot": (c) => (c.farm[0].loot["2589"] = 101 * c.farm[0].minutes),
    "half a unit": (c) => (c.farm[0].loot["2589"] = 3.5),
    "too many coins": (c) => (c.farm[0].coins = 100_001 * c.farm[0].minutes),
    "a field in a row": (c) => (c.farm[0].note = "hi"),
    "a kind of advice": (c) => (c.advice[0].kind = "luck"),
    "the same advice twice": (c) => c.advice.push(c.advice[0]),
    "gold without a case": (c) => (c.advice[0].n = 0),
    "too much gold": (c) => (c.advice[0].come = 1e12),
    "a length": (c) => (c.lots[0].hours = 48),
    "an empty lot": (c) => (c.lots[0].sold = 0),
    "a chance": (c) => (c.goals[0].chance = 10),
    "a band": (c) => (c.disenchants[0].band = "2:hat:25"),
    "results no disenchant gives": (c) => (c.disenchants[0].units["10940"] = 61),
    "a crate's Favor": (c) => (c.crates[0].favor = 0),
    "rows without end": (c) => (c.crates = Array(25).fill(0).map((_, i) => ({ crate: i + 1, favor: 1, n: 1 }))),
    "nothing at all": (c) => Object.assign(c, { farm: [], advice: [], lots: [], goals: [], disenchants: [], crates: [] }),
  };
  const e = env();
  for (const [what, spoil] of Object.entries(bad)) {
    const body = clone(GOOD);
    spoil(body.cards[1]);
    assert.equal((await handle(post(body), e, NOW)).status, 400, what);
  }
  for (const [what, body] of [["not JSON", "hello"], ["a list", "[]"], ["null", "null"], ["the secret inside", { ...GOOD, key: KEY }], ["another format", { ...GOOD, v: 2 }], ["no id", { ...GOOD, id: "Liraen" }], ["no card", { ...GOOD, cards: [] }], ["a week twice", { ...GOOD, cards: [GOOD.cards[1], GOOD.cards[1]] }]]) {
    assert.equal((await handle(post(body), e, NOW)).status, 400, what);
  }
  assert.equal((await handle(post(BODY + " ".repeat(130 * 1024)), e, NOW)).status, 413);
  assert.deepEqual(readCard(GOOD.cards[1]), GOOD.cards[1]);
  const made = e.SHARE_DB.raw.prepare("SELECT COUNT(*) AS n FROM sqlite_master WHERE name = 'cards'").get().n;
  assert.equal(made, 0, "a refused card never reaches the database");
});

await test("twelve weeks are kept", async () => {
  const e = env();
  await handle(post(BODY), e, NOW);
  const later = { v: 1, id: "Another000000000000000", cards: [clone(GOOD.cards[0])] };
  later.cards[0].week = "2027-W10"; // twelve weeks after 2026-W51
  await handle(post(later, { key: "y".repeat(43) }), e, NOW + 11 * WEEK);
  const weeks = e.SHARE_DB.raw.prepare("SELECT week FROM cards ORDER BY week").all().map((r) => r.week);
  assert.deepEqual(weeks, [parseWeek("2026-W52"), parseWeek("2027-W10")]);
});

await test("the job reads every card by pages, with its key alone", async () => {
  const e = env();
  const one = clone(GOOD);
  one.cards = [one.cards[1]];
  for (let i = 0; i < 205; i++) {
    one.id = `Demo${String(i).padStart(18, "0")}`;
    assert.equal((await handle(post(one, { headers: { "CF-Connecting-IP": `198.51.100.${i}` } }), e, NOW)).status, 200);
  }
  assert.equal((await handle(read("wrong"), e, NOW)).status, 403);
  assert.equal((await handle(read(""), { SHARE_DB: e.SHARE_DB }, NOW)).status, 403, "no key set: nobody reads");
  assert.equal((await handle(read("short"), { ...e, SHARE_READ_KEY: "short" }, NOW)).status, 403, "a key too short is none");
  assert.equal((await handle(read(READ), { ...e, SHARE_READ_KEY: READ + "\n" }, NOW)).status, 200, "a key pasted with the end of its line is the same key");
  const first = await (await handle(read(READ), e, NOW)).json();
  assert.equal(first.cards.length, 100);
  const second = await (await handle(read(READ, first.next), e, NOW)).json();
  assert.equal(second.cards.length, 100);
  const third = await (await handle(read(READ, second.next), e, NOW)).json();
  assert.equal(third.cards.length, 5);
  assert.equal(third.next, null);
  const players = new Set([...first.cards, ...second.cards, ...third.cards].map((c) => c.player));
  assert.equal(players.size, 205);
  assert.ok([...players].every((p) => /^[0-9a-f]{40}$/.test(p)));
  assert.deepEqual(first.cards[0].card, GOOD.cards[1]);
});

await test("one address brings three new players an hour, and the ones known go on", async () => {
  const e = env();
  const one = (i) => ({ ...GOOD, id: `Flood${String(i).padStart(17, "0")}` });
  const same = { headers: { "CF-Connecting-IP": "203.0.113.77" } };
  const got = [];
  for (let i = 0; i < 100; i++) got.push((await handle(post(one(i), same), e, NOW + i * 60_000)).status);
  assert.equal(got.filter((s) => s === 200).length, 6, "in a hundred minutes");
  assert.equal(e.SHARE_DB.raw.prepare("SELECT COUNT(DISTINCT install) AS n FROM cards").get().n, 6);
  assert.equal((await handle(post(one(0), same), e, NOW + 100 * 60_000)).status, 200, "a player already there");
  assert.equal((await handle(post(one(200), { headers: { "CF-Connecting-IP": "203.0.113.78" } }), e, NOW + 100 * 60_000)).status, 200, "another address");
});

await test("another site's page, a flood and a broken database get nothing", async () => {
  const e = env();
  assert.equal((await handle(post(BODY, { headers: { "Sec-Fetch-Site": "cross-site" } }), e, NOW)).status, 403);
  assert.equal((await handle(post(BODY, { headers: { Origin: "https://evil.example" } }), e, NOW)).status, 403);
  assert.equal((await handle(post(BODY, { headers: { "Sec-Fetch-Site": "same-origin" } }), e, NOW)).status, 200);
  const flood = { headers: { "CF-Connecting-IP": "203.0.113.9" } };
  for (let i = 0; i < 12; i++) assert.equal((await handle(post(BODY, flood), e, NOW)).status, 200);
  assert.equal((await handle(post(BODY, flood), e, NOW)).status, 429);
  assert.equal((await handle(post(BODY, flood), e, NOW + 11 * 60_000)).status, 200);
  const broken = { SHARE_DB: { prepare: () => { throw new Error("D1_ERROR: secret detail"); } } };
  const res = await handle(post(BODY), broken, NOW);
  assert.equal(res.status, 503);
  assert.ok(!(await res.text()).includes("D1_ERROR"));
  const wrong = await onRequest({ request: new Request(URL_, { method: "PUT", body: "x" }), env: e });
  assert.equal(wrong.status, 405);
  assert.equal(wrong.headers.get("Allow"), "GET, POST, DELETE");
});

console.log(`share tests: ${passed} passed`);
