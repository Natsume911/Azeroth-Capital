// What keeps a form from being saved, in the words its button says when it
// is off (null: it can be saved). Pure functions:
// scripts/desktop-start-check.ts tests them.

import { L } from "./i18n";

/** The first year there is anything to enter of (a year typed with two digits is year 26). */
const FIRST_YEAR = 2004;

/**
 * Accounting › Add entry: an item, an amount, and a moment not to come.
 * `when`: what the field holds, null while it was not touched (now) and
 * empty while a date is half typed.
 */
export function entryNeeds(item: string, amount: number | null, when: string | null = null, now = 0): string | null {
  if (!item.trim()) return L("Scrivi l'oggetto.", "Type the item.");
  const missing = amountNeeds(amount);
  if (missing) return missing;
  if (when === null) return null;
  const at = momentTyped(when);
  if (at === null || new Date(at * 1000).getFullYear() < FIRST_YEAR) return L("Scrivi giorno, mese, anno e ora per intero.", "Type the day, month, year and time in full.");
  return at <= now ? null : L("Scegli un momento già passato.", "Pick a moment already past.");
}

/**
 * The item an entry is for: the one picked from the list, or the only one
 * with the whole name typed. Without it, why its units will not meet the
 * item's others (null while the names are still being asked for).
 */
export function entryItem(typed: string, picked: { item_id: number; name: string } | null, found: { item_id: number; exact: boolean }[] | null): { id: number | null; note: string | null } {
  const text = typed.trim();
  if (picked && picked.name === text) return { id: picked.item_id, note: null };
  if (!text || !found) return { id: null, note: null };
  const same = found.filter((i) => i.exact);
  if (same.length === 1) return { id: same[0].item_id, note: null };
  return {
    id: null,
    note: same.length
      ? L("Più oggetti si chiamano così: scegli quello giusto dalla lista.", "More than one item has this name: pick the right one from the list.")
      : L("Nessun oggetto si chiama così: il movimento resta separato dagli altri acquisti e vendite dell'oggetto.", "No item has this name: the entry stays apart from the item's other purchases and sales."),
  };
}

/** A moment as the date and time field writes it (`2026-12-24T18:30`), local time. */
export function momentField(unix: number): string {
  const d = new Date(unix * 1000);
  return new Date(d.getTime() - d.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
}

/** The moment the field holds; null when it is empty (a date half typed). */
export function momentTyped(field: string): number | null {
  const at = Math.floor(new Date(field).getTime() / 1000);
  return Number.isFinite(at) ? at : null;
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
