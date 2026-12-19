/// <reference types="vite/client" />
// The app's language (docs/TRANSLATING.md). Strings are written inline in
// pairs, as in the Mac app (`L("Mercato", "Market")`): Italian and English
// in the code, the English text the key of every other language, whose
// catalogue (i18n/app/<lang>.json, the Mac app's too) is imported here. A
// text with values names them, so the text with its placeholders is the
// key: `Lf("Circa {n} minuti", "About {n} minutes", { n })`. Until the
// welcome screen is done, the system's language.

/** The pseudo-locale: every English text accented, ~30% longer and in brackets. Never in a picker. */
export const PSEUDO = "xx";

// Every catalogue beside the keys, by language: adding a language is adding its file.
const files = import.meta.glob<Record<string, string>>(["../../i18n/app/*.json", "!../../i18n/app/keys.json"], { eager: true, import: "default" });
const catalogues: Record<string, Record<string, string>> = {};
for (const [path, entries] of Object.entries(files)) {
  const code = path.replace(/^.*\//, "").replace(/\.json$/, "");
  if (code !== "it" && code !== "en" && code !== PSEUDO) {
    catalogues[code] = Object.fromEntries(Object.entries(entries).filter(([, v]) => typeof v === "string" && v !== ""));
  }
}

/** Each language's name in its own words, for the pickers. */
const NAMES: Record<string, string> = {
  it: "Italiano", en: "English", de: "Deutsch", fr: "Français", es: "Español", pt: "Português",
  ru: "Русский", ko: "한국어", "zh-TW": "繁體中文", "zh-CN": "简体中文",
};

/** The order the pickers list languages in (docs/TRANSLATING.md's table); a catalogue not listed comes last. */
const ORDER = ["it", "en", "de", "fr", "es", "pt", "ru", "ko", "zh-TW", "zh-CN"];

/**
 * Languages whose catalogue no native speaker has reviewed yet: the pickers
 * say "(beta)" beside them. A language leaves this list once reviewed
 * (docs/TRANSLATING.md, "Review"); the Mac app keeps the same list (`Lang.beta`).
 */
export const BETA = ["de", "fr", "es"];

/** The languages the app speaks: Italian, English, then each catalogue's. */
export function languages(): string[] {
  const rank = (code: string) => (ORDER.indexOf(code) < 0 ? ORDER.length : ORDER.indexOf(code));
  return ["it", "en", ...Object.keys(catalogues).sort((a, b) => rank(a) - rank(b) || a.localeCompare(b))];
}

/** A language's name in its own words, `(beta)` beside one not reviewed yet: `Deutsch (beta)`. */
export function languageName(code: string): string {
  const name = NAMES[code] ?? code;
  return BETA.includes(code) ? `${name} (beta)` : name;
}

/** The pickers' choices: automatic, then each language by its name. */
export function languageChoices(): { value: string; label: string }[] {
  return [{ value: "auto", label: L("Automatica", "Automatic") }, ...languages().map((code) => ({ value: code, label: languageName(code) }))];
}

/** A language code from a system's (`it-IT`, `pt-BR`, `zh-Hant-TW`). */
function codeOfLocale(name: string): string {
  const parts = name.toLowerCase().replace(/_/g, "-").split("-");
  if (parts[0] === "zh") return parts.some((p) => ["hant", "tw", "hk", "mo"].includes(p)) ? "zh-TW" : "zh-CN";
  return parts[0] ?? "en";
}

/** The system's language when the app speaks it, else English. */
export function systemLanguage(): string {
  const code = codeOfLocale(typeof navigator !== "undefined" ? navigator.language ?? "en" : "en");
  return languages().includes(code) ? code : "en";
}

/**
 * `AZEROTH_CAPITAL_LANG=xx` (or a catalogue's code) when the window is
 * built or served (vite.config.ts lets the variable through): the language
 * every text takes, whatever the settings say. The engine reads the same.
 */
const forced: string | null = (() => {
  const v = String(import.meta.env.AZEROTH_CAPITAL_LANG ?? "").trim();
  return v === PSEUDO || languages().includes(v) ? v : null;
})();

let current: string = forced ?? systemLanguage();
let table: Record<string, string> | null = catalogues[current] ?? null;

/** A choice as the app speaks it: `auto` the system's, a language it does not speak English. */
export function resolveLang(choice: string | undefined | null): string {
  if (choice === "auto") return systemLanguage();
  return choice && languages().includes(choice) ? choice : "en";
}

export function setLang(choice: string | undefined | null) {
  if (!choice) return;
  current = forced ?? resolveLang(choice);
  table = catalogues[current] ?? null;
}

/** `it`, `en`, a catalogue's code, or `xx`. */
export function lang(): string {
  return current;
}

/** `L("Mercato", "Market")`: Italian, English, or the English text's translation in the current language. */
export function L(italian: string, english: string): string {
  if (current === "it") return italian;
  if (current === "en") return english;
  if (current === PSEUDO) return pseudo(english);
  return table?.[english] ?? english;
}

/**
 * `Lc("armor", "Maglia", "Mail")`: a word whose English is the same for two
 * meanings (mail armour, the mailbox). Its key is `Mail [armor]`; the
 * English and Italian are as written.
 */
export function Lc(context: string, italian: string, english: string): string {
  if (current === "it") return italian;
  if (current === "en") return english;
  if (current === PSEUDO) return pseudo(english);
  return table?.[`${english} [${context}]`] ?? english;
}

/** `Lf("Circa {n} minuti", "About {n} minutes", { n })`: a text with values. */
export function Lf(italian: string, english: string, values: Record<string, string | number>): string {
  return fill(L(italian, english), values);
}

/**
 * Whether a count takes the singular in the current language (CLDR's `one`):
 * 1 in Italian, English, German and Spanish; 0 and 1 in French and
 * Brazilian Portuguese. A text with a count has a key per form:
 * `isOne(n) ? Lf("{n} creazione", "{n} craft", { n }) : Lf("{n} creazioni", "{n} crafts", { n })`.
 */
export function isOne(n: number): boolean {
  const code = current === PSEUDO ? "en" : current;
  return code === "fr" || code === "pt" ? n === 0 || n === 1 : n === 1;
}

/** `{name}` replaced by its value, once, left to right; a name without a value stays as written. */
export function fill(text: string, values: Record<string, string | number>): string {
  return text.replace(/\{([A-Za-z_][A-Za-z0-9_]*)\}/g, (whole, name: string) =>
    Object.prototype.hasOwnProperty.call(values, name) ? String(values[name]) : whole,
  );
}

// ----------------------------------------------------------------- formats

interface LocaleInfo {
  /** BCP 47 tag for Intl and toLocaleString. */
  tag: string;
  /** Between the thousands. */
  group: string;
  /** Between a number and its percent sign. */
  percentGap: string;
}

/** The one place the window maps its language to how numbers and dates are written. */
const LOCALES: Record<string, LocaleInfo> = {
  it: { tag: "it-IT", group: ".", percentGap: "\u00a0" },
  en: { tag: "en-US", group: ",", percentGap: "" },
  de: { tag: "de-DE", group: ".", percentGap: "\u00a0" },
  fr: { tag: "fr-FR", group: "\u202f", percentGap: "\u202f" },
  es: { tag: "es-ES", group: ".", percentGap: "\u00a0" },
  pt: { tag: "pt-BR", group: ".", percentGap: "" },
  ru: { tag: "ru-RU", group: "\u00a0", percentGap: "\u00a0" },
  ko: { tag: "ko-KR", group: ",", percentGap: "" },
  "zh-TW": { tag: "zh-TW", group: ",", percentGap: "" },
  "zh-CN": { tag: "zh-CN", group: ",", percentGap: "" },
};

export function localeInfo(): LocaleInfo {
  return LOCALES[current] ?? LOCALES.en;
}

export function locale(): string {
  return localeInfo().tag;
}

/** The decimal separator of the current language (`,` in Italian). */
export function decimalSeparator(): string {
  return (1.5).toLocaleString(locale()).charAt(1);
}

const SYMBOLS: Record<string, string> = { "coin.gold": "g", "coin.silver": "s", "coin.copper": "c" };

/**
 * A symbol a translator may set (`coin.gold`, `coin.silver`, `coin.copper`):
 * Italian and English write `g`, `s` and `c`, another language its
 * catalogue's, else the English one.
 */
export function symbol(key: string): string {
  return table?.[key] ?? SYMBOLS[key] ?? key;
}

/** The coins' letters of the current language. */
export function coinLetters(): { gold: string; silver: string; copper: string } {
  return { gold: symbol("coin.gold"), silver: symbol("coin.silver"), copper: symbol("coin.copper") };
}

// ----------------------------------------------------------- pseudo-locale

const ACCENTS: Record<string, string> = {};
{
  const from = [..."AEIOUYCNDaeiouycnd"];
  const to = [..."ÅÉÎÖÜÝÇÑÐàéîôüýçñð"];
  from.forEach((c, i) => (ACCENTS[c] = to[i]));
}
// Kept as they are: placeholders, Lua formats, the game's escape sequences.
const KEPT = /\{[A-Za-z_][A-Za-z0-9_]*\}|%%|%[-+ #0]*[0-9]*(?:\.[0-9]*)?[A-Za-z]|\|c[0-9A-Fa-f]{8}|\|[rn]|\|T[^|]*\|t|\|H[^|]*\|h|\|A[^|]*\|a|\|\|/g;

/**
 * The pseudo-locale's text: the letters accented, placeholders and formats
 * kept, then ` ~~` for ~30% more length, in brackets (`Today` → `[Tôðàý ~~]`).
 * scripts/i18n.py holds the same rule (i18n/pseudo.tsv).
 */
export function pseudo(text: string): string {
  if (text === "") return text;
  let out = "";
  let count = 0;
  let pos = 0;
  const plain = (seg: string) => {
    for (const ch of seg) {
      out += ACCENTS[ch] ?? ch;
      count++;
    }
  };
  for (const m of text.matchAll(KEPT)) {
    plain(text.slice(pos, m.index));
    out += m[0];
    pos = (m.index ?? 0) + m[0].length;
  }
  plain(text.slice(pos));
  return `[${out} ${"~".repeat(Math.max(1, Math.floor((count * 3 + 9) / 10)))}]`;
}
