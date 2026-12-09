// Pieces the Today and Overview pages share, as the Mac app's DashboardView
// statics (countdown, measured, eventIcon), its SetupStep and the stock
// advice's sentence (StockAdviceView.detail in CraftingView.swift).

import "./Dashboard.css";
import type { ComponentChildren } from "preact";
import type { LucideIcon } from "lucide-preact";
import { Circle, CircleCheck, Gift, RotateCw, Swords, Ticket, Wrench } from "lucide-preact";
import { L, locale } from "../i18n";
import * as Fmt from "../format";
import { act, store } from "../store";
import { call } from "../bridge";
import type { CharacterSummary, GameEventInfo, StockAdviceInfo } from "../generated/engine";

/** The start of today, local time, in unix seconds. */
export function dayStart(): number {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  return Math.floor(d.getTime() / 1000);
}

/** `Dec 9, 2026` (the Mac's `.abbreviated` date without the time). */
export function dateOnly(unix: number): string {
  return new Date(unix * 1000).toLocaleDateString(locale(), { day: "numeric", month: "short", year: "numeric" });
}

/** `%+.Nf%%`: the sign always written. */
export function signedPct(v: number, digits = 0): string {
  return `${v >= 0 ? "+" : ""}${v.toFixed(digits)}%`;
}

/** `%+.Nf`: the sign always written. */
export function signedNum(v: number, digits = 1): string {
  return `${v >= 0 ? "+" : ""}${v.toFixed(digits)}`;
}

/** `in 2 d 5 h`, `in 3 h`, `started 2 d ago`. */
export function countdown(at: number): string {
  const left = at - Math.floor(Date.now() / 1000);
  if (left <= -86_400) {
    const d = Math.trunc(-left / 86_400);
    return L(`iniziato da ${d} g`, `started ${d} d ago`);
  }
  if (left <= 0) return L("in corso", "under way");
  const days = Math.floor(left / 86_400);
  const hours = Math.floor((left % 86_400) / 3_600);
  const minutes = Math.floor((left % 3_600) / 60);
  if (days > 0) return L(`tra ${days} g ${hours} h`, `in ${days} d ${hours} h`);
  if (hours > 0) return L(`tra ${hours} h ${minutes} min`, `in ${hours} h ${minutes} min`);
  return L(`tra ${minutes} min`, `in ${minutes} min`);
}

/** The symbol of each kind of event. */
export function eventIcon(kind: string): LucideIcon {
  switch (kind) {
    case "raid":
      return Swords;
    case "holiday":
      return Gift;
    case "faire":
      return Ticket;
    case "patch":
      return Wrench;
    default:
      return RotateCw;
  }
}

/**
 * What the market did, measured on this auction house: the median change
 * since the run-up began of the items expected to rise and of those
 * expected to fall.
 */
export function measured(e: GameEventInfo): string | null {
  if (e.measured_up === null && e.measured_down === null) return null;
  const since = dateOnly(e.run_up_from);
  const parts: string[] = [];
  if (e.measured_up !== null) parts.push(L(`attesi in salita ${Fmt.percent(e.measured_up)}`, `expected to rise ${Fmt.percent(e.measured_up)}`));
  if (e.measured_down !== null) parts.push(L(`attesi in calo ${Fmt.percent(e.measured_down)}`, `expected to fall ${Fmt.percent(e.measured_down)}`));
  let text = L(`Misurato su questa casa d'aste dal ${since} (mediana): `, `Measured on this auction house since ${since} (median): `) + parts.join(", ");
  if (e.market_change !== null) {
    text += L(`; il mercato nel complesso ${Fmt.percent(e.market_change)}`, `; the market as a whole ${Fmt.percent(e.market_change)}`);
  }
  return text + ".";
}

/** What to do with one owned material, in words. */
export function stockDetail(a: StockAdviceInfo): string {
  switch (a.action) {
    case "craft": {
      const c = a.craft;
      if (!c) return "";
      const sold = Fmt.number(c.product_sold_per_day);
      let s = L(
        `Crea ${c.crafts}× ${c.recipe} con ${c.crafter}: +${Fmt.money(c.total_gain)} rispetto a vendere. Il mercato ne compra circa ${sold} al giorno: di più non conviene.`,
        `Craft ${c.crafts}× ${c.recipe} with ${c.crafter}: +${Fmt.money(c.total_gain)} over selling. The market buys about ${sold} a day: more does not pay.`,
      );
      if (c.material_used < a.quantity) {
        const rest = a.quantity - c.material_used;
        const used = c.material_used;
        if (a.days_to_sell !== null && a.days_to_sell <= 14) {
          s += " " + L(`Usa ${used} di questo materiale: gli altri ${rest} vendili all'asta.`, `It uses ${used} of this material: sell the other ${rest} at auction.`);
        } else {
          s += " " + L(`Usa ${used} di questo materiale: gli altri ${rest} tienili.`, `It uses ${used} of this material: keep the other ${rest}.`);
        }
      }
      if (c.ship_to_crafter) s += " " + L(`Spediscilo prima a ${c.crafter}.`, `Mail it to ${c.crafter} first.`);
      if (c.needs_buying) s += " " + L("Serve comprare altri reagenti.", "Other reagents must be bought.");
      return s;
    }
    case "vendor":
      return L("Il mercante paga più della casa d'aste.", "A vendor pays more than the auction house.");
    case "sell": {
      const days = a.days_to_sell !== null ? Fmt.days(a.days_to_sell) : "—";
      return L(
        `Vendila all'asta: al ritmo a cui il mercato compra, con quelle già in vendita, se ne va in ${days}.`,
        `Sell it at auction: at the pace the market buys, with what is already listed, it goes in ${days}.`,
      );
    }
    default:
      if (a.days_to_sell !== null && a.days_to_sell > 14) {
        return L(
          `Tienila: con quelle già in vendita servirebbero ${Fmt.days(a.days_to_sell)} per venderla tutta.`,
          `Keep it: with what is already listed, selling it all would take ${Fmt.days(a.days_to_sell)}.`,
        );
      }
      if (a.sell_net !== null) return L("Tienila: nessuno la sta comprando all'asta in questo momento.", "Keep it: nobody is buying it at auction right now.");
      return L("Tienila: nessun prezzo affidabile al momento.", "Keep it: no reliable price right now.");
  }
}

/**
 * One line of a first-steps checklist: a tick when done, otherwise what to
 * do and its button.
 */
export function SetupStep(p: { done: boolean; title: string; detail: string; children?: ComponentChildren }) {
  return (
    <div class="dx-step-check">
      <span class={`dx-mark ${p.done ? "done" : ""}`} aria-hidden="true">
        {p.done ? <CircleCheck size={17} /> : <Circle size={17} />}
      </span>
      <div class="grow">
        <div class={p.done ? "" : "dx-medium"}>{p.title}</div>
        {!p.done && <div class="caption">{p.detail}</div>}
      </div>
      {!p.done && p.children}
    </div>
  );
}

/** A link styled as the Mac app's GoldLink buttons. */
export function GoldLink(p: { onClick: () => void; children: ComponentChildren; title?: string }) {
  return (
    <button class="btn link dx-link" onClick={p.onClick} title={p.title}>
      {p.children}
    </button>
  );
}

/** Opens the Production page on one character, in its faction's house. */
export function openCrafting(c: CharacterSummary) {
  store.setNav({ craftingCharacter: c.id });
  store.go("crafting");
  const app = store.app;
  const house = c.faction.toLowerCase();
  const settings = app?.settings;
  if ((house === "alliance" || house === "horde") && app && settings && app.market.house !== "neutral" && app.market.house !== house) {
    void act(async () => {
      await call("app.save_settings", { settings: { ...settings, house } });
      await call("app.refresh", { force: false });
    });
  }
}

/** The app's actions the checklists use. */
export const refreshNow = () => void act(() => call("app.refresh", { force: true }));
export const chooseGameFolder = () => void act(() => call("app.choose_game_folder"));
export const installAddon = () => void act(() => call("app.install_addon"));
