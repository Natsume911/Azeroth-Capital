// The app speaks Italian or English, as chosen in Settings: strings are
// written inline in pairs, as in the Mac app (`L("Mercato", "Market")`).
// Until the welcome screen is done, the system's language.

/** The system's language: Italian for an Italian system, else English. */
export function systemLanguage(): string {
  return typeof navigator !== "undefined" && navigator.language?.toLowerCase().startsWith("it") ? "it" : "en";
}

let current: string = systemLanguage();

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
