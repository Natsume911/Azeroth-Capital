// What the Windows app says before, during and after its first connection
// with the game (desktop/src/start.ts), run outside the window
// (scripts/test-all.sh): no page may say that something is missing while the
// engine has not answered, and the addon is asked for in one place.
// Built by Vite and run by node:
//
//   (cd desktop && npx vite build --ssr ../scripts/desktop-start-check.ts --outDir /tmp/start-check)
//   node /tmp/start-check/desktop-start-check.js
import { answerFor, asksToShare, bigMoves, connectStep, emptyList, hasCharacter, keptKey, listGoesByItself, oldHours, pricesStep, regionGuess, setupNeed, stage, todayCards, tradesIn, type StartFacts } from "../desktop/src/start";
import { clockStretches } from "../desktop/src/clock";
import { coins, exactCoins, farmRate, gold, money, parseMoney, percent, staleNames, understoodAs } from "../desktop/src/format";
import { deadlineToEdit, endOfDay, entryItem, entryNeeds, goalNeeds, momentField, momentTyped } from "../desktop/src/forms";
import { languages, setLang } from "../desktop/src/i18n";
import amounts from "../fixtures/money.tsv?raw";

let failed = 0;
function eq(got: unknown, want: unknown, what: string) {
  if (JSON.stringify(got) !== JSON.stringify(want)) {
    failed++;
    console.error(`desktop-start-check: ${what}: got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
  }
}

const played = { profile_only: false };
const profile = { profile_only: true };
const facts = (f: Partial<StartFacts> = {}): StartFacts => ({ demo: false, busy: false, data: { quote_count: 31_000, characters: [played] }, folder: true, folderAway: false, addon: "current", autoSync: true, ...f });

// ---- an answer kept for a page opened again is good for the same question on the same data only: worked out before
//      the character arrived, it would still say that the character is missing
{
  const on = { demo: false, revision: 3, market: { region: "eu", ruleset: "normal", house: "alliance" } };
  eq(keptKey(on, "today_plan|null") === keptKey({ ...on }, "today_plan|null"), true, "the same data: the answer is shown again");
  for (const [what, other] of [
    ["after a sync or new prices", { ...on, revision: 4 }],
    ["in the demo", { ...on, demo: true }],
    ["on another house", { ...on, market: { ...on.market, house: "horde" } }],
  ] as const)
    eq(keptKey(on, "today_plan|null") === keptKey(other, "today_plan|null"), false, `an old answer ${what}`);
  eq(keptKey(on, "today_plan|null") === keptKey(on, "today_plan|x"), false, "another character's answer");
}

// ---- Today's cards: what to do before the form of a goal that is not there, a goal that is there before all
{
  const order = (goal: boolean | undefined, other: boolean, lines: number | undefined) => todayCards({ goal, other, lines }).join(" ");
  eq(order(undefined, false, undefined), "goal other plan", "until the goal's answer its place is kept");
  eq(order(true, false, 4), "goal other plan", "a goal set");
  eq(order(false, false, undefined), "plan goal other", "no goal, the plan on its way: nothing moves when it is in");
  eq(order(false, false, 4), "plan goal other", "no goal: first what to do");
  eq(order(false, false, 0), "goal other plan", "nothing to do today: the goal's form first");
  eq(order(false, true, 4), "other plan goal", "only a goal of the player's own");
  eq(order(true, true, 4), "goal other plan", "both");
  eq(order(false, true, 0), "other goal plan", "one of the player's own and nothing to do");
}

// ---- a character and the house shown
{
  const m = (house: string, region = "eu", ruleset = "normal") => ({ region, ruleset, house });
  eq(tradesIn("eu/normal/alliance", m("alliance")), true, "its own house");
  eq(tradesIn("eu/normal/alliance", m("neutral")), true, "the neutral house");
  eq(tradesIn("eu/normal/alliance", m("horde")), false, "the other faction's");
  eq(tradesIn("eu/normal/alliance", m("neutral", "us")), false, "another region's");
  eq(tradesIn("eu/normal/alliance", m("alliance", "eu", "hardcore")), false, "another realm type's");
  eq(tradesIn(null, m("alliance")), false, "a character whose house is not known");

  // The plan's list: the button is there whenever pressing it adds something.
  const by = (f: Partial<StartFacts>, character: string | null, played: ReturnType<typeof m> | null, shown = m("alliance")) => listGoesByItself(facts(f), character, played, shown);
  eq(by({}, null, m("alliance")), true, "written by itself");
  eq(by({}, null, null), true, "no character seen yet: the house in use");
  eq(by({ addon: "outdated" }, null, m("alliance")), true, "an older addon reads it too");
  eq(by({}, "x", m("alliance")), false, "for a character the player chose");
  eq(by({}, null, m("horde")), false, "of a house that is not the character's");
  eq(by({}, null, m("horde", "us")), true, "the character is of another region: the house in use is written");
  eq(by({ autoSync: false }, null, m("alliance")), false, "the sync turned off");
  eq(by({ addon: "missing" }, null, m("alliance")), false, "without the addon");
  eq(by({ folderAway: true }, null, m("alliance")), false, "the game's disk unplugged");
  eq(by({ demo: true }, null, null), false, "in the demo");
}

// ---- while the dashboard has not answered, whatever the rest says
for (const busy of [false, true])
  for (const folder of [false, true])
    for (const addon of ["unknown", "missing", "outdated", "world_missing", "current"]) {
      const f = facts({ data: undefined, busy, folder, addon });
      eq(stage(f), "loading", `loading (busy ${busy}, folder ${folder}, addon ${addon})`);
      eq(setupNeed(f), null, `no setup step before the answer (busy ${busy}, folder ${folder}, addon ${addon})`);
      eq(pricesStep(f), "coming", "the prices are never said to be missing before the answer");
    }

// A dashboard that answers late: from its first drawing to the last, the
// page never proposes the download when the prices were there all along.
async function late() {
  let data: StartFacts["data"];
  const dashboard = new Promise<StartFacts["data"]>((r) => setTimeout(() => r({ quote_count: 31_000, characters: [played] }), 30));
  const said: unknown[] = [];
  void dashboard.then((d) => (data = d));
  for (let i = 0; i < 12; i++) {
    said.push(setupNeed(facts({ data })));
    await new Promise((r) => setTimeout(r, 5));
  }
  eq(said.filter((x) => x !== null), [], "a late dashboard with prices never shows a setup step");
  eq(stage(facts({ data })), "ready", "then the page of the day");
}

// ---- the window's first drawing: the app's state often arrives before the
//      window has drawn once, and a page that misses it stays empty until
//      something else changes
async function firstDrawing() {
  const g = globalThis as Record<string, unknown>;
  g.location = { search: "" };
  g.window = g;
  g.document = {};
  g.localStorage = { getItem: () => null, setItem: () => undefined };
  // No frame yet: the window is still being shown.
  g.requestAnimationFrame = () => 0;
  g.cancelAnimationFrame = () => undefined;
  const { h, render } = await import("preact");
  const { store, useStore } = await import("../desktop/src/store");
  let shown: unknown = "nothing drawn";
  const Page = () => {
    shown = useStore().app?.app_version ?? "empty";
    return null;
  };
  render(h(Page, {}), { childNodes: [], firstChild: null } as unknown as Element);
  eq(shown, "empty", "nothing to show before the state");
  store.setApp({ app_version: "1.2.3", settings: null } as unknown as Parameters<typeof store.setApp>[0]);
  await new Promise((r) => setTimeout(r, 200));
  eq(shown, "1.2.3", "a state that arrives before the first frame is drawn");
}

// ---- without a mouse: a list's headings and rows, and what looks like a
//      link, answer the keyboard as they answer a click
async function keyboard() {
  /** Enough of an element for Preact to draw into, its handlers called by hand. */
  class El {
    childNodes: El[] = [];
    parentNode: El | null = null;
    attrs: Record<string, unknown> = {};
    heard: Record<string, (e: unknown) => void> = {};
    style: Record<string, unknown> = {};
    // (Preact asks the element which events it knows.)
    onclick = null;
    onfocusin = null;
    onkeydown = null;
    constructor(public localName: string, public data = "") {}
    get firstChild() { return this.childNodes[0] ?? null; }
    get nextSibling() { return this.parentNode?.childNodes[this.parentNode.childNodes.indexOf(this) + 1] ?? null; }
    get nextElementSibling() { return this.nextSibling; }
    get text(): string { return this.data + this.childNodes.map((c) => c.text).join(""); }
    setAttribute(k: string, v: unknown) { this.attrs[k] = v; }
    removeAttribute(k: string) { delete this.attrs[k]; }
    addEventListener(k: string, f: (e: unknown) => void) { this.heard[k] = f; }
    insertBefore(c: El, at: El | null) {
      c.parentNode?.removeChild(c);
      this.childNodes.splice(at ? this.childNodes.indexOf(at) : this.childNodes.length, 0, c);
      c.parentNode = this;
    }
    removeChild(c: El) { this.childNodes = this.childNodes.filter((x) => x !== c); }
    all(name: string): El[] { return this.childNodes.flatMap((c) => [...(c.localName === name ? [c] : []), ...c.all(name)]); }
    focus() { this.fire("focusin"); }
    fire(type: string, key = "") {
      this.heard[type]?.call(this, { type, key, target: this, currentTarget: this, preventDefault() {}, stopPropagation() {} });
    }
  }
  const g = globalThis as Record<string, unknown>;
  g.document = { createElementNS: (_: string, name: string) => new El(name), createTextNode: (t: string) => new El("#text", t) };
  g.requestAnimationFrame = (f: () => void) => setTimeout(f, 0);
  const frame = () => new Promise((r) => setTimeout(r, 60));
  const { h, render } = await import("preact");
  const { Table, link } = await import("../desktop/src/components/ui");
  const root = new El("div");
  const opened: string[] = [];
  const rows = ["Dreamfoil", "Arcanite Bar", "Mooncloth"];
  const columns = [{ key: "name", title: "Item", sort: (a: string, b: string) => a.localeCompare(b), render: (r: string) => r }];
  render(h(Table<string>, { rows, columns, rowKey: (r) => r, onRow: (r) => opened.push(r) }), root as unknown as Element);
  await frame();
  const body = () => root.all("tbody")[0].all("tr");
  const stops = () => body().filter((r) => String(r.attrs.tabIndex ?? r.attrs.tabindex) === "0").map((r) => r.text);
  eq(stops(), ["Dreamfoil"], "Tab reaches one row of a list");
  body()[0].fire("keydown", "ArrowDown");
  await frame();
  eq(stops(), ["Arcanite Bar"], "the arrows move between the rows");
  body()[1].fire("keydown", "Enter");
  eq(opened, ["Arcanite Bar"], "Enter opens the row");
  root.all("th")[0].fire("keydown", "Enter");
  await frame();
  eq(body().map((r) => r.text), ["Arcanite Bar", "Dreamfoil", "Mooncloth"], "Enter on a heading sorts");
  eq(root.all("th")[0].attrs["aria-sort"], "ascending", "and says how");
  const a = new El("div");
  render(h("a", link(() => opened.push("link")), "What's new"), a as unknown as Element);
  a.all("a")[0].fire("keydown", "Enter");
  eq(opened.at(-1), "link", "a link opens with Enter");
}

// ---- without a character: one card, one button
const none = { quote_count: 31_000, characters: [] };
eq(stage(facts({ data: none })), "connect", "no character: connect the game");
eq(stage(facts({ data: { quote_count: 31_000, characters: [profile] } })), "connect", "a Battle.net profile alone has no gold, bags or recipes");
eq(stage(facts({ data: { quote_count: 0, characters: [] }, demo: true })), "ready", "the demo is never asked to connect");
eq(setupNeed(facts({ data: none, addon: "missing" })), null, "without a character the card alone asks for the addon");
eq(connectStep(facts({ data: none, folder: false, addon: "unknown" })), "connect", "no folder: the button finds the game");
eq(connectStep(facts({ data: none, addon: "missing" })), "connect", "a folder, no addon: the button installs");
eq(connectStep(facts({ data: none })), "wait", "the addon is there: the rest is in game");
eq(connectStep(facts({ data: none, autoSync: false })), "read", "saves read by hand: a button to read them");
eq(pricesStep(facts({ data: none })), "in", "the prices are in");
eq(pricesStep(facts({ data: { quote_count: 0, characters: [] }, busy: true })), "coming", "the prices are being downloaded");
eq(pricesStep(facts({ data: { quote_count: 0, characters: [] } })), "missing", "the download failed: try again");
eq(hasCharacter(undefined), false, "no net worth before the answer");
eq(hasCharacter({ quote_count: 0, characters: [profile, played] }), true, "one played character is enough");

// ---- with a character: only what is really missing
eq(stage(facts()), "ready", "a character: the page of the day");
eq(setupNeed(facts()), null, "nothing missing");
eq(setupNeed(facts({ data: { quote_count: 0, characters: [played] } })), "prices", "no prices and no download under way");
eq(setupNeed(facts({ data: { quote_count: 0, characters: [played] }, busy: true })), null, "a download under way is not asked for");
eq(setupNeed(facts({ addon: "missing" })), "addon", "the addon was removed");
eq(setupNeed(facts({ folder: false, addon: "unknown" })), "addon", "the folder was forgotten");
eq(setupNeed(facts({ addon: "unknown" })), null, "not looked at yet: nothing said");
eq(setupNeed(facts({ addon: "outdated" })), "update", "an old addon is updated, not installed");
eq(setupNeed(facts({ addon: "world_missing" })), "update", "an addon without its catalogue is updated");
for (const addon of ["unknown", "missing", "outdated", "current"])
  eq(setupNeed(facts({ folder: false, folderAway: true, addon })), "folder", `the game's disk is unplugged (addon ${addon}): nothing to install, only the folder to find`);
eq(connectStep(facts({ data: none, folder: false, folderAway: true, addon: "current" })), "connect", "the folder gone: the button asks for it again");
eq(setupNeed(facts({ demo: true, addon: "missing" })), null, "the demo has no setup");

// ---- the region proposed
eq(regionGuess("Europe/Rome"), "eu", "Rome");
eq(regionGuess("America/New_York"), "us", "New York");
eq(regionGuess("America/Sao_Paulo"), "us", "São Paulo");
eq(regionGuess("Australia/Sydney"), "us", "Sydney plays on the American realms");
eq(regionGuess("Asia/Seoul"), "kr", "Seoul");
eq(regionGuess("Asia/Taipei"), "tw", "Taipei");
eq(regionGuess(undefined), "eu", "no time zone");

// ---- the day's big moves
const row = (id: number, change_24h: number | null, auctions = 80) => ({ id, change_24h, auctions });
eq(
  bigMoves([row(1, 2), row(2, 12), row(3, null), row(4, -30), row(5, 40), row(6, -4), row(7, -2.9), row(8, 5)], 2).map((r) => r.id),
  [5, 2, 4, 6],
  "the largest rises, then the largest falls; small or unknown changes left out",
);
eq(bigMoves([row(1, 21_667), row(2, 98, 1), row(3, 22), row(4, -95), row(5, -60, 4)], 3).map((r) => r.id), [3], "a price one listing makes is not a move");

// ---- the question about sharing results
const open = { open: true, asked: false };
eq(asksToShare(undefined, false, 1), false, "not before its state is known");
eq(asksToShare({ open: false, asked: false }, false, 1), false, "not while the site takes nothing");
eq(asksToShare({ open: true, asked: true }, false, 1), false, "never again after an answer");
eq(asksToShare(open, true, 1), false, "never in the demo");
eq(asksToShare(open, false, undefined), false, "not before what a yes would send is known");
eq(asksToShare(open, false, 0), false, "not while a yes would send nothing (a goal just set)");
eq(asksToShare(open, false, 1), true, "with a card to send");

// ---- a farm spot's gold an hour, and where it comes from
const spot = { per_hour: null, pace_sessions: 0 };
eq(farmRate(spot), null, "no figure from the engine: none on the row");
eq(farmRate({ ...spot, per_hour: 7_800, pace_sessions: 3, hour: 7_800, basis: "here" })?.about, false, "measured on the spot: not \"about\"");
eq(farmRate({ ...spot, hour: 5_000, low: 5_000, high: 5_000, basis: "yours" }), { hour: 5_000, words: "at your pace on other spots", about: true }, "the player's pace elsewhere");
eq(farmRate({ ...spot, hour: 12_000, low: 8_000, high: 18_000, basis: "typical" }), { hour: 12_000, words: `not measured: ${coins(8_000)} to ${coins(18_000)}`, about: true }, "nobody's measure is said as such, with its range");

// ---- the computer's time zone, as the engine is told it
const change = 1_806_195_600; // 28 March 2027, 01:00 UTC: Europe goes an hour ahead
eq(clockStretches(change - 90 * 86_400, () => -18_000), [{ at: change - 150 * 86_400, seconds: -18_000 }], "one offset all year: one stretch");
eq(clockStretches(change - 90 * 86_400, (at) => (at < change ? 3_600 : 7_200)), [{ at: change - 150 * 86_400, seconds: 3_600 }, { at: change, seconds: 7_200 }], "summer time from its own second");

// ---- the characters whose data is old, each named once
eq(staleNames(["Liraen: auctions", "Liraen: bags", "Dara: bank", "Liraen: mail"]), "Liraen, Dara", "one name for each character, not one for each part");

// ---- an amount typed, or written by the app, reads back: the table the
//      engine's `parse_money` is checked on (crates/capital-core/src/money.rs)
{
  setLang("en");
  const table = amounts.split(/\r?\n/).filter((l) => l && !l.startsWith("#"));
  eq(table.length > 40, true, "the table of amounts");
  for (const line of table) {
    const [typed, copper] = line.split("\t");
    const text = typed.replaceAll("~", "\u00a0").replaceAll("·", "\u202f");
    eq(parseMoney(text), copper === "-" ? null : Number(copper), `the amount "${typed}"`);
  }
  for (const code of languages()) {
    setLang(code);
    for (const copper of [9_990_000, 10_000_000, 12_345_670_000])
      for (const write of [money, coins, gold]) eq(parseMoney(write(copper)), copper, `${code}: ${write.name} writes "${write(copper)}"`);
    eq(parseMoney(money(12_345_678)), 12_345_678, `${code}: gold, silver and copper`);
    // A gold field left holds every coin, and what a number alone was
    // understood as reads back the same.
    for (const copper of [75, 5_000, 25_000, 2_500_000, 12_345_678]) eq(parseMoney(exactCoins(copper)), copper, `${code}: a field holds "${exactCoins(copper)}"`);
    eq(parseMoney(understoodAs("250") ?? ""), 2_500_000, `${code}: "250" is ${understoodAs("250")}`);
  }
  setLang("en");
  eq([understoodAs("250"), understoodAs("1.5"), understoodAs("1,5"), understoodAs(" 0 ")], ["250g", "1g 50s", "1g 50s", "0c"], "what a number alone was understood as");
  eq([understoodAs("250g"), understoodAs("1g50s"), understoodAs("50s"), understoodAs(""), understoodAs("abc"), understoodAs("5.")], [null, null, null, null, null, null], "nothing to add to an amount with its coins, or to none");
  eq([percent(12.34), percent(99.94), percent(251.3), percent(-120.7)], ["+12.3%", "+99.9%", "+251%", "−121%"], "no decimals from 100%");
}

// ---- a list without rows says "nothing to do" only when it is known
{
  const at = (data: unknown, loading: boolean, error: string | null = null) => ({ data, loading, error });
  eq(emptyList(at(undefined, true), "in"), "loading", "the answer is on its way");
  eq(emptyList(at(undefined, false, "no"), "in"), "failed", "the answer failed");
  eq(emptyList(at([], false, "no"), "in"), "failed", "a new answer failed: the old one is not today's");
  eq(emptyList(at(undefined, true, "no"), "in"), "loading", "tried again");
  eq(emptyList(at([], false), "missing"), "prices", "no prices to work it out from");
  eq(emptyList(at([], false), "coming"), "loading", "the prices are being downloaded");
  eq(emptyList(at([], false), "failed"), "failed", "whether there are prices is not known");
  eq([emptyList(at([], false), "in"), emptyList(at(null, false), "in"), emptyList(at([], true), "in")], ["none", "none", "none"], "really none, also while it is asked again");
}

// ---- another house chosen: nothing of the one before is shown for it
{
  const alliance = { value: "alliance's plan", where: "false|eu/normal/alliance" };
  eq(answerFor("false|eu/normal/alliance", alliance, undefined), "alliance's plan", "the same house: the last answer stays while the next one loads");
  eq(answerFor("false|eu/normal/horde", alliance, undefined), undefined, "another house: nothing until its answer comes");
  eq(answerFor("false|eu/normal/horde", alliance, "horde's plan"), "horde's plan", "or what was kept for it");
  eq(answerFor("true|eu/normal/alliance", alliance, undefined), undefined, "the demo's house is another one");
}

// ---- old prices are said by the plan, asked again each hour once they are
{
  const now = 1_798_000_000;
  eq([0, 2.9, 3, 3.9, 30.5, -5].map((h) => oldHours(now - h * 3_600, now)), [0, 0, 3, 3, 30, 0], "whole hours, once over three");
  eq([oldHours(null, now), oldHours(undefined, now)], [0, 0], "no prices");
}

// ---- a form's button waits for what is missing, and says it
{
  const now = Date.UTC(2026, 11, 24, 12) / 1000;
  eq([entryNeeds("", 100) !== null, entryNeeds("  ", 100) !== null, entryNeeds("Wool Cloth", null) !== null, entryNeeds("Wool Cloth", 0) !== null, entryNeeds("Wool Cloth", 100)], [true, true, true, true, null], "an entry: an item and an amount");
  eq([entryNeeds("Wool Cloth", 100, momentField(now - 60), now), entryNeeds("Wool Cloth", 100, momentField(now + 60), now) !== null], [null, true], "an entry: not a moment to come");
  const half = entryNeeds("Wool Cloth", 100, "", now);
  eq([entryNeeds("Wool Cloth", 100, null, now), half !== null, entryNeeds("Wool Cloth", 100, "0026-11-10T18:00", now) === half], [null, true, true], "an entry: untouched is now, a date half typed or of year 26 is not");
  eq([momentTyped(momentField(now)), momentTyped(momentField(now + 59)), momentTyped("")], [now, now, null], "the moment typed, to the minute; none is now");
  const silk = { item_id: 4306, name: "Silk Cloth" };
  eq(entryItem("Silk Cloth ", silk, null).id, 4306, "the item picked from the list");
  eq(entryItem("silk cloth", null, [{ item_id: 4306, exact: true }, { item_id: 14047, exact: false }]), { id: 4306, note: null }, "the whole name typed");
  const [unknown, two] = [entryItem("Silk", silk, [{ item_id: 4306, exact: false }]), entryItem("Pattern", null, [{ item_id: 1, exact: true }, { item_id: 2, exact: true }])];
  eq([unknown.id, unknown.note !== null, two.id, two.note !== null, unknown.note !== two.note], [null, true, null, true, true], "no item with this name, or two: said");
  eq([entryItem("Silk", null, null), entryItem(" ", null, [])], [{ id: null, note: null }, { id: null, note: null }], "nothing known yet: nothing said");
  const goal = { kind: "gold" as const, amount: 60_000_000, profession: false, date: "2026-12-24", now };
  eq(goalNeeds(goal), null, "a goal by the end of today");
  eq([goalNeeds({ ...goal, amount: null }), goalNeeds({ ...goal, date: "2026-12-22" }), goalNeeds({ ...goal, date: "" }), goalNeeds({ ...goal, kind: "profession" })].map((x) => x !== null), [true, true, true, true], "a goal: an amount or a profession, a day not over");
  eq(goalNeeds({ ...goal, kind: "profession", amount: null, profession: true }), null, "a profession asks for no amount");
  eq(deadlineToEdit(now - 86_400, now), now + 14 * 86_400, "a goal missed opens two weeks ahead");
  eq([deadlineToEdit(now + 60, now), deadlineToEdit(null, now)], [now + 60, now + 14 * 86_400], "a deadline to come stays, none is two weeks");
  eq(Number.isNaN(endOfDay("")), true, "no day");
}

void late().then(firstDrawing).then(keyboard).then(() => {
  if (failed) {
    console.error(`desktop-start-check: ${failed} failed`);
    process.exit(1);
  }
  console.log("desktop-start-check: ok");
});
