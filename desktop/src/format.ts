// Formatting, the same as the Mac app's `Fmt` (Support/Format.swift) and the
// engine's own money format (capital-core money.rs).

import { L, Lc, coinLetters, localeInfo, locale, Lf } from "./i18n";
import type { FarmSpotDto, MarketId } from "./generated/engine";

const NNBSP = " ";

function groupThousands(n: number): string {
  const digits = String(n);
  let out = "";
  for (let i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 === 0) out += NNBSP;
    out += digits[i];
  }
  return out;
}

/** `12g 34s 56c`, as the engine writes it, with the language's coin letters. */
export function money(copper: number | null | undefined): string {
  if (copper === null || copper === undefined || !Number.isFinite(copper)) return "—";
  const sign = copper < 0 ? "-" : "";
  const a = Math.abs(Math.trunc(copper));
  const g = Math.floor(a / 10_000);
  const s = Math.floor(a / 100) % 100;
  const c = a % 100;
  const pad = (n: number) => String(n).padStart(2, "0");
  const k = coinLetters();
  if (g > 0) return `${sign}${groupThousands(g)}${k.gold} ${pad(s)}${k.silver} ${pad(c)}${k.copper}`;
  if (s > 0) return `${sign}${s}${k.silver} ${pad(c)}${k.copper}`;
  return `${sign}${c}${k.copper}`;
}

/**
 * An amount as the coins show it (`Coins` in components/ui.tsx), in plain
 * text for sentences and tooltips: `5g 81s`, `12s 4c`, `1.234g`.
 */
export function coins(copper: number | null | undefined): string {
  if (copper === null || copper === undefined || !Number.isFinite(copper)) return "—";
  const sign = copper < 0 ? "−" : "";
  const a = Math.abs(Math.trunc(copper));
  const g = Math.floor(a / 10_000);
  const s = Math.floor(a / 100) % 100;
  const c = a % 100;
  const k = coinLetters();
  if (g >= 1000) return `${sign}${g.toLocaleString(locale())}${k.gold}`;
  if (g > 0) return `${sign}${g}${k.gold}${s > 0 ? ` ${s}${k.silver}` : ""}`;
  if (s > 0) return `${sign}${s}${k.silver}${c > 0 ? ` ${c}${k.copper}` : ""}`;
  return `${sign}${c}${k.copper}`;
}

/**
 * An amount as a field holds it, or beside one: the coins' words, with every
 * coin where they leave the small ones out. It reads back the same.
 */
export function exactCoins(copper: number): string {
  const short = coins(copper);
  return parseMoney(short) === copper ? short : money(copper);
}

/**
 * What an amount being typed was understood as (`250` is `250g`), or null
 * when it already says so itself: not an amount yet, or written with its coins.
 */
export function understoodAs(typed: string): string | null {
  const copper = parseMoney(typed);
  if (copper === null) return null;
  const said = exactCoins(copper);
  const plain = (s: string) => s.toLowerCase().replace(/\s+/g, "");
  return plain(typed) === plain(said) || plain(typed) === plain(money(copper)) ? null : said;
}

/** `+5g 81s`: coins with the sign always written. */
export function signedCoins(copper: number | null | undefined): string {
  if (copper === null || copper === undefined || !Number.isFinite(copper)) return "—";
  return (copper > 0 ? "+" : "") + coins(copper);
}

/**
 * An amount as a row shows it, never more than two coins: from 1g gold and
 * silver (`1g 44s`, the thousands grouped), under 1g silver only (`61s`),
 * under 1s copper (`45c`). Cut, not rounded, as the coins are; `signed`
 * writes the `+` of a gain. Full coins stay in tooltips and detail panes.
 */
export function compactCoins(copper: number | null | undefined, signed = false): string {
  if (copper === null || copper === undefined || !Number.isFinite(copper)) return "—";
  const a = Math.abs(Math.trunc(copper));
  const sign = copper < 0 && a > 0 ? "−" : signed && a > 0 ? "+" : "";
  const g = Math.floor(a / 10_000);
  const s = Math.floor(a / 100) % 100;
  const k = coinLetters();
  if (g > 0) return `${sign}${g.toLocaleString(locale())}${k.gold}${s > 0 ? ` ${s}${k.silver}` : ""}`;
  if (s > 0) return `${sign}${s}${k.silver}`;
  return `${sign}${a}${k.copper}`;
}

/**
 * A sum as the end of a list says it: `circa 3 g` / `about 3g` from 1g
 * (whole gold, as the engine's sentences), under it the compact coins
 * (`circa 45s`).
 */
export function aboutAmount(copper: number, signed = false): string {
  // `signed`: a gain written with its +, as a loss with its − (never by
  // colour alone).
  const plus = signed && Math.trunc(copper) > 0 ? "+" : "";
  const body = Math.abs(copper) >= 10_000 ? plus + gold(copper) : compactCoins(copper, signed);
  return Lf("circa {band}", "about {band}", { band: body });
}

// ------------------------------------------------------------- outcomes

/** What an outcome needs for its band: the engine's `OutcomeInfo`. */
interface Ranged {
  p10: number | null;
  p50: number | null;
  p90: number | null;
  mean: number;
  loss_tenths: number | null;
  evidence: string;
  /** The player's own results behind the band: `""`, `tuned`, `checked` (`OutcomeInfo`). */
  own_level?: string;
  own_cases?: number;
  own_inside?: number;
  own_unit?: string;
}

/** Copper to whole gold, halves away from zero (outcome.rs `whole_gold`, the addon's `T.Gold`). */
export function wholeGold(copper: number): number {
  const g = copper / 10_000;
  return g >= 0 ? Math.floor(g + 0.5) : -Math.floor(-g + 0.5);
}

/** Whole gold as a number: `1.234` in Italian, the sign as asked (`+`, `−`). */
function goldNumber(copper: number, signed: boolean): string {
  const n = wholeGold(copper);
  const sign = n < 0 ? "−" : signed && n > 0 ? "+" : "";
  return sign + Math.abs(n).toLocaleString(locale());
}

/**
 * An amount of a range: from 1g up whole gold, with no silver or copper
 * (`12g`), below it the coins (`40s`); `signed` writes the `+` of a gain.
 */
export function rangeCoins(copper: number, signed = false): string {
  if (Math.abs(copper) >= 10_000) return goldNumber(copper, signed) + coinLetters().gold;
  const sign = copper < 0 ? "−" : signed && copper > 0 ? "+" : "";
  return sign + coins(Math.abs(copper));
}

/** Whether an outcome has its band: measured on the house's prices (`market`). */
export function hasBand(o: Ranged | null | undefined): o is Ranged & { p10: number; p50: number; p90: number } {
  return !!o && o.evidence === "market" && o.p10 !== null && o.p50 !== null && o.p90 !== null;
}

/**
 * The median and its band in two parts, for a big figure that puts the
 * band under the median: `+4 g` and `(tra 1 e 6)` when the three are whole
 * gold, else in compact coins (`+61s` and `(tra 13s e 1g 2s)`). The bounds
 * carry their sign when the band reaches below zero; `signed` writes the
 * median's `+`. Null without a band.
 */
export function bandParts(o: Ranged | null | undefined, signed = true): { median: string; range: string } | null {
  if (!hasBand(o)) return null;
  const crosses = o.p10 < 0;
  if ([o.p10, o.p50, o.p90].every((v) => Math.abs(v) >= 10_000)) {
    const mid = goldNumber(o.p50, signed);
    const lo = goldNumber(o.p10, crosses);
    const hi = goldNumber(o.p90, crosses);
    return { median: Lf("{body} g", "{body}g", { body: mid }), range: Lf("(tra {lo} e {hi})", "({lo} to {hi})", { lo, hi }) };
  }
  const lo = compactCoins(o.p10, crosses);
  const hi = compactCoins(o.p90, crosses);
  return { median: compactCoins(o.p50, signed), range: Lf("(tra {lo} e {hi})", "({lo} to {hi})", { lo, hi }) };
}

/**
 * The band in words with its full coins, for a tooltip or a detail pane:
 * `+61s 94c (tra 13s 70c e 1g 2s)`, the bounds signed when the band
 * reaches below zero. Null without a band.
 */
export function bandWords(o: Ranged | null | undefined, signed = true): string | null {
  if (!hasBand(o)) return null;
  const crosses = o.p10 < 0;
  const lo = crosses ? signedCoins(o.p10) : coins(o.p10);
  const hi = crosses ? signedCoins(o.p90) : coins(o.p90);
  const mid = signed ? signedCoins(o.p50) : coins(o.p50);
  return Lf("{mid} (tra {lo} e {hi})", "{mid} ({lo} to {hi})", { mid, lo, hi });
}

/** The figure a row shows of an outcome: its median, else its mean; `fallback` with no outcome. */
export function median(o: Ranged | null | undefined, fallback: number): number {
  return hasBand(o) ? o.p50 : o ? o.mean : fallback;
}

/** The loss odds that matter, from 2 in 10: `perde 2 su 10` / `loses 2 in 10`, for a small chip. */
export function lossChip(o: Ranged | null | undefined): string | null {
  if (!hasBand(o) || o.loss_tenths === null || o.loss_tenths < 2) return null;
  if (o.loss_tenths >= 10) return L("perde quasi sempre", "almost always loses");
  return Lf("perde {loss_tenths} su 10", "loses {loss_tenths} in 10", { loss_tenths: o.loss_tenths });
}

/** [`lossOdds`] only when it matters (from 2 in 10), for the line under a big figure. */
export function lossLine(o: Ranged | null | undefined): string | null {
  return hasBand(o) && o.loss_tenths !== null && o.loss_tenths >= 2 ? lossOdds(o) : null;
}

/**
 * What a row's tooltip says of its outcome, line by line: the band with its
 * full coins, how often it loses (a `signed` gain), the player's own
 * results behind it; or the mean with why there is no band; `fallback`
 * with no outcome at all.
 */
export function outcomeTip(o: Ranged | null | undefined, fallback: number, signed = true): string[] {
  const words = bandWords(o, signed);
  if (words) {
    // A sale's value or a cost loses nothing: the odds are a gain's.
    return [words, signed ? lossOdds(o) : null, ownTag(o)].filter((x): x is string => !!x);
  }
  const value = o ? o.mean : fallback;
  const text = signed ? signedCoins(value) : coins(value);
  const tag = evidenceTag(o);
  return [tag ? `${text} · ${tag}` : text];
}

/** Why an outcome has no band, as its small tag (none with a band). */
export function evidenceTag(o: Ranged | null | undefined): string | null {
  if (!o || hasBand(o)) return null;
  switch (o.evidence) {
    case "cannot_estimate":
      return L("non stimabile", "cannot be estimated");
    case "not_measured":
      return L("non misurato", "not measured");
    default:
      return L("stima iniziale", "first estimate");
  }
}

/**
 * The player's own results behind a band, as its small tag: `tarato su 43
 * tuoi lotti` / `tuned on 43 of your batches` (or sales, auctions),
 * `verificato: 24 su 30 nella fascia` / `checked: 24 of 30 inside the
 * range`. None without a band, or when the player's results do not bear on
 * it yet (no level, or no case).
 */
export function ownTag(o: Ranged | null | undefined): string | null {
  if (!hasBand(o) || !(o.own_cases && o.own_cases > 0)) return null;
  const n = int(o.own_cases ?? 0);
  switch (o.own_level) {
    case "checked":
      return Lf("verificato: {inside} su {n} nella fascia", "checked: {inside} of {n} inside the range", { inside: int(o.own_inside ?? 0), n });
    case "tuned":
      switch (o.own_unit) {
        case "sales":
          return Lf("tarato su {n} tue vendite", "tuned on {n} of your sales", { n });
        case "auctions":
          return Lf("tarato su {tuned_on} tue aste", "tuned on {tuned_on} of your auctions", { tuned_on: n });
        default:
          return Lf("tarato su {n} tuoi lotti", "tuned on {n} of your batches", { n });
      }
    default:
      return null;
  }
}

/**
 * Whole gold as the engine's own sentences write it, the thousands always
 * grouped: `1.050 g` (it), `1,050g` (en).
 */
export function gold(copper: number): string {
  const n = wholeGold(copper);
  const digits = String(Math.abs(n));
  let out = "";
  for (let i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 === 0) out += localeInfo().group;
    out += digits[i];
  }
  const body = (n < 0 ? "−" : "") + out;
  return Lf("{body} g", "{body}g", { body });
}

/** How often an action with a band loses gold: `perde 2 volte su 10` (none without a band). */
export function lossOdds(o: Ranged | null | undefined): string | null {
  if (!hasBand(o) || o.loss_tenths === null) return null;
  return timesInTen(o.loss_tenths, L("perde", "loses"));
}

/** `perde 2 volte su 10`, `perde 1 volta su 10`: a chance in tenths, as every page says it. */
export function timesInTen(n: number, verb: string): string {
  if (n <= 0) return Lf("{verb} meno di una volta su 10", "{verb} less than once in 10", { verb });
  if (n >= 10) return Lf("{verb} più di 9 volte su 10", "{verb} more than 9 times in 10", { verb });
  return n === 1 ? Lf("{verb} 1 volta su 10", "{verb} 1 time in 10", { verb }) : Lf("{verb} {n} volte su 10", "{verb} {n} times in 10", { verb, n });
}

/**
 * Parses `250g`, `12g 50s`, `1,5g`, `34s`, `5c`; a number with no coin is
 * gold (`250`); the language's coin letters too (`12po 50pa` in French,
 * `5k` in German). What
 * the app writes reads back: spaces of any kind between digits group them,
 * and so does a separator followed by exactly three digits (`1,234g` and
 * `1.234g` are 1 234 gold). Null: not an amount. The engine reads the same
 * (capital-core money.rs `parse_money`): the table both are checked on is
 * fixtures/money.tsv.
 */
export function parseMoney(text: string): number | null {
  const k = coinLetters();
  let t = text.toLowerCase().replace(/\s+/g, "");
  // The language's letters as the game's g, s and c, the longest first (`po` before `p`).
  const letters: [string, string][] = [
    [k.gold.toLowerCase(), "g"],
    [k.silver.toLowerCase(), "s"],
    [k.copper.toLowerCase(), "c"],
  ];
  if (letters.some(([from, to]) => from !== to)) {
    const swap = new Map(letters);
    const alternatives = [...swap.keys()].sort((a, b) => b.length - a.length).map((x) => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
    t = t.replace(new RegExp(`(\\d)(${alternatives.join("|")})(?![a-z])`, "g"), (_, d: string, l: string) => d + (swap.get(l) ?? l));
  }
  if (/^[\d.,]+$/.test(t)) t += "g";
  if (!/^(?:[\d.,]+[gsc])+$/.test(t)) return null;
  const factors: Record<string, number> = { g: 10_000, s: 100, c: 1 };
  let total = 0;
  for (const [, digits, unit] of t.matchAll(/([\d.,]+)([gsc])/g)) {
    const factor = factors[unit];
    const units = factor ? parseUnits(digits, factor) : null;
    if (units === null) return null;
    total += units;
    // Each coin once.
    delete factors[unit];
  }
  return copperOf(total);
}

/** An amount a number holds exactly, else null. */
const copperOf = (n: number) => (Number.isSafeInteger(n) ? n : null);

/**
 * A typed number of units worth `factor` copper each. The last separator is
 * the decimal point when it differs from the others or no three digits
 * follow it; every other one groups thousands. (`0.125` is not a grouped
 * number: none begins with a zero.) As money.rs `parse_units`.
 */
function parseUnits(typed: string, factor: number): number | null {
  const groups = typed.split(/[.,]/);
  const separators = [...typed.replace(/\d/g, "")];
  const last = groups[groups.length - 1];
  const point = separators.length === 1 ? last.length !== 3 || groups[0] === "" || groups[0] === "0" : separators[0] !== separators.at(-1);
  const decimals = point ? groups.pop()! : "";
  if (point && !decimals) return null;
  const grouped = separators.slice(0, groups.length - 1);
  if (grouped.length > 0 && !(/^[1-9]\d{0,2}$/.test(groups[0]) && groups.slice(1).every((g) => g.length === 3) && grouped.every((c) => c === grouped[0]))) return null;
  const whole = groups.join("");
  if (!whole && !point) return null;
  return Number(whole) * factor + (point ? Math.round(Number(`0.${decimals}`) * factor) : 0);
}

/** A number with the locale's separators and exactly `digits` decimals: `26,3` in Italian. */
export function number(v: number | null | undefined, digits = 1): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "—";
  return v.toLocaleString(locale(), { minimumFractionDigits: digits, maximumFractionDigits: digits });
}

/** A count of two significant digits: 7, 43, 440, 1.200 (the website's `nice`). */
function twoDigits(v: number): string {
  if (v < 1) return v < 0.5 ? "0" : "1";
  let n = Math.round(v);
  if (n >= 100) {
    const scale = 10 ** (String(n).length - 2);
    n = Math.round(n / scale) * scale;
  }
  return n.toLocaleString(locale());
}

/**
 * Sales a day said with the precision they have, never with a decimal (the
 * website's `sales_words`, the Mac app's `Fmt.sales`): a table's cell under
 * "Sold/day". Under ten sales a week, a word: "a few" from one a day,
 * "rarely" below, "none" at zero.
 */
export function sales(v: number | null | undefined): string {
  if (v === null || v === undefined || !Number.isFinite(v) || v < 0) return "—";
  if (v === 0) return L("nessuno", "none");
  if (v * 7 < 10) return v >= 1 ? L("pochi", "a few") : L("di rado", "rarely");
  return twoDigits(v);
}

/**
 * The same in a sentence: `about 40 a day (25–60)`, with the range of the
 * usual days of the last week when the house's sales are measured
 * (`ItemDetail.sales_week`).
 */
export function salesLine(v: number | null | undefined, low?: number | null, high?: number | null): string {
  if (v === null || v === undefined || !Number.isFinite(v) || v < 0) return "—";
  if (v === 0) return L("nessuno visto", "none seen");
  if (v * 7 < 10) return v >= 1 ? L("pochi al giorno", "a few a day") : L("di rado", "rarely");
  const range = low !== null && low !== undefined && high !== null && high !== undefined && twoDigits(low) !== twoDigits(high) ? ` (${twoDigits(low)}–${twoDigits(high)})` : "";
  return Lf("circa {rate} al giorno{range}", "about {rate} a day{range}", { rate: twoDigits(v), range });
}

/** `+1,5`: a number with its sign always written (`−1,5` below zero). */
export function signed(v: number | null | undefined, digits = 1): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "—";
  const r = Number(v.toFixed(digits));
  const n = number(Math.abs(v), digits);
  return r > 0 ? `+${n}` : r < 0 ? `−${n}` : n;
}

/**
 * The one percentage format: `12 %` in Italian, `12%` in English; `signed`
 * writes the `+` of a rise. `v` is already in percent (12 for 12 %). From
 * 100 on, no decimals unless asked for.
 */
export function percent(v: number | null | undefined, signed = true, digits = Math.abs(v ?? 0) >= 100 ? 0 : 1): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "—";
  const r = Number(v.toFixed(digits));
  const n = number(Math.abs(v), digits);
  const body = `${n}${localeInfo().percentGap}%`;
  return r < 0 ? `−${body}` : signed && r > 0 ? `+${body}` : body;
}

/** A share (0.12) as a percentage: `12 %`. */
export function ratio(v: number | null | undefined, digits = 0): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "—";
  return percent(v * 100, false, digits);
}

export function int(v: number | null | undefined): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "—";
  return Math.round(v).toLocaleString(locale());
}

export function date(unix: number | null | undefined): string {
  if (!unix) return "—";
  return new Date(unix * 1000).toLocaleString(locale(), { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
}

export function day(unix: number | null | undefined): string {
  if (!unix) return "—";
  return new Date(unix * 1000).toLocaleDateString(locale(), { day: "numeric", month: "short" });
}

const rtf = () => new Intl.RelativeTimeFormat(locale(), { numeric: "auto", style: "short" });

function relative(seconds: number): string {
  const abs = Math.abs(seconds);
  const f = rtf();
  if (abs < 60) return f.format(Math.round(seconds), "second");
  if (abs < 3600) return f.format(Math.round(seconds / 60), "minute");
  if (abs < 86_400) return f.format(Math.round(seconds / 3600), "hour");
  // (Whole days gone by, as the engine and the Mac count them.)
  return f.format(Math.trunc(seconds / 86_400), "day");
}

/** How long ago: "5 min ago". */
export function age(unix: number | null | undefined): string {
  if (!unix) return L("mai", "never");
  return relative(-Math.max(0, Date.now() / 1000 - unix));
}

/** Time left: `tra 2 gg 3 h` / `in 2 d 3 h`. */
export function until(unix: number | null | undefined): string {
  if (!unix) return L("presto", "soon");
  const s = Math.max(0, Math.floor(unix - Date.now() / 1000));
  const d = Math.floor(s / 86_400);
  const h = Math.floor((s % 86_400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (d > 0) return Lf("tra {days} gg {hours} h", "in {days} d {hours} h", { days: d, hours: h });
  if (h > 0) return Lf("tra {hours} h {minutes} min", "in {hours} h {minutes} min", { hours: h, minutes: m });
  return Lf("tra {minutes} min", "in {minutes} min", { minutes: Math.max(1, m) });
}

/** Time to an event: `tra 2 gg 5 h`, `in corso`, `iniziato da 3 gg`. */
export function countdown(at: number): string {
  const left = Math.trunc(at - Date.now() / 1000);
  if (left <= -86_400) {
    const d = Math.trunc(-left / 86_400);
    return Lf("iniziato da {left} gg", "started {left} d ago", { left: d });
  }
  if (left <= 0) return L("in corso", "under way");
  const days = Math.floor(left / 86_400);
  const hours = Math.floor((left % 86_400) / 3_600);
  const minutes = Math.floor((left % 3_600) / 60);
  if (days > 0) return Lf("tra {days} gg {hours} h", "in {days} d {hours} h", { days, hours });
  if (hours > 0) return Lf("tra {hours} h {minutes} min", "in {hours} h {minutes} min", { hours, minutes });
  return Lf("tra {minutes} min", "in {minutes} min", { minutes });
}

const PROFESSIONS: Record<string, [string, string]> = {
  alchemy: ["Alchimia", "Alchemy"],
  blacksmithing: ["Forgiatura", "Blacksmithing"],
  cooking: ["Cucina", "Cooking"],
  enchanting: ["Incantamento", "Enchanting"],
  engineering: ["Ingegneria", "Engineering"],
  "first-aid": ["Primo soccorso", "First Aid"],
  leatherworking: ["Conciatura", "Leatherworking"],
  tailoring: ["Sartoria", "Tailoring"],
  mining: ["Estrazione", "Mining"],
  fishing: ["Pesca", "Fishing"],
  herbalism: ["Erbalismo", "Herbalism"],
  skinning: ["Scuoiatura", "Skinning"],
};

const cap = (s: string) => (s ? s[0].toUpperCase() + s.slice(1) : s);

export function profession(slug: string): string {
  const n = PROFESSIONS[slug];
  return n ? L(n[0], n[1]) : cap(slug);
}

export function rank(key: string): string {
  switch (key) {
    case "apprentice":
      return L("Apprendista", "Apprentice");
    case "journeyman":
      return L("Lavorante", "Journeyman");
    case "expert":
      return L("Esperto", "Expert");
    case "artisan":
      return L("Artigiano", "Artisan");
    default:
      return cap(key);
  }
}

export function house(h: string): string {
  switch (h) {
    case "alliance":
      return L("Alleanza", "Alliance");
    case "horde":
      return L("Orda", "Horde");
    default:
      return "Blackwater";
  }
}

/** A realm type, in the game client's own words: `Normale`, `PvP`, `GdR`, `GdR-PvP`. */
export function ruleset(slug: string): string {
  switch (slug) {
    case "normal":
      return L("Normale", "Normal");
    case "pvp":
      return "PvP";
    case "rp":
      return L("GdR", "RP");
    case "rp-pvp":
      return L("GdR-PvP", "RP-PvP");
    default:
      return cap(slug);
  }
}

/** The regions, named the same in Settings and on the first launch. */
export function regions(): { value: string; label: string }[] {
  return [
    { value: "eu", label: L("Europa (EU)", "Europe (EU)") },
    { value: "us", label: L("Americhe (US)", "Americas (US)") },
    { value: "kr", label: L("Corea (KR)", "Korea (KR)") },
    { value: "tw", label: "Taiwan (TW)" },
  ];
}

/** The realm types, as both pickers show them. */
export function rulesets(): { value: string; label: string }[] {
  return ["normal", "pvp", "rp", "rp-pvp"].map((r) => ({ value: r, label: ruleset(r) }));
}

export function market(id: MarketId | null | undefined): string {
  if (!id) return "—";
  return `${id.region.toUpperCase()} · ${ruleset(id.ruleset)} · ${house(id.house)}`;
}

export function marketFromPath(path: string): MarketId | null {
  const parts = path.split("/");
  return parts.length === 3 ? { region: parts[0], ruleset: parts[1], house: parts[2] } : null;
}

export function location(slug: string): string {
  switch (slug) {
    case "bags":
      return L("Borse", "Bags");
    case "bank":
      return L("Banca", "Bank");
    case "mail":
      return L("Posta", "Mail");
    case "auctions":
      return L("Aste", "Auctions");
    case "equipped":
      return L("Equipaggiato", "Equipped");
    default:
      return slug;
  }
}

export function source(slug: string | null | undefined): string {
  switch (slug) {
    case "blizzard":
      return "Blizzard API";
    case "umbral":
      return "Umbral Market";
    case "demo":
      return "DEMO";
    case "addon_scan":
      return L("Scansione in gioco", "In-game scan");
    case null:
    case undefined:
      return "—";
    default:
      return slug;
  }
}

export function slot(n: number): string {
  const names: Record<number, [string, string]> = {
    1: ["Testa", "Head"],
    2: ["Collo", "Neck"],
    3: ["Spalle", "Shoulders"],
    4: ["Camicia", "Shirt"],
    5: ["Torso", "Chest"],
    6: ["Cintura", "Waist"],
    7: ["Gambe", "Legs"],
    8: ["Piedi", "Feet"],
    9: ["Polsi", "Wrists"],
    10: ["Mani", "Hands"],
    11: ["Anello 1", "Ring 1"],
    12: ["Anello 2", "Ring 2"],
    13: ["Monile 1", "Trinket 1"],
    14: ["Monile 2", "Trinket 2"],
    15: ["Mantello", "Back"],
    16: ["Mano primaria", "Main hand"],
    17: ["Mano secondaria", "Off hand"],
    18: ["A distanza", "Ranged"],
    19: ["Tabarro", "Tabard"],
  };
  const v = names[n];
  return v ? L(v[0], v[1]) : `#${n}`;
}

/** A playable race in the language of the app (the game and Battle.net name them in English). */
export function race(name: string | null | undefined): string | null {
  if (!name) return null;
  const key = name.toUpperCase().replace(/[^A-Z]/g, "");
  const names: Record<string, [string, string]> = {
    HUMAN: ["Umano", "Human"],
    DWARF: ["Nano", "Dwarf"],
    NIGHTELF: ["Elfo della notte", "Night Elf"],
    GNOME: ["Gnomo", "Gnome"],
    ORC: ["Orco", "Orc"],
    UNDEAD: ["Non morto", "Undead"],
    SCOURGE: ["Non morto", "Undead"],
    TAUREN: ["Tauren", "Tauren"],
    TROLL: ["Troll", "Troll"],
  };
  const n = names[key];
  return n ? L(n[0], n[1]) : name;
}

export function className(token: string): string {
  const key = token.toUpperCase().replace(/[^A-Z]/g, "");
  const names: Record<string, [string, string]> = {
    WARRIOR: ["Guerriero", "Warrior"],
    PALADIN: ["Paladino", "Paladin"],
    HUNTER: ["Cacciatore", "Hunter"],
    ROGUE: ["Ladro", "Rogue"],
    PRIEST: ["Sacerdote", "Priest"],
    SHAMAN: ["Sciamano", "Shaman"],
    MAGE: ["Mago", "Mage"],
    WARLOCK: ["Stregone", "Warlock"],
    DRUID: ["Druido", "Druid"],
  };
  const n = names[key];
  return n ? L(n[0], n[1]) : cap(token.toLowerCase());
}

const ITEM_STATS: Record<string, [string, string]> = {
  STRENGTH: ["Forza", "Strength"],
  AGILITY: ["Agilità", "Agility"],
  STAMINA: ["Tempra", "Stamina"],
  INTELLECT: ["Intelletto", "Intellect"],
  SPIRIT: ["Spirito", "Spirit"],
  ARMOR: ["Armatura", "Armor"],
  ATTACK_POWER: ["Potenza d'attacco", "Attack power"],
  RANGED_ATTACK_POWER: ["Potenza a distanza", "Ranged attack power"],
  FERAL_ATTACK_POWER: ["Potenza ferina", "Feral attack power"],
  DAMAGE_PER_SECOND: ["DPS dell'arma", "Weapon DPS"],
  CRIT_RATING: ["Critico", "Crit"],
  HIT_RATING: ["Colpire", "Hit"],
  CRIT_SPELL_RATING: ["Critico magico", "Spell crit"],
  HIT_SPELL_RATING: ["Colpire magico", "Spell hit"],
  SPELL_POWER: ["Potere magico", "Spell power"],
  SPELL_DAMAGE_DONE: ["Danni magici", "Spell damage"],
  SPELL_HEALING_DONE: ["Cure", "Healing"],
  MANA_REGENERATION: ["Mana ogni 5 s", "Mana per 5 s"],
  HEALTH_REGEN: ["Salute ogni 5 s", "Health per 5 s"],
  DEFENSE_SKILL_RATING: ["Difesa", "Defense"],
  DODGE_RATING: ["Schivata", "Dodge"],
  PARRY_RATING: ["Parata", "Parry"],
  BLOCK_RATING: ["Blocco", "Block"],
  BLOCK_VALUE: ["Valore di blocco", "Block value"],
};

export function itemStat(key: string): string {
  if (key === "WEAPON_TALENT") return L("talento dell'arma (punti)", "weapon talent (points)");
  const n = ITEM_STATS[key];
  if (n) return L(n[0], n[1]);
  return key
    .split("_")
    .map((w) => cap(w.toLowerCase()))
    .join(" ");
}

export function points(v: number): string {
  const digits = Math.abs(v) >= 10 ? 0 : 1;
  const s = Number(v.toFixed(digits)).toLocaleString(locale(), { maximumFractionDigits: digits });
  return v > 0 ? `+${s}` : s;
}

export function plain(v: number): string {
  return Number(v.toFixed(1)).toLocaleString(locale(), { maximumFractionDigits: 1 });
}

export function statChange(key: string, delta: number): string {
  return `${points(delta)} ${itemStat(key)}`;
}

export function statLine(stats: { key: string; value: number }[], weights: { key: string; value: number }[], max = 5): string {
  const w = new Map(weights.map((x) => [x.key, x.value]));
  return [...stats]
    .sort((a, b) => (w.get(b.key) ?? 0) * Math.abs(b.value) - (w.get(a.key) ?? 0) * Math.abs(a.value))
    .slice(0, max)
    .map((s) => `${itemStat(s.key)} ${plain(s.value)}`)
    .join(" · ");
}

export function build(spec: string | null | undefined, variant: string | null | undefined): string | null {
  if (!spec) return null;
  if (variant === "cat") return spec + L(" · gatto (DPS)", " · cat (DPS)");
  if (variant === "bear") return spec + L(" · orso (tank)", " · bear (tank)");
  return spec;
}

export function role(key: string): string {
  switch (key) {
    case "strength":
      return L("Fisico · Forza", "Physical · Strength");
    case "agility":
      return L("Fisico · Agilità", "Physical · Agility");
    case "ranged":
      return L("A distanza", "Ranged");
    case "tank":
      return "Tank";
    case "caster":
      return L("Incantatore", "Caster");
    case "healer":
      return L("Guaritore", "Healer");
    default:
      return key;
  }
}

const STAT_KEYS = ["health", "mana", "str", "agi", "sta", "int", "spi", "armor", "ap", "crit", "hit", "spellPower", "healing", "spellCrit"];

export function statOrder(key: string): number {
  const i = STAT_KEYS.indexOf(key);
  return i < 0 ? STAT_KEYS.length : i;
}

export function stat(key: string): string {
  const names: Record<string, [string, string]> = {
    health: ["Salute", "Health"],
    mana: ["Mana", "Mana"],
    str: ["Forza", "Strength"],
    agi: ["Agilità", "Agility"],
    sta: ["Tempra", "Stamina"],
    int: ["Intelletto", "Intellect"],
    spi: ["Spirito", "Spirit"],
    armor: ["Armatura", "Armor"],
    ap: ["Potenza d'attacco", "Attack power"],
    crit: ["Critico", "Crit"],
    hit: ["Colpire", "Hit"],
    spellPower: ["Potere magico", "Spell power"],
    healing: ["Bonus di cura", "Healing bonus"],
    spellCrit: ["Critico magico", "Spell crit"],
  };
  const n = names[key];
  return n ? L(n[0], n[1]) : key;
}

export function statValue(key: string, v: number): string {
  return ["crit", "hit", "spellCrit"].includes(key) ? percent(v, false, 2) : number(v, 0);
}

/** An item class as the game names it in English (`Trade Goods`), in the app's language; one it does not know as it is. */
export function category(name: string): string {
  switch (name.toLowerCase()) {
    case "armor":
      return L("Armature", "Armor");
    case "weapon":
      return L("Armi", "Weapon");
    case "consumable":
      return L("Consumabili", "Consumable");
    case "trade goods":
      return L("Materiali", "Trade Goods");
    case "tradeskill":
      return L("Materiali", "Tradeskill");
    case "recipe":
      return L("Ricette", "Recipe");
    case "container":
      return L("Contenitori", "Container");
    case "gem":
      return L("Gemme", "Gem");
    case "reagent":
      return L("Reagenti", "Reagent");
    case "projectile":
      return L("Proiettili", "Projectile");
    case "quiver":
      return L("Faretre", "Quiver");
    case "quest":
      return L("Missioni", "Quest");
    case "key":
      return L("Chiavi", "Key");
    case "miscellaneous":
      return L("Varie", "Miscellaneous");
    case "glyph":
      return L("Glifi", "Glyph");
    case "item enhancement":
      return L("Potenziamenti", "Item Enhancement");
    case "cloth":
    case "leather":
    case "mail":
    case "plate":
      return armor(name.toLowerCase());
    default:
      return name;
  }
}

export function liquidity(grade: string): string {
  switch (grade) {
    case "high":
      return L("alta", "high");
    case "medium":
      return L("media", "medium");
    case "low":
      return L("bassa", "low");
    default:
      return "—";
  }
}

export function liquidityColor(grade: string): string {
  switch (grade) {
    case "high":
      return "var(--profit)";
    case "medium":
      return "var(--gold)";
    case "low":
      return "var(--loss)";
    default:
      return "var(--secondary)";
  }
}

export function queueState(state: string): string {
  switch (state) {
    case "leading":
      return L("primo", "leading");
    case "tied":
      return L("a pari prezzo", "tied");
    case "undercut":
      return L("qualcuno sotto", "undercut");
    default:
      return L("sconosciuto", "unknown");
  }
}

export function queueColor(state: string): string {
  switch (state) {
    case "leading":
      return "var(--profit)";
    case "tied":
      return "var(--gold)";
    case "undercut":
      return "var(--loss)";
    default:
      return "var(--secondary)";
  }
}

/**
 * What to do with a material held, as its chip: `Usa` for a material that
 * goes into a craft (never `Crea` on a raw material), `Vendi`, `Mercante`,
 * `Tieni`.
 */
export function stockAction(a: string): string {
  switch (a) {
    case "craft":
      return L("Usa", "Use");
    case "sell":
      return L("Vendi", "Sell");
    case "vendor":
      return L("Mercante", "Vendor");
    default:
      return L("Tieni", "Keep");
  }
}

export function stockColor(a: string): string {
  switch (a) {
    case "craft":
      return "var(--gold)";
    case "sell":
      return "var(--profit)";
    case "vendor":
      return "var(--caution)";
    default:
      return "var(--secondary)";
  }
}

export function quality(q: number): string {
  return [Lc("quality", "Scadente", "Poor"), Lc("quality", "Comune", "Common"), Lc("quality", "Non comune", "Uncommon"), Lc("quality", "Raro", "Rare"), Lc("quality", "Epico", "Epic"), Lc("quality", "Leggendario", "Legendary")][q] ?? "";
}

export function qualityColor(q: number | null | undefined): string {
  switch (q) {
    case 0:
      return "var(--q0)";
    case 2:
      return "var(--q2)";
    case 3:
      return "var(--q3)";
    case 4:
      return "var(--q4)";
    case 5:
      return "var(--q5)";
    default:
      return "var(--text)";
  }
}

export function armor(kind: string): string {
  switch (kind) {
    case "cloth":
      return L("Stoffa", "Cloth");
    case "leather":
      return L("Cuoio", "Leather");
    case "mail":
      return Lc("armor", "Maglia", "Mail");
    case "plate":
      return L("Piastre", "Plate");
    default:
      return kind;
  }
}

export function priceRef(kind: string): string {
  const names: Record<string, [string, string]> = {
    min: ["Minimo attuale", "Current minimum"],
    market: ["Valore di mercato", "Market value"],
    median_listed: ["Mediana in vendita", "Listed median"],
    median_24h: ["Mediana 24 h", "24 h median"],
    median_7d: ["Mediana 7 giorni", "7-day median"],
    house_alliance: ["Casa dell'Alleanza", "Alliance house"],
    house_horde: ["Casa dell'Orda", "Horde house"],
    house_neutral: ["Casa Blackwater", "Blackwater house"],
    vendor_sell: ["Il mercante paga", "Vendor pays"],
    vendor_buy: ["Dal mercante", "From vendor"],
  };
  const n = names[kind];
  return n ? L(n[0], n[1]) : kind;
}

/** A duration in days: `5 h` under a day, else `2,2 gg` (it) / `2.2 d` (en). */
export function days(d: number | null | undefined): string {
  if (d === null || d === undefined || !Number.isFinite(d)) return "—";
  if (d < 1) return `${number(d * 24, 0)} h`;
  return Lf("{n} gg", "{n} d", { n: number(d, 1) });
}

/**
 * Hours in words, rounded as a person would say them: `40 min`, `circa
 * 5 ore`, `circa 3 giorni` (it) / `40 min`, `about 5 hours`, `about
 * 3 days` (en).
 */
export function aboutHours(h: number | null | undefined): string {
  if (h === null || h === undefined || !Number.isFinite(h)) return "—";
  if (h < 1) {
    const m = Math.max(5, Math.round((h * 60) / 5) * 5);
    return m >= 60 ? L("circa un'ora", "about an hour") : Lf("circa {minutes} min", "about {minutes} min", { minutes: m });
  }
  if (h < 1.5) return L("circa un'ora", "about an hour");
  if (h < 48) {
    const n = Math.round(h);
    return Lf("circa {n} ore", "about {n} hours", { n });
  }
  const d = Math.round(h / 24);
  return Lf("circa {d} giorni", "about {d} days", { d });
}

/** How soon a lot sells, in words (`within_day`, `two_or_three`, `slow`). */
export function sellSpeed(speed: string | null | undefined): string {
  switch (speed) {
    case "within_day":
      return L("in giornata", "within the day");
    case "two_or_three":
      return L("in due o tre giorni", "in two or three days");
    case "slow":
      return L("lenta", "slow");
    default:
      return "—";
  }
}

/** How soon a lot sells, as a row's small chip: `in giornata`, `2–3 giorni`, `lenta`. */
export function speedChip(speed: string | null | undefined): string | null {
  switch (speed) {
    case "within_day":
      return L("in giornata", "within the day");
    case "two_or_three":
      return L("2–3 giorni", "2–3 days");
    case "slow":
      return L("lenta", "slow");
    default:
      return null;
  }
}

/** The colour of a speed: green within the day, neutral in a few listings, amber slow. */
export function sellSpeedColor(speed: string | null | undefined): string {
  switch (speed) {
    case "within_day":
      return "var(--profit)";
    case "slow":
      return "var(--caution)";
    default:
      return "var(--secondary)";
  }
}

/**
 * How long a batch takes to sell behind the units on sale, as its chip:
 * `in giornata` within a day (neutral), `~2 giorni` beyond (caution); none
 * when its sales are not known. The engine's sentence says why.
 */
export function sellDaysChip(days: number | null | undefined): { text: string; color: string } | null {
  if (days === null || days === undefined || !isFinite(days)) return null;
  if (days <= 1) return { text: L("in giornata", "within the day"), color: "var(--secondary)" };
  const n = Math.max(1, Math.round(days));
  return { text: n <= 1 ? L("oltre 1 giorno", "over 1 day") : Lf("~{n} giorni", "~{n} days", { n }), color: "var(--caution)" };
}

/**
 * What cut a line of the plan short, as its chip: `poco oro`, `poco tempo`,
 * `massimo per oggetto` in amber, a cooldown and the units already on sale
 * ahead (`coda di 3 giorni`: one more would wait longer) in neutral; none
 * for any other reason (its sentence goes in the tooltip).
 */
export function limitChip(stop: string, limit: string | null): { text: string; color: string } | null {
  if (stop === "cash" || limit === "cash") return { text: L("poco oro", "low gold"), color: "var(--caution)" };
  if (stop === "time") return { text: L("poco tempo", "little time"), color: "var(--caution)" };
  if (stop === "item_cap") return { text: L("massimo per oggetto", "item cap"), color: "var(--caution)" };
  if (limit === "cooldown") return { text: L("tempo di ricarica", "cooldown"), color: "var(--secondary)" };
  // The engine's longest wait (SUPPLY_WAIT_DAYS): one more would wait longer.
  if (limit === "supply_ahead") return { text: L("coda di 3 giorni", "3-day queue"), color: "var(--secondary)" };
  return null;
}

export function warning(code: string): string {
  switch (code) {
    case "no_volume":
      return L("volume sconosciuto", "unknown volume");
    case "illiquid":
      return L("poco liquido", "illiquid");
    case "cooldown":
      return L("tempo di ricarica", "cooldown");
    case "random_yield":
      return L("resa variabile", "random yield");
    case "estimated_prices":
      return L("prezzi stimati", "estimated prices");
    default:
      if (code.startsWith("missing_reagent:")) return L("reagente senza prezzo", "unpriced reagent");
      return code;
  }
}

export function signedColor(v: number | null | undefined): string {
  if (v === null || v === undefined) return "var(--secondary)";
  return v > 0 ? "var(--profit)" : v < 0 ? "var(--loss)" : "var(--secondary)";
}

/**
 * What a line is for, as its coloured tag, the same words and hues as the
 * addon's: `per guadagnare` (the plan's crafts and sales), `per salire` (the
 * path to 300), `occasione` (a bargain), `tra case` (a trade between
 * houses), `per il reset` (the stock for the weekly reset). `kind`: a plan
 * line's kind (`craft`, `flip`, `carry`, `sell`), or `earn`, `level`,
 * `deal`, `reset`.
 */
export function purpose(kind: string): { text: string; color: string; title: string } {
  switch (kind) {
    case "flip":
    case "deal":
    case "vendor":
      return { text: L("occasione", "bargain"), color: "var(--purpose-deal)", title: L("Comprata sotto il suo prezzo, per rivenderla.", "Bought under its price, to sell again.") };
    case "carry":
      return { text: L("tra case", "between houses"), color: "var(--purpose-carry)", title: L("Comprata qui, da rivendere in un'altra casa d'aste.", "Bought here, to sell at another auction house.") };
    case "level":
      return { text: L("per salire", "to level"), color: "var(--purpose-level)", title: L("Per salire di professione.", "To level the profession.") };
    case "reset":
      return { text: L("per il reset", "for the reset"), color: "var(--purpose-reset)", title: L("Scorta per il reset settimanale: a parte, non si somma a oggi.", "Stock for the weekly reset: apart, not added to today.") };
    default:
      return { text: L("per guadagnare", "to earn"), color: "var(--purpose-earn)", title: L("Per il guadagno di oggi.", "For today's gain.") };
  }
}

/** The short words a beginner meets, explained in one sentence each (the glossary on hover). */
export const GLOSSARY: Record<string, () => string> = {
  riserva: () =>
    L(
      "Riserva: la parte dell'oro che il piano non spende mai (un quarto, di base), per gli imprevisti.",
      "Reserve: the part of your gold the plan never spends (a quarter, by default), for the unexpected.",
    ),
  prezzo_massimo: () =>
    L(
      "Prezzo massimo: oltre questo prezzo l'unità non conviene più; in gioco la riga «Da comprare» non compra sopra.",
      "Price ceiling: above this price a unit no longer pays; in game the «To buy» row buys nothing over it.",
    ),
  deposito: () =>
    L(
      "Deposito perso: la casa d'aste trattiene il deposito di un'asta che scade invenduta; il piano conta quelle che probabilmente scadranno.",
      "Deposit lost: the auction house keeps the deposit of an auction that expires unsold; the plan counts those that probably will.",
    ),
  fascia: () =>
    L(
      "Fascia: tra il caso basso e quello alto, otto giorni su dieci il risultato cade qui.",
      "Range: between the low case and the high one; eight days in ten the result falls here.",
    ),
  reset: () =>
    L(
      "Reset: il riavvio settimanale delle incursioni; nei giorni prima, pozioni, cibi e incantamenti si vendono di più.",
      "Reset: the weekly restart of the raids; in the days before it, potions, food and enchantments sell more.",
    ),
  lotto: () =>
    L(
      "Lotto: un gruppo di creazioni fatte insieme e messe all'asta insieme.",
      "Batch: a group of crafts made together and posted together.",
    ),
  liquidita: () =>
    L(
      "Liquidità: quanto in fretta un oggetto si vende all'asta; alta vuol dire in giornata.",
      "Liquidity: how fast an item sells at auction; high means within the day.",
    ),
  taglio: () =>
    L(
      "Taglio della casa d'aste: la parte del prezzo che la casa d'aste trattiene quando l'oggetto si vende (5% in quelle di fazione, 15% a Blackwater).",
      "Auction house cut: the part of the price the auction house keeps when the item sells (5% at the faction houses, 15% at Blackwater).",
    ),
};

/** «misurato su 3 sessioni» / «measured over 3 sessions». */
export function measuredOver(n: number): string {
  return n === 1 ? L("misurato su 1 sessione", "measured over 1 session") : Lf("misurato su {n} sessioni", "measured over {n} sessions", { n });
}

/** What the engine says of a spot's gold an hour: where the figure comes from, and its range. */
type FarmRateFields = { hour?: number; low?: number; high?: number; basis?: string };

/**
 * A spot's gold an hour and where it comes from: `here` (the character's
 * sessions on it), `yours` (its pace on other spots) or `typical` (nobody
 * measured it: arithmetic at a usual pace, from `low` to `high`). Null when
 * the engine gives no figure for it.
 */
export function farmRate(s: Pick<FarmSpotDto, "per_hour" | "pace_sessions"> & FarmRateFields): { hour: number; words: string; about: boolean } | null {
  if (s.per_hour !== null) return { hour: s.per_hour, words: measuredOver(s.pace_sessions), about: false };
  if (!s.hour) return null;
  if (s.basis === "yours") return { hour: s.hour, words: L("al tuo ritmo in altri posti", "at your pace on other spots"), about: true };
  const range = s.low && s.high && s.low < s.high;
  return {
    hour: s.hour,
    words: range ? Lf("non misurato: da {low} a {high}", "not measured: {low} to {high}", { low: coins(s.low), high: coins(s.high) }) : L("ritmo non misurato", "pace not measured"),
    about: true,
  };
}

/** The characters with a part not read for days, each once (the engine names every part: `Liraen: bags`). */
export function staleNames(sections: string[]): string {
  return [...new Set(sections.map((s) => (s.includes(":") ? s.slice(0, s.lastIndexOf(":")) : s)))].join(", ");
}
