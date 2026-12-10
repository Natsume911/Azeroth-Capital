// Pieces the Today, Overview and Production pages share, as the Mac app's
// DashboardView statics (countdown, measured, eventIcon), its SetupStep, the
// stock advice's sentence (StockAdviceView.detail in CraftingView.swift) and
// how the cycle is done in game.

import "./Dashboard.css";
import type { ComponentChildren } from "preact";
import type { LucideIcon } from "lucide-preact";
import { Circle, CircleCheck, Gift, RotateCw, Swords, Ticket, Wrench } from "lucide-preact";
import { L, locale } from "../i18n";
import * as Fmt from "../format";
import { act, store } from "../store";
import { call } from "../bridge";
import type { CharacterSummary, GameEventInfo, StockAdviceInfo } from "../generated/engine";
import { HelpTip } from "../components/ui";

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

/** `tra 2 gg 5 h`, `tra 3 h`, `iniziato da 2 gg`. */
export const countdown = Fmt.countdown;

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

/**
 * What a sale at auction brings: `circa 3 g (tra 2 e 4)` with the house's
 * band (and the player's own results behind it: `· tarato su 12 tue
 * vendite`), else the mean with why there is none (`circa 3g 20s (stima
 * iniziale)`), else the net the advice counted; none without any.
 */
function saleValue(a: StockAdviceInfo): string | null {
  const band = Fmt.band(a.outcome, false);
  const own = Fmt.ownTag(a.outcome);
  if (band) return L(`circa ${band}`, `about ${band}`) + (own ? ` · ${own}` : "");
  const tag = Fmt.evidenceTag(a.outcome);
  if (a.outcome && tag) return L(`circa ${Fmt.coins(a.outcome.mean)} (${tag})`, `about ${Fmt.coins(a.outcome.mean)} (${tag})`);
  return a.sell_net !== null ? L(`circa ${Fmt.coins(a.sell_net)}`, `about ${Fmt.coins(a.sell_net)}`) : null;
}

/**
 * Whether waiting pays, for a sale at auction with the house's band:
 * `Aspettare: tra tre giorni vale di più 6 volte su 10.` (none otherwise).
 */
export function waitLine(a: StockAdviceInfo): string | null {
  if (a.action !== "sell" || a.wait_tenths === null) return null;
  return L(`Aspettare: tra tre giorni ${Fmt.timesInTen(a.wait_tenths, "vale di più")}.`, `Wait: in three days ${Fmt.timesInTen(a.wait_tenths, "it is worth more")}.`);
}

/**
 * A sale at auction with its length worked out, in one sentence: `Vendi
 * 20× Y a 24 h: circa 3 g (tra 2 e 4), in circa 11 ore.` (none for other
 * advice).
 */
function sellSentence(a: StockAdviceInfo, short = false): string | null {
  if (a.action !== "sell" || a.duration_hours === null) return null;
  const value = saleValue(a);
  const net = value ? `: ${value}` : "";
  // The hours only when it sells within the day: otherwise the row's tag
  // says it takes two or three listings, and a median would read as a promise.
  const when = a.sell_hours !== null && a.speed === "within_day" ? `, in ${Fmt.aboutHours(a.sell_hours)}` : "";
  // Under a line that already names the lot (`20× Y`), the lot is left out.
  if (short) return L(`Vendi a ${a.duration_hours} h${net}${when}.`, `Sell for ${a.duration_hours} h${net}${when}.`);
  return L(`Vendi ${a.quantity}× ${a.name} a ${a.duration_hours} h${net}${when}.`, `Sell ${a.quantity}× ${a.name} for ${a.duration_hours} h${net}${when}.`);
}

/** The length and the speed of a sale at auction, as a row's tag: `24 h · in giornata`. */
export function stockTag(a: StockAdviceInfo): string | null {
  if (a.action !== "sell" || a.duration_hours === null) return null;
  return a.speed ? `${a.duration_hours} h · ${Fmt.sellSpeed(a.speed)}` : `${a.duration_hours} h`;
}

/** What to do with one owned material, in words. */
export function stockDetail(a: StockAdviceInfo): string {
  const sale = sellSentence(a);
  const wait = waitLine(a);
  if (sale) return wait ? `${sale} ${wait}` : sale;
  switch (a.action) {
    case "craft": {
      const c = a.craft;
      if (!c) return "";
      const sold = Fmt.number(c.product_sold_per_day);
      let s = L(
        `Crea ${c.crafts}× ${c.recipe} con ${c.crafter}: ${Fmt.signedCoins(c.total_gain)} rispetto a vendere. Il mercato ne compra circa ${sold} al giorno: di più non conviene.`,
        `Craft ${c.crafts}× ${c.recipe} with ${c.crafter}: ${Fmt.signedCoins(c.total_gain)} over selling. The market buys about ${sold} a day: more does not pay.`,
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
      const text = L(
        `Vendila all'asta: al ritmo a cui il mercato compra, con quelle già in vendita, se ne va in ${days}.`,
        `Sell it at auction: at the pace the market buys, with what is already listed, it goes in ${days}.`,
      );
      return wait ? `${text} ${wait}` : text;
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
 * The advice in one line (the whole sentence is `stockDetail`, for the row's
 * tooltip); `short` under a line that already names the lot.
 */
export function stockLine(a: StockAdviceInfo, short = false): string {
  switch (a.action) {
    case "craft": {
      const c = a.craft;
      if (!c) return "";
      return L(`Crea ${c.crafts}× ${c.recipe} · ${Fmt.signedCoins(c.total_gain)}`, `Craft ${c.crafts}× ${c.recipe} · ${Fmt.signedCoins(c.total_gain)}`);
    }
    case "sell":
      return (
        sellSentence(a, short) ??
        (a.days_to_sell !== null ? L(`Vendila all'asta · se ne va in ${Fmt.days(a.days_to_sell)}`, `Sell it at auction · gone in ${Fmt.days(a.days_to_sell)}`) : L("Vendila all'asta", "Sell it at auction"))
      );
    default:
      if (a.action !== "vendor" && a.days_to_sell !== null && a.days_to_sell > 14) {
        return L(`Tienila · ${Fmt.days(a.days_to_sell)} per venderla tutta`, `Keep it · ${Fmt.days(a.days_to_sell)} to sell it all`);
      }
      return stockDetail(a);
  }
}

/** The "?" of the cycle: how each step is done in game (the same on Today and Production). */
export const howInGameLabel = () => L("Come farlo in gioco", "How to do it in game");

export function howInGame(): string[] {
  return [
        L(
          "Il giro che fa oro: compra i materiali, crea, vendi. In gioco lo stesso elenco è nel riquadro Prossimo passo, e un tasto fa ogni passo.",
          "The cycle that makes gold: buy the materials, craft, sell. In game the same list is in the Next step panel, and one key does each step.",
        ),
        L(
          'Compra: il tasto Prossimo passo all\'asta; con Auctionator, scheda Shopping, lista "Azeroth Capital · Spesa" (quantità e prezzo massimo già impostati); senza, il nostro pannello all\'asta, scheda Compra. I reagenti da mercante li compri col pannello accanto al mercante.',
          'Buy: the Next step key at the auction house; with Auctionator, Shopping tab, list "Azeroth Capital · Shopping" (quantity and price ceiling set); without it, our auction panel, Buy tab. Vendor reagents come from the panel beside the merchant.',
        ),
        L(
          'Crea: gli acquisti arrivano per posta: raccoglili (pulsante Raccogli tutto accanto alla posta). Poi apri la professione: accanto compare "da creare" con questi craft, un clic per lotto.',
          'Craft: purchases arrive by mail: collect them (Collect all, beside the mailbox). Then open the profession: "to craft" appears beside it with these crafts, one click per batch.',
        ),
        L(
          "Vendi: metti all'asta i prodotti al prezzo dell'app: con Auctionator, scheda Vendi; senza, il nostro pannello, scheda Vendi. Il tooltip dell'oggetto mostra il prezzo consigliato e il minimo sotto cui non scendere.",
          "Sell: list the products at the app's price: with Auctionator, Selling tab; without it, our panel, Sell tab. The item's tooltip shows the suggested price and the floor not to go below.",
        ),
  ];
}

export function HowInGame() {
  return <HelpTip label={howInGameLabel()}>{howInGame()}</HelpTip>;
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
    void store.saveSettings({ house }, { refresh: true });
  }
}

/** The app's actions the checklists use. */
export const refreshNow = () => void act(() => call("app.refresh", { force: true }));
export const chooseGameFolder = () => void act(() => call("app.choose_game_folder"));
export const installAddon = () => void act(() => call("app.install_addon"));
