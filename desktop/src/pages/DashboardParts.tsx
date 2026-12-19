// Pieces the Today, Overview and Production pages share, as the Mac app's
// DashboardView statics (countdown, measured, eventIcon), its SetupStep, the
// stock advice's sentence (StockAdviceView.detail in CraftingView.swift) and
// how the cycle is done in game.

import "./Dashboard.css";
import type { ComponentChildren } from "preact";
import type { LucideIcon } from "lucide-preact";
import { CalendarDays, Circle, CircleCheck, Gift, RotateCw, Swords, Ticket, Wrench } from "lucide-preact";
import { L, locale } from "../i18n";
import * as Fmt from "../format";
import { act, store } from "../store";
import { call } from "../bridge";
import type { CharacterSummary, GameEventInfo, StockAdviceInfo } from "../generated/engine";
import { Chip, HelpTip, OutcomeFigure, TipLines, useTip, type RangeScale } from "../components/ui";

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
    case "other":
      return CalendarDays;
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
 * What a sale at auction brings, with its full coins: `circa 3g 20s (tra
 * 2g 5s e 4g)` with the house's band (and the player's own results behind
 * it: `· tarato su 12 tue vendite`), else the mean with why there is none
 * (`circa 3g 20s (stima iniziale)`), else the net the advice counted; none
 * without any.
 */
function saleValue(a: StockAdviceInfo): string | null {
  const band = Fmt.bandWords(a.outcome, false);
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
 * 20× Y a 24 h: circa 3g 20s (tra 2g 5s e 4g), in circa 11 ore.` (none
 * for other advice). `short`, for a row whose chips already say the
 * length and whose figure says what it brings: `Vendila all'asta, in circa
 * 11 ore.`
 */
function sellSentence(a: StockAdviceInfo, short = false): string | null {
  if (a.action !== "sell" || a.duration_hours === null) return null;
  // The hours only when it sells within the day: otherwise the row's tag
  // says it takes two or three listings, and a median would read as a promise.
  const when = a.sell_hours !== null && a.speed === "within_day" ? `, in ${Fmt.aboutHours(a.sell_hours)}` : "";
  if (short) return L(`Vendila all'asta${when}.`, `Sell it at auction${when}.`);
  const value = saleValue(a);
  const net = value ? `: ${value}` : "";
  return L(`Vendi ${a.quantity}× ${a.name} a ${a.duration_hours} h${net}${when}.`, `Sell ${a.quantity}× ${a.name} for ${a.duration_hours} h${net}${when}.`);
}

/** A sale's length and speed as a row's chips: `24 h`, `in giornata` (none for other advice). */
export function SaleChips(p: { duration: number | null; speed: string | null }) {
  const speed = Fmt.speedChip(p.speed);
  return (
    <>
      {p.duration !== null && <Chip text={`${p.duration} h`} color="var(--secondary)" title={L("Durata dell'asta", "Length of the auction")} />}
      {speed && <Chip text={speed} color={Fmt.sellSpeedColor(p.speed)} title={L("Quanto presto vende", "How soon it sells")} />}
    </>
  );
}

/**
 * What the units held were bought for beside what one nets today, in one
 * short line: `Pagate 14s l'una · oggi ne ricavi 13s: −1g in tutto` (and
 * how many of them, when the purchases cover only part). None when no
 * purchase is known. It informs only: what was paid is sunk, the advice
 * weighs today's options alone.
 */
export function paidLine(a: StockAdviceInfo): string | null {
  if (a.paid_unit === null || a.paid_units <= 0) return null;
  const part = a.paid_units < a.quantity ? L(` (${a.paid_units} di ${a.quantity})`, ` (${a.paid_units} of ${a.quantity})`) : "";
  const paid = L(`Pagate ${Fmt.coins(a.paid_unit)} l'una${part}`, `Paid ${Fmt.coins(a.paid_unit)} each${part}`);
  if (a.net_unit === null || a.paid_diff === null) return paid;
  const diff = Fmt.signedCoins(a.paid_diff);
  return paid + L(` · oggi ne ricavi ${Fmt.coins(a.net_unit)}: ${diff} in tutto`, ` · today they net ${Fmt.coins(a.net_unit)}: ${diff} in all`);
}

/** Who holds a material, and where: `Main · Borse 20, Alt · Banca 5`. */
export function holdersText(a: StockAdviceInfo): string {
  return a.holders.map((h) => `${h.character} · ${Fmt.location(h.location)} ${h.quantity}`).join(", ");
}

/** The units of a material a craft advice uses (all of them when unknown). */
function usedUnits(a: StockAdviceInfo): number {
  const used = a.craft?.material_used ?? 0;
  return used > 0 ? Math.min(used, a.quantity) : a.quantity;
}

/** A material that goes into a craft, in the player's words: `15 Moonpetal: crea 5× Draught of Clarity`. */
export function craftUseWords(a: StockAdviceInfo): string {
  const c = a.craft;
  if (!c) return a.name;
  return L(`${Fmt.int(usedUnits(a))} ${a.name}: crea ${Fmt.int(c.crafts)}× ${c.recipe}`, `${Fmt.int(usedUnits(a))} ${a.name}: craft ${Fmt.int(c.crafts)}× ${c.recipe}`);
}

/**
 * A material's advice on one row: what to do as its chip (`Usa` for a
 * material that goes into a craft, never `Crea` on a raw material), what it
 * is for, `20× name` (`15 Moonpetal: crea 5× Draught of Clarity` for a
 * craft), a sale's length and speed as chips, then what it brings: a sale
 * at auction its takings after the cut, the median with the band as a bar
 * on the list's `scale`; a craft what it gains over selling; anything else
 * its value. The advice in words and who holds it are in its tooltip; a
 * click opens the item.
 */
export function StockRow(p: { a: StockAdviceInfo; scale: RangeScale | null }) {
  const a = p.a;
  const tip = useTip<HTMLButtonElement>();
  const craft = a.action === "craft" && a.craft;
  const name = craft ? craftUseWords(a) : `${Fmt.int(a.quantity)}× ${a.name}`;
  const sale = a.action === "sell";
  let figure: ComponentChildren;
  let label: string | null = null;
  if (sale) {
    // No range bar at the simple level of detail.
    figure = <OutcomeFigure o={a.outcome} fallback={a.sell_net ?? a.value} signed={false} scale={p.scale} tip={false} point={store.simple()} />;
    label = L("Incassi (dopo il taglio della casa d'aste)", "Takings (after the auction house cut)");
  } else if (craft && a.craft) {
    figure = <OutcomeFigure o={null} fallback={a.craft.total_gain} point tip={false} />;
    label = L("In più rispetto a venderli", "Over selling them");
  } else figure = <OutcomeFigure o={null} fallback={a.value} signed={false} point tip={false} />;
  return (
    <button type="button" class="dx-line dx-row" onClick={() => store.openItem(a.item_id, a.name)} {...tip.anchor}>
      <span class="dx-chip-col">
        <Chip text={Fmt.stockAction(a.action)} color={Fmt.stockColor(a.action)} />
      </span>
      <span class="dx-row-name dx-1line">{name}</span>
      <span class="dx-plan-tags">
        {(sale || craft) && <Chip text={Fmt.purpose("earn").text} color={Fmt.purpose("earn").color} title={Fmt.purpose("earn").title} />}
        {sale && <SaleChips duration={a.duration_hours} speed={a.speed} />}
      </span>
      <span title={label ?? undefined}>{figure}</span>
      {tip.pop(<TipLines title={name} lines={[label ? `${label}.` : null, stockDetail(a), paidLine(a)]} note={holdersText(a) || null} />)}
    </button>
  );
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
      const sold = Fmt.salesLine(c.product_sold_per_day);
      let s = L(
        `Usa ${craftUseWords(a)} con ${c.crafter} (${Fmt.signedCoins(c.total_gain)} rispetto a venderli). Il mercato ne compra ${sold}: di più non conviene.`,
        `Use ${craftUseWords(a)} with ${c.crafter} (${Fmt.signedCoins(c.total_gain)} over selling them). The market buys ${sold}: more does not pay.`,
      );
      if (c.material_used < a.quantity) {
        const rest = a.quantity - c.material_used;
        if (a.days_to_sell !== null && a.days_to_sell <= 14) {
          s += " " + L(`Gli altri ${rest} vendili all'asta.`, `Sell the other ${rest} at auction.`);
        } else {
          s += " " + L(`Gli altri ${rest} tienili.`, `Keep the other ${rest}.`);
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
      return L(`Usa ${craftUseWords(a)} · ${Fmt.signedCoins(c.total_gain)} rispetto a venderli`, `Use ${craftUseWords(a)} · ${Fmt.signedCoins(c.total_gain)} over selling them`);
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

/**
 * The "?" of the cycle: how each step is done in game, in the game's own
 * windows (the addon's panels are off by default; the same on Today and
 * Production).
 */
export const howInGameLabel = () => L("Come farlo in gioco", "How to do it in game");

export function howInGame(): string[] {
  return [
    L(
      "Il giro che fa oro: compra i materiali, crea, vendi. L'addon lavora dentro le finestre del gioco: ogni acquisto, creazione e asta è un tuo clic sul pulsante del gioco.",
      "The cycle that makes gold: buy the materials, craft, sell. The addon works inside the game's own windows: every purchase, craft and auction is your click on the game's button.",
    ),
    L(
      "Compra: alla casa d'aste, sopra la ricerca del gioco, c'è la riga «Da comprare» con i materiali del piano (quelli di una creazione tutti insieme). Clic su un materiale: il gioco lo cerca e la quantità è già scritta, con il prezzo massimo sotto il prezzo. Compri col pulsante Compra del gioco. I reagenti del mercante: dal mercante, il pulsante accanto alla sua finestra ne compra un lotto a ogni clic.",
      "Buy: at the auction house, over the game's search, the «To buy» row holds the plan's materials (those of one craft all together). Click a material: the game searches it and the quantity is already written, with the price ceiling under the price. You buy with the game's Buy button. Merchant reagents: at the merchant, the button beside its window buys one batch per click.",
    ),
    L(
      "Crea: gli acquisti arrivano per posta e l'addon li raccoglie da solo quando apri la cassetta. Apri la professione: le ricette del piano sono segnate in oro; scegline una e la quantità è già scritta nella finestra del gioco. Premi Crea.",
      "Craft: purchases arrive by mail and the addon collects them by itself when you open the mailbox. Open the profession: the plan's recipes are marked in gold; pick one and the quantity is already written in the game's window. Press Create.",
    ),
    L(
      "Vendi: alla casa d'aste, nelle borse, un angolo d'oro segna cosa vendere oggi. Clic destro sull'oggetto: si apre la finestra di vendita del gioco con il prezzo già scritto (mai sotto il tuo costo) e una riga che dice perché. Poi il pulsante del gioco per metterlo all'asta.",
      "Sell: at the auction house, a gold corner in the bags marks what to sell today. Right-click the item: the game's sell window opens with the price already written (never under your cost) and one line that says why. Then the game's button to post it.",
    ),
    L(
      "Il riquadro Prossimo passo e i pannelli dell'addon sono spenti di base: il riquadro si apre con un clic sul pulsante della minimappa; per averli sempre, Opzioni › Pannelli di Azeroth Capital.",
      "The Next step card and the addon's panels are off by default: a click on the minimap button opens the card; to have them always, Options › Azeroth Capital panels.",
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
