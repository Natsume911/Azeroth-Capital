// What keeps a form from being saved, in the words its button says when it
// is off (null: it can be saved). Pure functions:
// scripts/desktop-start-check.ts tests them.

import { L } from "./i18n";

/** Accounting › Add entry: an item and an amount. */
export function entryNeeds(item: string, amount: number | null): string | null {
  if (!item.trim()) return L("Scrivi l'oggetto.", "Type the item.");
  return amountNeeds(amount);
}

function amountNeeds(amount: number | null): string | null {
  return amount !== null && amount > 0 ? null : L("Scrivi un importo, per esempio 12g 50s.", "Type an amount, for example 12g 50s.");
}

/** Today's goal: gold or a profession, by a day not yet over. */
export function goalNeeds(f: { kind: "gold" | "profession"; amount: number | null; profession: boolean; date: string; now: number }): string | null {
  const what = f.kind === "gold" ? amountNeeds(f.amount) : f.profession ? null : L("Scegli una professione.", "Pick a profession.");
  if (what) return what;
  return endOfDay(f.date) > f.now ? null : L("Scegli un giorno da oggi in poi.", "Pick a day from today on.");
}

/** The last minute of a day as the date field writes it (`2026-12-24`), local time, in unix seconds (NaN: no day). */
export function endOfDay(date: string): number {
  return Math.floor(new Date(`${date}T23:59:00`).getTime() / 1000);
}

/** The deadline the goal's form opens on: the one set, or two weeks from now when there is none or it has passed. */
export function deadlineToEdit(set: number | null | undefined, now: number): number {
  return set && set > now ? set : now + 14 * 86_400;
}
