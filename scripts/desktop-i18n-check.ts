// The Windows app's languages, run outside the window (scripts/test-all.sh):
// the catalogues of the languages marked complete (i18n/complete.json) as the
// window reads them, plural forms, coin letters, numbers and a few sentences.
// Built by Vite (it resolves the catalogues' import.meta.glob) and run by node:
//
//   (cd desktop && npx vite build --ssr ../scripts/desktop-i18n-check.ts --outDir /tmp/i18n-check)
//   node /tmp/i18n-check/desktop-i18n-check.js
import { L, Lc, Lf, isOne, languageChoices, languages, locale, setLang } from "../desktop/src/i18n";
import { category, coins, money, number, parseMoney, percent } from "../desktop/src/format";
import complete from "../i18n/complete.json";
import keys from "../i18n/app/keys.json";

let failed = 0;
function eq(got: unknown, want: unknown, what: string) {
  if (JSON.stringify(got) !== JSON.stringify(want)) {
    failed++;
    console.error(`desktop-i18n-check: ${what}: got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
  }
}

const NNBSP = "\u202f";
const shipped = (complete as { app: string[] }).app;

// The pickers: automatic, Italian, English, then the catalogues in the table's order, beta marked.
eq(languages().slice(0, 2), ["it", "en"], "languages start with Italian and English");
for (const code of shipped) eq(languages().includes(code), true, `${code} is spoken`);
const labels = languageChoices().map((c) => c.label);
if (shipped.includes("de")) eq(labels.includes("Deutsch (beta)"), true, "Deutsch is marked beta");

// Every key of the apps has a translation in each complete language, as the
// window bundles it (it falls back to English silently, so a missing key
// would not show).
const catalogues = import.meta.glob<Record<string, string>>("../i18n/app/*.json", { eager: true, import: "default" });
const entries = (keys as { keys: Record<string, unknown> }).keys;
for (const code of shipped) {
  const table = catalogues[`../i18n/app/${code}.json`] ?? {};
  const missing = Object.keys(entries).filter((key) => !table[key]);
  eq(missing.slice(0, 3), [], `${code}: keys without a translation (${missing.length})`);
}

// Italian and English as written in the code.
setLang("it");
eq(L("Mercato", "Market"), "Mercato", "Italian inline");
eq(coins(12_345), "1g 23s", "Italian coins");
setLang("en");
eq(Lf("Circa {n} minuti", "About {n} minutes", { n: 12 }), "About 12 minutes", "English with a value");
eq(money(12_345_678_9), `12${NNBSP}345g 67s 89c`, "English money");
eq(Lc("armor", "Maglia", "Mail"), "Mail", "English with a context");

// One and other.
for (const code of ["it", "en", "de", "es"]) {
  setLang(code);
  eq([isOne(0), isOne(1), isOne(2)], [false, true, false], `${code} plural`);
}
setLang("fr");
eq([isOne(0), isOne(1), isOne(2)], [true, true, false], "French plural");

if (shipped.includes("de")) {
  setLang("de");
  eq(locale(), "de-DE", "German locale");
  eq(L("Casa d'aste", "Auction house"), "Auktionshaus", "German auction house");
  eq(coins(12_345), "1g 23s", "German coins");
  eq(coins(45), "45k", "German copper");
  eq(money(1_005), "10s 05k", "German money");
  eq(number(1234.5, 1), "1.234,5", "German number");
  eq(parseMoney("12g 50s 5k"), 125_005, "German amount typed");
  eq(Lc("armor", "Maglia", "Mail"), "Kette", "German mail armour");
  eq(L("Posta", "Mail"), "Post", "German mail");
  eq(Lf("Ziel verfehlt: {g}g alla scadenza", "Goal missed: {g}g at the deadline", { g: 5 }), "Ziel verfehlt: 5 g zur Frist", "German sentence");
}
if (shipped.includes("fr")) {
  setLang("fr");
  eq(L("Casa d'aste", "Auction house"), "Hôtel des ventes", "French auction house");
  eq(coins(1_045), "10pa 45pc", "French coins");
  eq(coins(125_000), "12po 50pa", "French gold");
  eq(number(1234.5, 1), `1${NNBSP}234,5`, "French number");
  eq(percent(12.5, false), `12,5${NNBSP}%`, "French percent");
  eq(parseMoney("12po 50pa"), 125_000, "French amount typed");
}
if (shipped.includes("es")) {
  setLang("es");
  // A better piece's kind is in the player's language, as its slot is.
  eq([category("Cloth"), category("Mail"), category("Two-Handed Swords")], ["Tela", "Malla", "Two-Handed Swords"], "Spanish armour kinds");
  eq(L("Casa d'aste", "Auction house"), "Casa de subastas", "Spanish auction house");
  eq(coins(12_345), "1o 23p", "Spanish coins");
  eq(coins(45), "45c", "Spanish copper");
  eq(number(1234.5, 1), "1234,5", "Spanish number (es-ES groups from five digits)");
  eq(number(12345.5, 1), "12.345,5", "Spanish number grouped");
  eq(parseMoney("3o 20p"), 32_000, "Spanish amount typed");
}

if (failed) {
  console.error(`desktop-i18n-check: ${failed} failed`);
  process.exit(1);
}
console.log("desktop-i18n-check: ok");
