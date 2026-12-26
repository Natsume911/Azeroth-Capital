// /api/share — the weekly cards of the players who chose to share their
// results (docs/SHARED-RESULTS.md says what is in one and why). A Cloudflare
// Pages Function over a D1 database, bound as SHARE_DB; without it, or with
// the variable SHARE_OPEN set to "off", the site takes no cards.
//
//   GET                  { open, v, oldest }: whether cards are taken, their
//                        format, the oldest version of the app that may send
//   POST                 { v, id, cards } with the install's secret in the
//                        header X-Share-Key: stores one row per install and
//                        week, in place of the one before
//   DELETE               X-Share-Id and X-Share-Key: every card of that install
//   GET, Bearer key      every card, by pages, for the daily job that learns
//                        from them (the key is the secret SHARE_READ_KEY)
//
// What is stored: the hash of the install's random number, the hash of its
// secret, the week, the card. Nothing else: no address, no time, no browser.
// A card is held to the bounds of crates/capital-core/src/share.rs, field by
// field: one it does not know refuses the whole, so nothing a player did not
// see in the preview can be kept. Only the weeks still open are taken (the
// current one and the one before); twelve weeks are kept.
//
// The brake counts the last requests of an address, and the new players it
// brought, in memory only, by each of Cloudflare's machines, as the feedback
// form's does: an hour at most.

import { ownPage, prefix64, readBody } from "./feedback.js";

export const VERSION = 1;
export const OLDEST = "0.20.0";
export const WEEKS_KEPT = 12;
const MAX_BODY = 128 * 1024;
const PAGE = 100; // cards in one page of the job's answer
const LIMIT = 12; // cards and deletions from one address…
const LIMIT_MS = 10 * 60 * 1000; // …in this time
const NEW_LIMIT = 3; // players the site does not know yet, from one address…
const NEW_LIMIT_MS = 60 * 60 * 1000; // …in this time
const LIMIT_KEPT = 2000;

const HEADERS = {
  "Cache-Control": "no-store",
  "Content-Type": "application/json; charset=utf-8",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "no-referrer",
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
};

function answer(status, body, extra = {}) {
  return new Response(JSON.stringify(body), { status, headers: { ...HEADERS, ...extra } });
}

const refuse = (status, error) => answer(status, { ok: false, error });

// ---------------------------------------------------------------- the weeks

const DAY = 86_400_000;

// Whole weeks (from Monday, UTC) since the one of 1 January 1970.
export function weekIndex(ms) {
  return Math.floor((Math.floor(ms / DAY) + 3) / 7);
}

// "2026-W52" → its week; null for a week no year has.
export function parseWeek(name) {
  const m = /^(\d{4})-W(\d{2})$/.exec(name);
  if (!m) return null;
  const [year, week] = [Number(m[1]), Number(m[2])];
  if (year < 2020 || year > 2100 || week < 1) return null;
  // The first week of a year is the one of its 4 January.
  const first = weekIndex(Date.UTC(year, 0, 4));
  const next = weekIndex(Date.UTC(year + 1, 0, 4));
  return first + week - 1 < next ? first + week - 1 : null;
}

// ----------------------------------------------------------------- the card

const REGIONS = ["us", "eu", "kr", "tw", "cn", "unknown"];
const HOUSES = ["normal", "pvp", "rp", "rp-pvp", "hardcore", "unknown"];
const KINDS = ["sell", "craft", "deal", "resale", "vendor", "farm", "gather", "service", "disenchant"];
const WEEK_MINUTES = 7 * 1440;
const MAX_COUNT = 5000;
const MAX_GOLD = 100_000_000_000;
const SOURCE = /^(?:[csx]\d{1,9}|[ohmf](?!0+$)\d{1,9})$/;
const BAND = /^[234]:(?:armor|weapon|any):(?:top|[1-9]\d{0,2})$/;

class Refused extends Error {}
function need(good, what) {
  if (!good) throw new Refused(what);
}

function int(v, lo, hi, what) {
  need(Number.isSafeInteger(v) && v >= lo && v <= hi, what);
  return v;
}

// An object with these fields and no other.
function object(v, keys, what) {
  need(v !== null && typeof v === "object" && !Array.isArray(v), what);
  const got = Object.keys(v);
  need(got.length === keys.length && keys.every((k) => Object.hasOwn(v, k)), what);
  return v;
}

function list(v, most, what) {
  need(Array.isArray(v) && v.length <= most, what);
  return v;
}

function level(v) {
  if (v === null) return null;
  need(int(v, 0, 100, "level") % 5 === 0, "level");
  return v;
}

// { "2589": 21 }: at most `most` pairs, each count between two bounds.
function counts(v, key, most, lo, hi, what) {
  need(v !== null && typeof v === "object" && !Array.isArray(v), what);
  const pairs = Object.entries(v);
  need(pairs.length <= most, what);
  const out = {};
  for (const [k, n] of pairs) {
    need(key.test(k), what);
    out[k] = int(n, lo, hi, what);
  }
  return out;
}
const ITEM = /^[1-9]\d{0,6}$/;

function unique(rows, key, what) {
  need(new Set(rows.map(key)).size === rows.length, what);
  return rows;
}

const FIELDS = ["week", "build", "version", "region", "house", "level", "farm", "advice", "lots", "goals", "disenchants", "crates"];

// The card as it is stored: every field checked and written anew. Throws
// Refused with the name of the first thing out of bounds.
export function readCard(card) {
  object(card, FIELDS, "card");
  need(typeof card.week === "string" && parseWeek(card.week) !== null, "week");
  need(typeof card.version === "string" && /^\d{1,4}\.\d{1,4}\.\d{1,4}$/.test(card.version), "version");
  need(REGIONS.includes(card.region), "region");
  need(HOUSES.includes(card.house), "house");
  const farm = list(card.farm, 40, "farm").map((r) => {
    object(r, ["zone", "level", "group", "sessions", "minutes", "coins", "kills", "nodes", "casts", "sources", "loot"], "farm");
    const minutes = int(r.minutes, 10, WEEK_MINUTES, "minutes");
    need(r.group === null || typeof r.group === "boolean", "group");
    const sources = counts(r.sources, SOURCE, 8, 5, 30 * minutes, "sources");
    const times = Object.values(sources).reduce((a, n) => a + n, 0);
    need(times > 0 && times <= 30 * minutes, "sources");
    // All of those minutes: never fewer than the ones named.
    const all = { kills: r.kills, nodes: r.nodes, casts: r.casts };
    for (const [what, letters] of [["kills", "c"], ["nodes", "ohm"], ["casts", "f"]]) {
      int(all[what], Object.entries(sources).reduce((a, [k, n]) => a + (letters.includes(k[0]) ? n : 0), 0), 30 * minutes, "sources");
    }
    need(all.kills + all.nodes + all.casts <= 30 * minutes, "sources");
    return {
      zone: int(r.zone, 1, 999_999, "zone"),
      level: level(r.level),
      group: r.group,
      sessions: int(r.sessions, 1, minutes, "sessions"),
      minutes,
      coins: int(r.coins, 0, 100_000 * minutes, "coins"),
      ...all,
      sources,
      loot: counts(r.loot, ITEM, 24, 3, 100 * minutes, "loot"),
    };
  });
  need(farm.reduce((a, r) => a + r.minutes, 0) <= 2 * WEEK_MINUTES, "minutes");
  const advice = list(card.advice, KINDS.length, "advice").map((r) => {
    object(r, ["kind", "n", "said", "come", "timed", "minutes_said", "minutes"], "advice");
    need(KINDS.includes(r.kind), "advice");
    const n = int(r.n, 0, MAX_COUNT, "advice");
    const timed = int(r.timed, 0, MAX_COUNT, "advice");
    need(n + timed > 0, "advice");
    const gold = n > 0 ? MAX_GOLD : 0;
    const most = timed * 60 * 1440;
    return { kind: r.kind, n, said: int(r.said, 0, gold, "said"), come: int(r.come, -gold, gold, "come"), timed, minutes_said: int(r.minutes_said, 0, most, "minutes"), minutes: int(r.minutes, 0, most, "minutes") };
  });
  const lots = list(card.lots, 12, "lots").map((r) => {
    object(r, ["ahead", "hours", "sold", "expired", "cancelled"], "lots");
    need([2, 8, 24].includes(r.hours), "lots");
    const row = { ahead: int(r.ahead, 0, 3, "lots"), hours: r.hours, sold: int(r.sold, 0, MAX_COUNT, "lots"), expired: int(r.expired, 0, MAX_COUNT, "lots"), cancelled: int(r.cancelled, 0, MAX_COUNT, "lots") };
    need(row.sold + row.expired + row.cancelled > 0, "lots");
    return row;
  });
  const goals = list(card.goals, 10, "goals").map((r) => {
    object(r, ["chance", "reached", "missed"], "goals");
    const row = { chance: int(r.chance, 0, 9, "goals"), reached: int(r.reached, 0, MAX_COUNT, "goals"), missed: int(r.missed, 0, MAX_COUNT, "goals") };
    need(row.reached + row.missed > 0, "goals");
    return row;
  });
  const disenchants = list(card.disenchants, 40, "disenchants").map((r) => {
    object(r, ["band", "n", "units"], "disenchants");
    need(typeof r.band === "string" && BAND.test(r.band), "disenchants");
    const n = int(r.n, 1, MAX_COUNT, "disenchants");
    const units = counts(r.units, ITEM, 8, 1, 20 * n, "disenchants");
    need(Object.keys(units).length > 0, "disenchants");
    return { band: r.band, n, units };
  });
  const crates = list(card.crates, 24, "crates").map((r) => {
    object(r, ["crate", "favor", "n"], "crates");
    return { crate: int(r.crate, 1, 9_999_999, "crates"), favor: int(r.favor, 1, 1000, "crates"), n: int(r.n, 1, MAX_COUNT, "crates") };
  });
  unique(advice, (r) => r.kind, "advice");
  unique(lots, (r) => `${r.ahead}:${r.hours}`, "lots");
  unique(goals, (r) => r.chance, "goals");
  unique(disenchants, (r) => r.band, "disenchants");
  unique(crates, (r) => `${r.crate}:${r.favor}`, "crates");
  need(farm.length + advice.length + lots.length + goals.length + disenchants.length + crates.length > 0, "empty");
  return { week: card.week, build: int(card.build, 0, 99_999_999, "build"), version: card.version, region: card.region, house: card.house, level: level(card.level), farm, advice, lots, goals, disenchants, crates };
}

// ------------------------------------------------------------- the database

const TABLE = "CREATE TABLE IF NOT EXISTS cards (install TEXT NOT NULL, week INTEGER NOT NULL, secret TEXT NOT NULL, card TEXT NOT NULL, PRIMARY KEY (install, week)) WITHOUT ROWID";
const BY_WEEK = "CREATE INDEX IF NOT EXISTS cards_week ON cards (week)"; // the old ones are found without reading them all
const ready = new WeakSet();

async function database(env) {
  const db = env.SHARE_DB;
  if (!ready.has(db)) {
    await db.batch([db.prepare(TABLE), db.prepare(BY_WEEK)]);
    ready.add(db);
  }
  return db;
}

function bound(env) {
  return Boolean(env && env.SHARE_DB && typeof env.SHARE_DB.prepare === "function");
}

function isOpen(env) {
  return bound(env) && String(env.SHARE_OPEN || "").toLowerCase() !== "off";
}

async function hash(text) {
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

// The hashes of an install and of its secret: what is stored of them. (The
// words before them keep one from ever being the other.)
const installHash = async (id) => (await hash(`install:${id}`)).slice(0, 40);
const secretHash = async (id, key) => hash(`secret:${id}:${key}`);

const ID = /^[A-Za-z0-9]{22}$/;
const KEY = /^[A-Za-z0-9]{43}$/;

// Counts one more of an address in `map` (address → when the last ones came),
// unless it had `limit` of them in the last `span`. The newest go last, so
// that those past their time leave first and none is kept longer.
function counted(map, ip, now, limit, span) {
  if (!ip) return true;
  for (const [key, times] of map) {
    if (now - times[times.length - 1] < span) break;
    map.delete(key);
  }
  const key = ip.includes(":") ? prefix64(ip) : ip;
  const times = (map.get(key) || []).filter((t) => now - t < span);
  if (times.length >= limit) return false;
  map.delete(key);
  map.set(key, [...times, now]);
  while (map.size > LIMIT_KEPT) map.delete(map.keys().next().value);
  return true;
}
const recent = new Map();
const joined = new Map();
const allowed = (ip, now) => counted(recent, ip, now, LIMIT, LIMIT_MS);
// One person's invented players would each be a voice, and fill the database.
const mayJoin = (ip, now) => counted(joined, ip, now, NEW_LIMIT, NEW_LIMIT_MS);

// ------------------------------------------------------------- the requests

async function take(request, env, now) {
  if (!isOpen(env)) return refuse(503, "closed");
  if (Number(request.headers.get("Content-Length") || "0") > MAX_BODY) return refuse(413, "big");
  const key = request.headers.get("X-Share-Key") || "";
  if (!KEY.test(key)) return refuse(400, "secret");
  const raw = await readBody(request, MAX_BODY);
  if (raw === null) return refuse(413, "big");
  let id;
  let cards;
  try {
    const body = object(JSON.parse(raw), ["v", "id", "cards"], "body");
    need(body.v === VERSION, "version");
    need(typeof body.id === "string" && ID.test(body.id), "id");
    id = body.id;
    cards = list(body.cards, 4, "cards").map(readCard);
    need(cards.length > 0, "cards");
    unique(cards, (c) => c.week, "cards");
  } catch (e) {
    return refuse(400, e instanceof Refused ? e.message : "body");
  }
  // A week is taken while it runs and during the one after; then it is
  // final. One to come is a computer's wrong clock.
  const week = weekIndex(now);
  const open = cards.filter((c) => [week - 1, week].includes(parseWeek(c.week)));
  if (open.length === 0) return refuse(409, "week");
  const db = await database(env);
  const [install, secret] = [await installHash(id), await secretHash(id, key)];
  const known = await db.prepare("SELECT secret FROM cards WHERE install = ? LIMIT 1").bind(install).first();
  if (known && known.secret !== secret) return refuse(403, "secret");
  if (!known && !mayJoin(request.headers.get("CF-Connecting-IP"), now)) return refuse(429, "busy");
  const put = db.prepare("INSERT INTO cards (install, week, secret, card) VALUES (?, ?, ?, ?) ON CONFLICT (install, week) DO UPDATE SET card = excluded.card WHERE cards.secret = excluded.secret");
  await db.batch([...open.map((c) => put.bind(install, parseWeek(c.week), secret, JSON.stringify(c))), old(db, week)]);
  const held = await db.prepare("SELECT COUNT(*) AS n FROM cards WHERE install = ?").bind(install).first();
  return answer(200, { ok: true, stored: open.length, cards: Number(held.n) });
}

function old(db, week) {
  return db.prepare("DELETE FROM cards WHERE week <= ?").bind(week - WEEKS_KEPT);
}

async function forget(request, env) {
  // (Also while no cards are taken: what is stored can always be deleted.)
  if (!bound(env)) return refuse(503, "closed");
  const id = request.headers.get("X-Share-Id") || "";
  const key = request.headers.get("X-Share-Key") || "";
  if (!ID.test(id) || !KEY.test(key)) return refuse(400, "secret");
  const db = await database(env);
  const [install, secret] = [await installHash(id), await secretHash(id, key)];
  const known = await db.prepare("SELECT secret FROM cards WHERE install = ? LIMIT 1").bind(install).first();
  if (known && known.secret !== secret) return refuse(403, "secret");
  const done = await db.prepare("DELETE FROM cards WHERE install = ? AND secret = ?").bind(install, secret).run();
  return answer(200, { ok: true, deleted: Number((done.meta && done.meta.changes) || 0) });
}

// Every card, for the job: `next` is the page after, null at the end.
async function everything(request, env, now) {
  const want = String((env && env.SHARE_READ_KEY) || "").trim();
  const given = (request.headers.get("Authorization") || "").replace(/^Bearer /, "");
  // (Compared as hashes, so the time it takes says nothing of the key.)
  if (want.length < 32 || (await hash(given)) !== (await hash(want))) return refuse(403, "key");
  if (!bound(env)) return refuse(503, "closed");
  const after = /^([0-9a-f]{40}):(\d{1,6})$/.exec(new URL(request.url).searchParams.get("after") || "");
  const db = await database(env);
  await old(db, weekIndex(now)).run();
  const { results } = await db
    .prepare("SELECT install, week, card FROM cards WHERE install > ?1 OR (install = ?1 AND week > ?2) ORDER BY install, week LIMIT ?3")
    .bind(after ? after[1] : "", after ? Number(after[2]) : 0, PAGE)
    .all();
  const last = results[results.length - 1];
  // The cards are the text this function wrote: put together as they are
  // (read and written again, a page would take more time than a request has).
  const cards = results.map((r) => `{"player":"${r.install}","week":${r.week},"card":${r.card}}`);
  const next = results.length === PAGE ? `"${last.install}:${last.week}"` : "null";
  return new Response(`{"v":${VERSION},"week":${weekIndex(now)},"cards":[${cards.join(",")}],"next":${next}}`, { status: 200, headers: HEADERS });
}

export async function handle(request, env, now = Date.now()) {
  const ip = request.headers.get("CF-Connecting-IP");
  try {
    if (request.method === "GET") {
      if (!request.headers.has("Authorization")) return answer(200, { open: isOpen(env), v: VERSION, oldest: OLDEST });
      return await everything(request, env, now);
    }
    if (request.method === "POST" || request.method === "DELETE") {
      if (!ownPage(request)) return refuse(403, "page");
      if (!allowed(ip, now)) return refuse(429, "busy");
      return await (request.method === "POST" ? take(request, env, now) : forget(request, env));
    }
  } catch {
    // The database did not answer: tomorrow, then. Nothing of it is said.
    return refuse(503, "closed");
  }
  return answer(405, { ok: false, error: "method" }, { Allow: "GET, POST, DELETE" });
}

export function onRequest(context) {
  return handle(context.request, context.env);
}
