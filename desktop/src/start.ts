// Where a player stands between the first launch and the first plan, worked
// out in one place (no page guesses it): what the first window proposes,
// what Today opens with, what the "Connect the game" card asks next, which
// setup step a page may still name, and when the question about sharing
// results may be put. Pure functions: scripts/desktop-start-check.ts tests
// them. The Mac app's Support/Start.swift is the same.

/** The part of the dashboard's answer these rules read. */
export interface KnownData {
  quote_count: number;
  characters: { profile_only: boolean }[];
}

/** What is known at a moment; `data` undefined: the engine has not answered yet. */
export interface StartFacts {
  demo: boolean;
  /** The app is downloading or working. */
  busy: boolean;
  data: KnownData | undefined;
  /** The game's folder is known. */
  folder: boolean;
  /** The folder chosen is not there now: its disk is unplugged, or the game moved. */
  folderAway: boolean;
  /** `unknown`, `missing`, `outdated`, `world_missing` or `current`. */
  addon: string;
  /** The app reads the game's saves by itself. */
  autoSync: boolean;
}

/**
 * A character the addon read: gold, bags, recipes. One known only from its
 * Battle.net profile has none of these, so nothing can be planned for it.
 */
export function hasCharacter(d: Pick<KnownData, "characters"> | undefined): boolean {
  return !!d && d.characters.some((c) => !c.profile_only);
}

/**
 * What Today opens with: `loading` while the engine has not answered (then
 * no page says that something is missing), `connect` without a character,
 * `ready` otherwise.
 */
export type Stage = "loading" | "connect" | "ready";

export function stage(f: StartFacts): Stage {
  if (f.demo) return "ready";
  if (!f.data) return "loading";
  return hasCharacter(f.data) ? "ready" : "connect";
}

/**
 * What the card's button does now: `connect` (find the game, put the addon
 * in it), `read` (the addon is there and the player reads the saves by
 * hand), `wait` (the rest is done in game: nothing to press here).
 */
export function connectStep(f: StartFacts): "connect" | "read" | "wait" {
  if (!f.folder || f.folderAway || f.addon !== "current") return "connect";
  return f.autoSync ? "wait" : "read";
}

/** The prices' line on the card: in, on their way, or not there (the download failed or was never made). */
export function pricesStep(f: StartFacts): "in" | "coming" | "missing" {
  if ((f.data?.quote_count ?? 0) > 0) return "in";
  return f.busy || !f.data ? "coming" : "missing";
}

/**
 * Why a list has no rows, before a page may say that there is nothing to
 * do: its answer is on its way (or the prices are), it failed, this house
 * has no prices to work it out from, or there really is none.
 */
export function emptyList(l: { data: unknown; error: string | null; loading: boolean }, prices: "in" | "coming" | "missing" | "failed"): "loading" | "failed" | "prices" | "none" {
  if (l.data === undefined || l.error !== null) return l.loading ? "loading" : "failed";
  if (prices === "in") return "none";
  return prices === "coming" ? "loading" : prices === "missing" ? "prices" : "failed";
}

/**
 * What a load shows now: its last answer when it is for the house in use,
 * else the one kept for that house, else nothing. The old house's figures
 * never stand under the new one's name, not even while the new ones come.
 */
export function answerFor<T>(where: string, last: { value: T; where: string } | undefined, kept: T | undefined): T | undefined {
  return last?.where === where ? last.value : kept;
}

/**
 * The setup step a page may name as the next move of a player who has a
 * character: never while the answer is not in, never the prices while they
 * are being downloaded. `update`: the addon is in the game, older than the
 * app's or without its world catalogue; `folder`: the game's folder is not
 * there, nothing to install, only to find.
 */
export type SetupNeed = "prices" | "addon" | "update" | "folder";

export function setupNeed(f: StartFacts): SetupNeed | null {
  if (stage(f) !== "ready" || f.demo || !f.data) return null;
  if (f.data.quote_count === 0) return f.busy ? null : "prices";
  // `unknown`: not looked at yet (or no folder), said only once it is known.
  if (f.folderAway) return "folder";
  if (!f.folder || f.addon === "missing") return "addon";
  if (f.addon === "outdated" || f.addon === "world_missing") return "update";
  return null;
}

/**
 * The region proposed the first time, from the computer's time zone: a
 * wrong region means wrong prices. Oceania plays on the American realms.
 */
export function regionGuess(timeZone: string | undefined): "eu" | "us" | "kr" | "tw" {
  const z = timeZone ?? "";
  if (z === "Asia/Seoul") return "kr";
  if (z === "Asia/Taipei" || z === "Asia/Hong_Kong" || z === "Asia/Macau") return "tw";
  if (/^(America|US|Canada|Australia)\//.test(z) || z === "Pacific/Auckland" || z === "Pacific/Honolulu") return "us";
  return "eu";
}

/** Today's big cards, from the top: the goal chosen from the presets, the one with an amount, a day or a profession of the player's own, the day's plan. */
export type TodayCard = "goal" | "other" | "plan";

/**
 * Their order. A goal that is set stays over the plan; the form of one that
 * is not comes after it, so the page opens on what to do, unless there is
 * nothing to do today (`lines`: the plan's, undefined until it is in).
 * `goal` undefined: not answered yet, its place is kept. The other's form
 * is right after the first one's, whose link opens it.
 */
export function todayCards(f: { goal: boolean | undefined; other: boolean; lines: number | undefined }): TodayCard[] {
  const over: TodayCard[] = [];
  const under: TodayCard[] = [];
  const first = f.goal === false ? under : over;
  first.push("goal");
  (f.other ? over : first).push("other");
  return f.lines === 0 ? [...over, ...under, "plan"] : [...over, "plan", ...under];
}

/** A market: `region`, `ruleset` and `house` in words the engine uses. */
export interface MarketWords {
  region: string;
  ruleset: string;
  house: string;
}

/** Whether a character whose own house is `home` (`eu/normal/alliance`) trades in `m`: that house, or the neutral one beside it. */
export function tradesIn(home: string | null, m: MarketWords): boolean {
  const own = `${m.region}/${m.ruleset}/`;
  return !!home && home.startsWith(own) && (m.house === "neutral" || home === own + m.house);
}

/**
 * Whether the plan's list reaches the game with nothing to press: the app
 * writes it after each save and each new price, for the character it picks
 * itself, on the house of the one played last (`played`; none seen yet: the
 * house in use).
 */
export function listGoesByItself(f: StartFacts, character: string | null, played: MarketWords | null, m: MarketWords): boolean {
  if (f.demo || !f.autoSync || !f.folder || f.folderAway || character !== null) return false;
  if (f.addon !== "current" && f.addon !== "outdated" && f.addon !== "world_missing") return false;
  return !played || played.region !== m.region || played.ruleset !== m.ruleset || played.house === m.house;
}

/** The answer of `share_status` these rules read. */
export interface ShareAsk {
  open: boolean;
  asked: boolean;
}

/**
 * Whether Today asks to share results: only when sharing is open, never
 * again after an answer, never in the demo, and not before there is a
 * result of the player's own to share: `cards`, how many a yes would send
 * now (a goal just set, or a sale of a month ago, makes none).
 */
export function asksToShare(s: ShareAsk | undefined, demo: boolean, cards: number | undefined): boolean {
  if (!s || demo || !s.open || s.asked) return false;
  return cards !== undefined && cards > 0;
}

/** A change under this (percent) is not a move worth a line. */
const MOVE_MIN = 3;
/** Beyond these a price did not move: it was, or is, one listing at a wrong price (as the engine's market trend). */
const RISE_MAX = 200;
const FALL_MAX = -90;
/** With fewer listings one seller makes the price. */
const MOVE_LISTINGS = 20;

/**
 * The day's big moves: the `n` largest rises, then the `n` largest falls,
 * of `rows`, the items the most gold changes hands for: among all the items
 * the largest changes are those of a few copper, where one listing makes
 * the price.
 */
export function bigMoves<T extends { change_24h: number | null; auctions: number }>(rows: T[], n: number): T[] {
  const real = rows.filter((r) => r.auctions >= MOVE_LISTINGS && r.change_24h !== null && r.change_24h <= RISE_MAX && r.change_24h >= FALL_MAX);
  const by = (sign: 1 | -1) =>
    real
      .filter((r) => r.change_24h! * sign >= MOVE_MIN)
      .sort((a, b) => sign * (b.change_24h! - a.change_24h!))
      .slice(0, n);
  return [...by(1), ...by(-1)];
}

/**
 * What an answer kept for a page opened again is good for: the same question
 * on the same data. After a sync or new prices (revision) an old one could
 * still say that the character is missing with the character just arrived.
 */
export function keptKey(app: { demo: boolean; revision: number; market: { region: string; ruleset: string; house: string } }, asked: string): string {
  return `${asked}|${app.demo}|${app.revision}|${app.market.region}/${app.market.ruleset}/${app.market.house}`;
}

/** How old the prices are, in whole hours, once over three: the plan says so itself, and is asked again as they age (0: fresh, or none). */
export function oldHours(at: number | null | undefined, now = Date.now() / 1000): number {
  const hours = at ? Math.floor((now - at) / 3_600) : 0;
  return hours >= 3 ? hours : 0;
}
