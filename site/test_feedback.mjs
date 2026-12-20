// Tests for the feedback function, with Discord replaced by a fake: no
// network. Run: node site/test_feedback.mjs (outside functions/, which
// Cloudflare Pages would turn into routes)
import assert from "node:assert/strict";
import { handle, onRequest, discordPayload, neutralise, clean, spamScore } from "./functions/api/feedback.js";

const HOOK = "https://discord.com/api/webhooks/123456789012345678/abcDEF_ghi-JKL";
const ENV = { DISCORD_WEBHOOK_FEEDBACK: HOOK };
const NOW = 1_800_000_000_000;
let calls = [];
let reply = () => new Response("{}", { status: 200 });
globalThis.fetch = async (url, init) => {
  calls.push({ url: String(url), init });
  return reply();
};

function form(fields, headers = {}) {
  const body = new URLSearchParams(fields).toString();
  return new Request("https://azerothcapital.com/api/feedback", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json", ...headers },
    body,
  });
}

const good = { type: "bug", message: "The tooltip shows no price for Dream Dust.", contact: "Tester#1", v: "0.12.1", p: "addon", c: "1.60", t: String(NOW - 10_000), lang: "en" };
let passed = 0;
async function test(name, fn) {
  calls = [];
  reply = () => new Response("{}", { status: 200 });
  await fn();
  passed++;
}

await test("a valid form reaches the webhook once, with a forum post's title", async () => {
  const res = await handle(form(good), ENV, NOW);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, HOOK + "?wait=true");
  const payload = JSON.parse(calls[0].init.body);
  assert.ok(payload.thread_name.startsWith("[Bug] The tooltip"));
  assert.deepEqual(payload.allowed_mentions, { parse: [] });
  assert.equal(payload.flags, 4);
  assert.ok(payload.content.includes("v0.12.1") && payload.content.includes("addon") && payload.content.includes("client 1.60"));
  assert.ok(payload.content.includes("Contact: Tester#1"));
  assert.ok(payload.content.endsWith("The tooltip shows no price for Dream Dust."));
});

await test("JSON bodies are read too", async () => {
  const req = new Request("https://azerothcapital.com/api/feedback", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(good) });
  const res = await handle(req, ENV, NOW);
  assert.equal(res.status, 200);
  assert.equal(calls.length, 1);
});

await test("a filled honeypot says ok and sends nothing", async () => {
  const res = await handle(form({ ...good, website: "http://spam.example" }), ENV, NOW);
  assert.equal(res.status, 200);
  assert.equal(calls.length, 0);
});

await test("too short and too long messages are refused", async () => {
  assert.equal((await handle(form({ ...good, message: "short" }), ENV, NOW)).status, 400);
  assert.equal((await handle(form({ ...good, message: "x".repeat(2001) }), ENV, NOW)).status, 400);
  assert.equal((await handle(form({ ...good, contact: "y".repeat(101) }), ENV, NOW)).status, 400);
  assert.equal(calls.length, 0);
});

await test("a form sent within 3 seconds, or from a day-old page, is refused; no timestamp is allowed", async () => {
  assert.equal((await handle(form({ ...good, t: String(NOW - 1000) }), ENV, NOW)).status, 429);
  assert.equal((await handle(form({ ...good, t: String(NOW - 2 * 86_400_000) }), ENV, NOW)).status, 400);
  assert.equal((await handle(form({ ...good, t: "soon" }), ENV, NOW)).status, 400);
  assert.equal(calls.length, 0);
  assert.equal((await handle(form({ ...good, t: "" }), ENV, NOW)).status, 200);
  assert.equal(calls.length, 1);
});

await test("a body over 8 KB is refused", async () => {
  const res = await handle(form({ ...good, contact: "", message: "m".repeat(1500), padding: "p".repeat(9000) }), ENV, NOW);
  assert.equal(res.status, 413);
  assert.equal(calls.length, 0);
});

await test("without the webhook secret, or with a strange one, the form is off", async () => {
  assert.equal((await handle(form(good), {}, NOW)).status, 503);
  assert.equal((await handle(form(good), { DISCORD_WEBHOOK_FEEDBACK: "https://evil.example/api/webhooks/1/x" }, NOW)).status, 503);
  assert.equal(calls.length, 0);
});

await test("Discord's failure is an error that repeats neither the address nor Discord's reply", async () => {
  reply = () => new Response(JSON.stringify({ message: "secret upstream detail " + HOOK }), { status: 400 });
  const res = await handle(form(good), ENV, NOW);
  assert.equal(res.status, 502);
  const text = await res.text();
  assert.ok(!text.includes("webhooks") && !text.includes("secret upstream"));
  reply = () => { throw new Error("network down"); };
  assert.equal((await handle(form(good), ENV, NOW)).status, 502);
});

await test("mentions never ping and masked links show their address", async () => {
  const out = neutralise("hi @everyone and @here <@123> <@!456> <@&789> <#42> [free gold](https://x.example)");
  assert.ok(!/@everyone|@here/.test(out));
  assert.ok(!/<@\d|<@!\d|<@&\d|<#\d/.test(out));
  assert.ok(!out.includes("]("));
  const res = await handle(form({ ...good, message: "@everyone look at this bug please", contact: "@here" }), ENV, NOW);
  assert.equal(res.status, 200);
  const payload = JSON.parse(calls[0].init.body);
  assert.ok(!/@everyone|@here/.test(payload.content + payload.thread_name));
});

await test("control and invisible characters go, newlines stay in the message only", () => {
  assert.equal(clean("a\u0000b​c\r\nd", true), "abc\nd");
  assert.equal(clean("name\nwith\tbreaks", false), "name with breaks");
  return Promise.resolve();
});

await test("Discord's limits: 2000 characters of content, 100 of title; unknown fields fall back", () => {
  const payload = discordPayload({ type: "nonsense", message: "z".repeat(2000), contact: "c".repeat(100), version: "0.12.1", client: "1.60", platform: "site" });
  assert.ok(payload.content.length <= 2000);
  assert.ok(payload.thread_name.length <= 100);
  assert.ok(payload.thread_name.startsWith("[Question] "));
  return Promise.resolve();
});

await test("versions and clients keep only plain characters; unknown platforms are the site", async () => {
  await handle(form({ ...good, v: "0.12.1<script>", c: "1.60\n@everyone", p: "linux" }), ENV, NOW);
  const payload = JSON.parse(calls[0].init.body);
  assert.ok(payload.content.startsWith("**Bug** · site · v0.12.1script · client 1.60everyone"));
});

await test("without JavaScript the answer is a short page in the reader's language", async () => {
  const req = form({ ...good, lang: "" }, { Accept: "text/html", "Accept-Language": "it-IT,it;q=0.9" });
  const res = await handle(req, ENV, NOW);
  assert.equal(res.status, 200);
  assert.match(res.headers.get("Content-Type"), /text\/html/);
  const text = await res.text();
  assert.ok(text.includes("Grazie") && text.includes('href="/it/feedback/"'));
});

await test("other methods get 405", async () => {
  const res = await onRequest({ request: new Request("https://azerothcapital.com/api/feedback"), env: ENV });
  assert.equal(res.status, 405);
  assert.equal(res.headers.get("Allow"), "POST");
});

// Advertising sent through the form, in the shape of the campaigns seen in
// the forum (addresses and names invented).
const ADS = [
  "Hi\n\nInclude azerothcapital.com in Google's Search Index to be displayed in Google search results!\n\nList azerothcapital.com now: seo-listing.live",
  "Hi,\n\nI took a quick look at azerothcapital.com and thought I'd reach out. Our team helps businesses grow their Instagram with real followers, free trial, no card needed: https://grow.example/\nEmail anna@grow.example\nNot for you? Unsubscribe here.",
  "Hi azerothcapital.com ,\n\nI came across your website: are you looking for help with online marketing? We can help with SEO, Google Ads, Social Media Ads and AI search. May I send you a quote?",
];
const REPORTS = [
  "The tooltip shows no price for Dream Dust.",
  "Lua error: Interface/AddOns/AzerothCapital/Core.lua:123: attempt to index nil; C_Spell.GetSpellName returned nil",
  "The download page on azerothcapital.com still shows the old version",
  "Screenshot: https://i.imgur.com/abc.png the price list in the terminal is wrong, see also docs.google.com/spreadsheets/x",
  "Prices differ from wowhead.com and umbralmarket.com for Arcane Dust, see https://prnt.sc/xyz",
  "Ciao, la lista della spesa non apre Auctionator, versione 0.16.3 su EU",
];
const SPAM_HOOK = "https://discord.com/api/webhooks/223456789012345678/spamTOKEN";

await test("advertising scores high, real reports low", () => {
  for (const ad of ADS) assert.ok(spamScore(ad) >= 3, ad);
  for (const r of REPORTS) assert.ok(spamScore(r) < 3, r);
  assert.equal(spamScore("hello", "visit https://cheap.example"), 2); // a link in the contact counts too
  return Promise.resolve();
});

await test("advertising never reaches the public forum: the sender gets ok", async () => {
  for (const ad of ADS) {
    const res = await handle(form({ ...good, message: ad, p: "site", v: "", c: "" }), ENV, NOW);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { ok: true });
  }
  assert.equal(calls.length, 0);
});

await test("with the private webhook, advertising is copied there as a plain message", async () => {
  const res = await handle(form({ ...good, message: ADS[2], p: "site" }), { ...ENV, DISCORD_WEBHOOK_SPAM: SPAM_HOOK }, NOW);
  assert.equal(res.status, 200);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, SPAM_HOOK);
  const payload = JSON.parse(calls[0].init.body);
  assert.ok(payload.content.startsWith("**Held back as advertising**"));
  assert.equal(payload.thread_name, undefined);
  assert.deepEqual(payload.allowed_mentions, { parse: [] });
  assert.ok(payload.content.length <= 2000);
  // A failing private webhook changes nothing for the sender.
  reply = () => { throw new Error("network down"); };
  assert.equal((await handle(form({ ...good, message: ADS[0] }), { ...ENV, DISCORD_WEBHOOK_SPAM: SPAM_HOOK }, NOW)).status, 200);
  // A strange private webhook is never called.
  calls = [];
  await handle(form({ ...good, message: ADS[1] }), { ...ENV, DISCORD_WEBHOOK_SPAM: "https://evil.example/api/webhooks/1/x" }, NOW);
  assert.equal(calls.length, 0);
});

await test("real reports with links still reach the forum", async () => {
  for (const r of REPORTS) await handle(form({ ...good, message: r }), { ...ENV, DISCORD_WEBHOOK_SPAM: SPAM_HOOK }, NOW);
  assert.equal(calls.length, REPORTS.length);
  assert.ok(calls.every((c) => c.url === HOOK + "?wait=true"));
});

console.log(`feedback function tests: ${passed} passed`);
