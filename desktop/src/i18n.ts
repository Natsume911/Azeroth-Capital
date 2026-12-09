// The app speaks Italian or English, as chosen in Settings: strings are
// written inline in pairs, as in the Mac app (`L("Mercato", "Market")`).

let current: string = typeof navigator !== "undefined" && navigator.language?.startsWith("it") ? "it" : "en";

export function setLang(lang: string | undefined | null) {
  if (lang === "it" || lang === "en") current = lang;
}

export function lang(): string {
  return current;
}

export function L(italian: string, english: string): string {
  return current === "it" ? italian : english;
}

export function locale(): string {
  return current === "it" ? "it-IT" : "en-US";
}
