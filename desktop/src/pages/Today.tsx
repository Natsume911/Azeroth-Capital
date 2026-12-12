// The home page: today's plan as one number with its range first, then
// what to do now to make gold, in the order of the game's cycle (buy,
// craft, sell) and in plain words, as the addon's Next step panel says it
// in game. Every block links to its detail page. Ported from the Mac app's
// TodayView.swift.

import "./Dashboard.css";
import type { ComponentChildren } from "preact";
import { ArrowLeftRight, Hammer, Repeat2, Swords, Tag, TriangleExclamationPoint } from "lucide-preact";
import type { LucideIcon } from "lucide-preact";
import { L } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad, useStore } from "../store";
import { engine, type GameEventInfo, type GoalLogInfo, type GoldGoalInfo, type GoldTodayInfo, type OutcomeInfo, type Plan, type PlanLineInfo, type ResetStockInfo, type ResetStockLineInfo, type StockAdviceInfo, type TodayPlanInfo, type TradingView } from "../generated/engine";
import { Chip, Disclosure, EmptyLine, Money, MoneyField, OutcomeFigure, Panel, Spinner, TipLines, rangeScale, useTip, type RangeScale } from "../components/ui";
import { useEffect, useRef, useState } from "preact/hooks";
import { GoldLink, SetupStep, StockRow, chooseGameFolder, countdown, dayStart, installAddon, measured, refreshNow, howInGame, howInGameLabel } from "./DashboardParts";

export function TodayPage() {
  const { app, nav } = useStore();
  const character = nav.craftingCharacter;
  // As the Mac's quietCall: a call that fails says nothing, the block says
  // in place what is missing. Each block shows as soon as its data is in.
  const quiet = { quiet: true };
  const today = useLoad(() => engine.todayPlan(market(), character), [character], quiet);
  const plan = useLoad(() => engine.productionPlan(market(), character, null, true), [character], quiet);
  const stock = useLoad(() => engine.stockAdvice(market()), [], quiet);
  const deals = useLoad(() => engine.trading(market(), null), [], quiet);
  const events = useLoad(() => engine.upcomingEvents(market()), [], quiet);
  const goldToday = useLoad(() => engine.goldToday(dayStart()), [], quiet);
  const dashboard = useLoad(() => engine.dashboard(market()), [], quiet);
  const reset = useLoad(() => engine.resetStock(market()), [], quiet);
  /** Loaded once (a reload keeps the last answer on screen). */
  const done = (l: { loading: boolean; data: unknown }) => !l.loading || l.data !== undefined;
  const quotes = dashboard.data?.quote_count ?? 0;
  const addonCurrent = app?.addon_status === "current";
  const gameRead = app?.last_game_sync != null;
  // Ready when prices are in, the addon is installed and the game has been read once.
  const ready = (quotes > 0 && addonCurrent && gameRead) || !!app?.demo;
  const gold = goldToday.data;
  const raid = events.data?.find((e) => e.kind === "raid");
  // The stock for the reset, when it has lines, takes the place of the raid's card (the event is on the Overview).
  const stockForReset = reset.data && reset.data.lines.length > 0 ? reset.data : null;

  return (
    <div class="page">
      {app && done(dashboard) && !ready && (
        <Panel title={L("Per iniziare", "To start")} trailing={<GoldLink onClick={() => store.openSettings("gioco")}>{L("Impostazioni", "Settings")}</GoldLink>}>
          <div class="dx-setup">
            <SetupStep done={quotes > 0} title={L("Prezzi del mercato scaricati", "Market prices downloaded")} detail={L("Premi Aggiorna (Ctrl+R).", "Press Refresh (Ctrl+R).")}>
              <button class="btn" onClick={refreshNow}>
                {L("Aggiorna", "Refresh")}
              </button>
            </SetupStep>
            <SetupStep
              done={addonCurrent}
              title={L("Addon installato", "Addon installed")}
              detail={L(
                "Scegli la cartella _forever_ del gioco e installa; poi attivalo in AddOns nella schermata dei personaggi.",
                "Choose the game's _forever_ folder and install; then enable it under AddOns on the character screen.",
              )}
            >
              {app.wow_folder === null ? (
                <button class="btn" onClick={chooseGameFolder}>
                  {L("Scegli…", "Choose…")}
                </button>
              ) : (
                <button class="btn" onClick={installAddon}>
                  {L("Installa", "Install")}
                </button>
              )}
            </SetupStep>
            <SetupStep
              done={gameRead}
              title={L("Il gioco letto una volta", "The game read once")}
              detail={L(
                "Entra con un personaggio, apri banca, posta e professioni, poi scrivi /reload: l'app legge tutto da sola.",
                "Log in with a character, open the bank, mailbox and professions, then type /reload: the app reads everything by itself.",
              )}
            />
          </div>
        </Panel>
      )}

      <PlanPanel plan={today.data ?? null} loaded={done(today)} gold={gold && gold.characters > 0 ? gold : null} />

      {stockForReset && <ResetPanel r={stockForReset} />}

      <CyclePanel plan={plan.data ?? null} loaded={done(plan)} />

      <div class="dx-pair">
        <DealsPanel deals={deals.data ?? null} loaded={done(deals)} />
        <StockPanel stock={stock.data ?? []} loaded={done(stock)} />
      </div>

      <GoalPanel />

      {raid && !stockForReset && <EventPanel e={raid} />}
    </div>
  );
}

// ----------------------------------------------------------- today's plan

/** The kinds of a line, in the order the plan lists them. */
const KINDS = ["craft", "flip", "carry", "sell"];

/** The symbol of each kind of line. */
function kindIcon(kind: string): LucideIcon {
  switch (kind) {
    case "craft":
      return Hammer;
    case "flip":
      return Repeat2;
    case "carry":
      return ArrowLeftRight;
    default:
      return Tag;
  }
}

function kindName(kind: string): string {
  switch (kind) {
    case "craft":
      return "Craft";
    case "flip":
      return L("Compra e rivendi", "Buy and resell");
    case "carry":
      return L("Tra case", "Between houses");
    default:
      return L("Vendi dalle scorte", "Sell from stock");
  }
}

/** Gold an hour once the player's minutes are measured, else the counts in words. */
function pace(t: TodayPlanInfo): string {
  if (t.minutes_measured && t.per_hour !== null) {
    const g = Fmt.int(Fmt.wholeGold(t.per_hour));
    return L(`circa ${g} g l'ora`, `about ${g}g an hour`);
  }
  return t.counts_text;
}

/** What is in the number, and what more gold or time would bring: the block's "?". */
function planHelp(t: TodayPlanInfo | null): string[] {
  const out = [
    L(
      "Netto: dopo il taglio della casa e i depositi delle aste che scadono. Craft, occasioni, scambi tra case e vendite dalle scorte insieme; una vendita dalle scorte conta quello che aggiunge al prezzo del mercante.",
      "Net: after the house's cut and the deposits of listings that expire. Crafts, bargains, trades between houses and sales from stock together; a sale from stock counts what it adds over a merchant's price.",
    ),
  ];
  if (!t) return out;
  if (Fmt.hasBand(t.outcome)) out.push(L("La fascia contiene otto casi su dieci, misurata sui prezzi di questa casa.", "The range holds eight cases in ten, measured on this house's prices."));
  if (t.gold_worth !== null) out.push(L(`100 g in più oggi renderebbero circa ${Fmt.rangeCoins(t.gold_worth)}.`, `100g more would bring about ${Fmt.rangeCoins(t.gold_worth)} today.`));
  if (t.hour_worth !== null) out.push(L(`Un'ora in più renderebbe circa ${Fmt.rangeCoins(t.hour_worth)}.`, `An hour more would bring about ${Fmt.rangeCoins(t.hour_worth)}.`));
  out.push(L(`Oro usato ${Fmt.coins(t.gold)} di ${Fmt.coins(t.cash)}.`, `Gold used ${Fmt.coins(t.gold)} of ${Fmt.coins(t.cash)}.`));
  if (t.kept_previous) out.push(L("Il piano è quello di prima: il nuovo non valeva il cambio.", "The plan is the one from before: the new one was not worth the change."));
  return out;
}

/** Today's plan: one number with its range, then every line by kind, what was left out. */
function PlanPanel(p: { plan: TodayPlanInfo | null; loaded: boolean; gold: GoldTodayInfo | null }) {
  const t = p.plan;
  const [leftOut, setLeftOut] = useState(false);
  let body;
  if (t) {
    const empty = t.lines.length === 0;
    const meta = [t.character ? L(`per ${t.character}`, `for ${t.character}`) : null, empty ? null : pace(t)].filter((x): x is string => !!x).join(" · ");
    body = (
      <div class="dx-plan">
        <div class="dx-plan-head">
          <div class="dx-plan-number">
            <div class="dx-headline selectable">{t.headline}</div>
            {!empty && <div class="caption">{t.evidence_text}</div>}
            {meta && <div class="caption">{meta}</div>}
          </div>
          {p.gold && <Figure title={L("Oro oggi", "Gold today")} value={<Money copper={p.gold.change} signed />} />}
        </div>
        {empty ? (
          <div class="dx-plan-empty">
            <span class="dx-callout">
              {L(
                "Con l'oro e il tempo che hai non c'è niente da fare oggi: aggiorna i prezzi o importa il personaggio.",
                "Nothing to do today with the gold and time you have: refresh the prices or import your character.",
              )}
            </span>
            <button class="btn" onClick={refreshNow}>
              {L("Aggiorna", "Refresh")}
            </button>
          </div>
        ) : (
          <div class="dx-plan-groups">
            {KINDS.map((kind) => {
              const rows = t.lines.filter((l) => l.kind === kind);
              return rows.length === 0 ? null : <PlanGroup key={kind} kind={kind} lines={rows} />;
            })}
          </div>
        )}
        {t.concentration && (
          <div class="dx-concentration">
            <TriangleExclamationPoint size={14} />
            <span>{t.concentration}</span>
          </div>
        )}
        {t.risk_note && (
          <div class="caption">
            {t.risk_note}{" "}
            <a onClick={() => store.openSettings("strategia")}>{L("Impostazioni › Strategia", "Settings › Strategy")}</a>
          </div>
        )}
        {t.left_out.length > 0 && (
          <div class="dx-plan-left">
            <Disclosure title={L(`Lasciati fuori (${t.left_out.length})`, `Left out (${t.left_out.length})`)} open={leftOut} onToggle={setLeftOut}>
              <div class="dx-plan-left-list">
                {t.left_out.map((o, i) => (
                  <div key={i} class="caption">
                    <span class="dx-plan-left-name">{o.name}</span>
                    {" — " + o.why}
                  </div>
                ))}
              </div>
            </Disclosure>
          </div>
        )}
      </div>
    );
  } else if (p.loaded) {
    body = <div class="dx-callout muted">{L("Il piano ha bisogno dei prezzi del mercato e delle ricette dei tuoi personaggi.", "The plan needs market prices and your characters' recipes.")}</div>;
  } else {
    body = <Spinner />;
  }
  return (
    <Panel
      class="dx-today-plan"
      title={L("Il piano di oggi", "Today's plan")}
      help={planHelp(t)}
      helpLabel={L("Cosa c'è nel numero", "What is in the number")}
      trailing={<GoldLink onClick={() => store.openProduction("planner")}>{L("Apri il piano", "Open the plan")}</GoldLink>}
    >
      {body}
    </Panel>
  );
}

/** The rows a group shows before the rest folds. */
const FOLD = 5;

/** What a line adds to the day: its median, else its mean. */
function lineValue(l: PlanLineInfo): number {
  return Fmt.median(l.outcome, l.outcome.mean);
}

/**
 * The lines of one kind, the best first: at most five, the rest folded
 * under one row that says how many and what they add (it opens in place);
 * the heading carries the group's total. The bars share the group's scale.
 */
function PlanGroup(p: { kind: string; lines: PlanLineInfo[] }) {
  const sorted = [...p.lines].sort((a, b) => lineValue(b) - lineValue(a));
  const scale = rangeScale(sorted.map((l) => l.outcome));
  const total = sorted.reduce((n, l) => n + lineValue(l), 0);
  return (
    <div class="dx-plan-group">
      <div class="dx-plan-kind">
        <span>{kindName(p.kind)}</span>
        <span class="num dx-plan-total" style={{ color: Fmt.signedColor(total) }}>
          {Fmt.compactCoins(total, true)}
        </span>
      </div>
      <FoldedRows rows={sorted} value={lineValue} row={(l, i) => <PlanLine key={`${l.item_id}:${l.spell_id}:${i}`} l={l} scale={scale} />} />
    </div>
  );
}

/**
 * Rows of a list in the order given: at most five, the rest folded under
 * one row that says how many and what they add (`value` of each); it opens
 * in place.
 */
function FoldedRows<T>(p: { rows: T[]; value: (r: T) => number; row: (r: T, i: number) => ComponentChildren }) {
  const [open, setOpen] = useState(false);
  const rest = p.rows.slice(FOLD);
  const shown = open || rest.length === 0 ? p.rows : p.rows.slice(0, FOLD);
  const restTotal = rest.reduce((n, r) => n + p.value(r), 0);
  return (
    <div class="dx-plan-rows">
      {shown.map(p.row)}
      {rest.length > 0 && (
        <button type="button" class="dx-plan-fold" aria-expanded={open} onClick={() => setOpen(!open)}>
          {open ? L("Mostra meno", "Show fewer") : L(`+ altri ${rest.length} · ${Fmt.aboutAmount(restTotal)}`, `+ ${rest.length} more · ${Fmt.aboutAmount(restTotal)}`)}
        </button>
      )}
    </div>
  );
}

/**
 * A line of the plan on one row: its symbol and `12× name`, the tags of
 * why it has that quantity (a sale's length and speed, the limit that cut
 * it, how long a batch takes to sell), the median and its band as a bar;
 * the band in words, the whole reason and the units already on sale in
 * its tooltip. A click opens the item.
 */
function PlanLine(p: { l: PlanLineInfo; scale: RangeScale | null }) {
  const l = p.l;
  const tip = useTip<HTMLButtonElement>();
  const Icon = kindIcon(l.kind);
  const name = `${Fmt.int(l.quantity)}× ${l.name}`;
  const speed = Fmt.speedChip(l.speed);
  const limit = Fmt.limitChip(l.stop, l.limit);
  const sells = Fmt.sellDaysChip(l.sell_days);
  const inert = l.item_id === 0;
  // A sale's reason is its length and speed, already on the chips.
  const chipsSayWhy = l.kind === "sell" && l.stop === "whole";
  return (
    <button type="button" class={`dx-line dx-plan-line ${inert ? "inert" : ""}`} aria-disabled={inert} onClick={() => !inert && store.openItem(l.item_id)} {...tip.anchor}>
      <span class="dx-plan-icon" aria-hidden="true">
        <Icon size={14} />
      </span>
      <span class="dx-plan-name dx-1line">{name}</span>
      <span class="dx-plan-tags">
        {l.duration_hours !== null && <Chip text={`${l.duration_hours} h`} color="var(--secondary)" />}
        {speed && <Chip text={speed} color={Fmt.sellSpeedColor(l.speed)} />}
        {limit && <Chip text={limit.text} color={limit.color} />}
        {sells && <Chip text={sells.text} color={sells.color} />}
      </span>
      <OutcomeFigure o={l.outcome} fallback={l.outcome.mean} loss scale={p.scale} tip={false} />
      {tip.pop(<TipLines title={name} lines={Fmt.outcomeTip(l.outcome, l.outcome.mean)} note={[chipsSayWhy ? null : l.why || null, l.sell_text]} />)}
    </button>
  );
}

// ------------------------------------------------------ stock for the reset

/** How the stock is worked out, one per line: the block's "?". */
function resetHelp(r: ResetStockInfo): string[] {
  return [
    r.not_added,
    r.rhythm.text,
    r.evidence_text,
    r.context,
    L(
      "Obiettivo: la tua quota delle vendite di 7 giorni; contano prima le scorte e le aste aperte di tutti i personaggi.",
      "Target: your share of 7 days of sales; what all characters hold or have on auction counts first.",
    ),
  ].filter((x): x is string => !!x);
}

/** The weekly rhythm's state as a chip: measured in the profit colour, the other two neutral. */
function rhythmChip(state: string): { text: string; color: string } | null {
  switch (state) {
    case "on":
      return { text: L("ritmo misurato", "rhythm measured"), color: "var(--profit)" };
    case "few":
      return { text: L("ritmo: settimane insufficienti", "rhythm: too few weeks"), color: "var(--secondary)" };
    case "worse":
      return { text: L("ritmo: nessun giorno conviene", "rhythm: no day pays"), color: "var(--secondary)" };
    default:
      return null;
  }
}

/** The state of the price band ahead that decides (`days`: 7 or 14) as a chip: amber when it fails its test. */
function weekBandChip(state: string, days: number): { text: string; color: string } | null {
  const range = L(`fascia a ${days} giorni`, `${days}-day range`);
  switch (state) {
    case "passed":
      return { text: range, color: "var(--secondary)" };
    case "failed":
      return { text: L(`${range}: non passa`, `${range}: fails its test`), color: "var(--caution)" };
    case "not_measured":
      return { text: L(`${range}: non misurata`, `${range}: not measured`), color: "var(--secondary)" };
    default:
      return null;
  }
}

/** What a line of the stock adds to the week: its median, else its mean. */
function resetValue(l: ResetStockLineInfo): number {
  return Fmt.median(l.outcome, l.outcome.mean);
}

/**
 * The stock to have ready for the next weekly reset, after today's plan
 * (shown only when it has lines): the week's number with its range, the
 * rhythm's and the band ahead's state (7 or 14 days), a row per product, what the
 * whole stock risks if prices fall back.
 */
function ResetPanel(p: { r: ResetStockInfo }) {
  const r = p.r;
  const rhythm = rhythmChip(r.rhythm.state);
  const band = weekBandChip(r.week_band, r.band_days);
  const scale = rangeScale(r.lines.map((l) => l.outcome));
  // Amber only when the fall-back would take a tenth of what the stock brings.
  const heavy = r.risk !== null && r.risk >= r.outcome.mean / 10;
  return (
    <Panel class="dx-reset" title={`${L("Scorte per il reset", "Stock for the reset")} · ${r.when_short}`} help={resetHelp(r)} helpLabel={L("Come si calcola", "How it is worked out")}>
      <div class="dx-plan">
        <div class="dx-plan-number">
          <div class="dx-headline selectable">{r.amount}</div>
          <div class="caption">{r.evidence_text}</div>
          {(rhythm || band) && (
            <div class="dx-reset-states">
              {rhythm && <Chip text={rhythm.text} color={rhythm.color} title={r.rhythm.text} />}
              {band && <Chip text={band.text} color={band.color} />}
            </div>
          )}
        </div>
        <FoldedRows rows={r.lines} value={resetValue} row={(l, i) => <ResetLine key={`${l.item_id}:${l.spell_id}:${i}`} l={l} scale={scale} />} />
        {r.risk_text && (
          <div class="caption" style={heavy ? { color: "var(--caution)" } : undefined}>
            {r.risk_text}
          </div>
        )}
      </div>
    </Panel>
  );
}

/**
 * A product of the stock on one row: its symbol and name, how many are
 * left to make (and how many today's plan makes already) or to sell, the
 * lots, the listing length and the day of the week that pays most when
 * measured; the median and its band as a bar on the right. The reasons in
 * sentences, and what it risks, in its tooltip. A click opens the item.
 */
function ResetLine(p: { l: ResetStockLineInfo; scale: RangeScale | null }) {
  const l = p.l;
  const tip = useTip<HTMLButtonElement>();
  const Icon = kindIcon(l.kind);
  const craft = l.kind === "craft";
  const inert = l.item_id === 0;
  return (
    <button type="button" class={`dx-line dx-plan-line ${inert ? "inert" : ""}`} aria-disabled={inert} onClick={() => !inert && store.openItem(l.item_id)} {...tip.anchor}>
      <span class="dx-plan-icon" aria-hidden="true">
        <Icon size={14} />
      </span>
      <span class="dx-plan-name dx-1line">{l.name}</span>
      <span class="dx-reset-qty num">
        {craft ? L(`da fare ${Fmt.int(l.left)}`, `to make ${Fmt.int(l.left)}`) : L(`da vendere ${Fmt.int(l.units)}`, `to sell ${Fmt.int(l.units)}`)}
        {craft && l.in_today > 0 && <span class="dx-reset-today">{L(`+${Fmt.int(l.in_today)} oggi`, `+${Fmt.int(l.in_today)} today`)}</span>}
      </span>
      <span class="dx-plan-tags">
        {l.lots > 0 && <Chip text={`${Fmt.int(l.lots)} × ${Fmt.int(l.lot_size)}`} color="var(--secondary)" />}
        {l.duration_hours !== null && <Chip text={`${l.duration_hours} h`} color="var(--secondary)" />}
        {l.best_weekday !== null && <Chip text={l.best_weekday} />}
      </span>
      <OutcomeFigure o={l.outcome} fallback={l.outcome.mean} loss scale={p.scale} tip={false} point={!Fmt.hasBand(l.outcome)} />
      {tip.pop(<TipLines title={l.name} lines={Fmt.outcomeTip(l.outcome, l.outcome.mean)} note={[l.why, l.risk_text]} />)}
    </button>
  );
}

// ---------------------------------------------------------------- cycle

function CyclePanel(p: { plan: Plan | null; loaded: boolean }) {
  const plan = p.plan;
  let body;
  if (plan && plan.crafts.length > 0) {
    body = (
      <div class="dx-steps">
        <Step n={1} title={L("Compra", "Buy")} text={buyText(plan)} />
        <Step n={2} title={L("Crea", "Craft")} text={craftText(plan)} />
        <Step n={3} title={L("Vendi", "Sell")} text={sellText(plan)} />
      </div>
    );
  } else if (plan) {
    body = (
      <div class="col" style={{ gap: "6px" }}>
        <div class="dx-callout dx-medium">{L("Nessun craft conviene adesso.", "No craft pays right now.")}</div>
        {plan.notes.slice(0, 3).map((n, i) => (
          <div key={i} class="caption">
            {"· " + n}
          </div>
        ))}
        <div class="caption">{L("Guarda le occasioni e le tue scorte qui sotto: spesso rendono di più.", "Look at the bargains and your stock below: they often pay more.")}</div>
      </div>
    );
  } else if (p.loaded) {
    body = <div class="dx-callout muted">{L("Il piano ha bisogno dei prezzi del mercato e delle ricette dei tuoi personaggi.", "The plan needs market prices and your characters' recipes.")}</div>;
  } else {
    body = <Spinner />;
  }
  return (
    <Panel title={L("Il tuo giro", "Your cycle")} help={howInGame()} helpLabel={howInGameLabel()} trailing={<GoldLink onClick={() => store.openProduction("planner")}>{L("Apri il piano", "Open the plan")}</GoldLink>}>
      {body}
    </Panel>
  );
}

function Figure(p: { title: string; value: ComponentChildren }) {
  return (
    <div class="col" style={{ gap: "2px" }}>
      <div class="caption">{p.title}</div>
      <div class="dx-big">{p.value}</div>
    </div>
  );
}

function Step(p: { n: number; title: string; text: string }) {
  return (
    <div class="dx-step">
      <span class="dx-step-n">{p.n}</span>
      <div>
        <div class="dx-semibold">{p.title}</div>
        <div class="dx-callout selectable">{p.text}</div>
      </div>
    </div>
  );
}

function buyText(p: Plan): string {
  const auction = p.shopping.filter((s) => !s.from_vendor);
  const vendor = p.shopping.filter((s) => s.from_vendor);
  if (auction.length === 0 && vendor.length === 0) {
    return L("Niente da comprare: i materiali li hai già.", "Nothing to buy: you already have the materials.");
  }
  const names = auction
    .slice(0, 3)
    .map((s) => `${s.quantity}× ${s.name}`)
    .join(", ");
  let s = L(`${auction.length} materiali all'asta`, `${auction.length} materials at the auction house`);
  if (names) s += " (" + names + (auction.length > 3 ? L(" e altri", " and more") : "") + ")";
  if (vendor.length > 0) s += L(`, ${vendor.length} dal mercante`, `, ${vendor.length} from a merchant`);
  return s + ".";
}

function craftText(p: Plan): string {
  const top = [...p.crafts].sort((a, b) => b.expected_profit - a.expected_profit).slice(0, 3);
  const names = top.map((c) => `${c.crafts}× ${c.name} · ${Fmt.compactCoins(Fmt.median(c.outcome, c.expected_profit), true)}`).join(", ");
  const more = p.crafts.length > 3 ? L(` e altri ${p.crafts.length - 3}`, ` and ${p.crafts.length - 3} more`) : "";
  return names + more + ".";
}

function sellText(p: Plan): string {
  const units = Fmt.number(
    p.crafts.reduce((sum, c) => sum + c.units, 0),
    0,
  );
  return L(
    `Metti all'asta i ${units} prodotti, mai sotto il minimo che il pannello mostra: copre costo, commissione e deposito.`,
    `Post the ${units} products, never below the floor the panel shows: it covers cost, cut and deposit.`,
  );
}

// ------------------------------------------------------------- bargains

function DealsPanel(p: { deals: TradingView | null; loaded: boolean }) {
  const vendor = (p.deals?.vendor_flips ?? []).slice(0, 2);
  const flips = (p.deals?.flips ?? []).slice(0, 3 - vendor.length);
  const scale = rangeScale(flips.map((f) => f.outcome));
  return (
    <Panel title={L("Occasioni di oggi", "Today's bargains")} trailing={<GoldLink onClick={() => store.go("trading")}>{L("Tutte", "All")}</GoldLink>}>
      {vendor.length === 0 && flips.length === 0 ? (
        p.loaded ? (
          <EmptyLine text={L("Nessuna occasione sicura adesso.", "No safe bargain right now.")} action={{ title: L("Apri Occasioni", "Open Bargains"), run: () => store.go("trading") }} />
        ) : (
          <div class="dx-callout muted">…</div>
        )
      ) : (
        <div class="dx-list dx-rows">
          {vendor.map((v) => (
            <Line
              key={`v${v.item_id}`}
              id={v.item_id}
              name={`${Fmt.int(v.quantity)}× ${v.name}`}
              text={L(`Compra ${v.quantity} a ≤ ${Fmt.coins(v.max_unit)} e vendili al mercante.`, `Buy ${v.quantity} at ≤ ${Fmt.coins(v.max_unit)} and sell them to a vendor.`)}
              profit={v.profit}
              scale={scale}
            />
          ))}
          {flips.map((f) => (
            <Line
              key={`f${f.item_id}`}
              id={f.item_id}
              name={`${Fmt.int(f.quantity)}× ${f.name}`}
              text={L(`Compra ${f.quantity} a ${Fmt.coins(f.buy_unit)}, rivendi a ${Fmt.coins(f.sell_unit)}.`, `Buy ${f.quantity} at ${Fmt.coins(f.buy_unit)}, resell at ${Fmt.coins(f.sell_unit)}.`)}
              profit={f.total_profit}
              outcome={f.outcome}
              scale={scale}
            />
          ))}
        </div>
      )}
    </Panel>
  );
}

/** A bargain on one row: what and how many, what it brings; what to do and the band in words in its tooltip. */
function Line(p: { id: number; name: string; text: string; profit: number; outcome?: OutcomeInfo | null; scale: RangeScale | null }) {
  const tip = useTip<HTMLButtonElement>();
  return (
    <button type="button" class="dx-line dx-row" onClick={() => store.openItem(p.id)} {...tip.anchor}>
      <span class="dx-row-name dx-1line">{p.name}</span>
      <span class="dx-plan-tags" />
      <OutcomeFigure o={p.outcome} fallback={p.profit} loss scale={p.scale} tip={false} point={p.outcome === undefined} />
      {tip.pop(<TipLines title={p.name} lines={Fmt.outcomeTip(p.outcome, p.profit)} note={p.text} />)}
    </button>
  );
}

// ---------------------------------------------------------------- stock

function StockPanel(p: { stock: StockAdviceInfo[]; loaded: boolean }) {
  const useful = p.stock.filter((a) => a.action !== "keep").slice(0, 3);
  const scale = rangeScale(useful.map((a) => a.outcome));
  return (
    <Panel title={L("Le tue scorte", "Your stock")} trailing={<GoldLink onClick={() => store.openProduction("stock")}>{L("Tutte", "All")}</GoldLink>}>
      {useful.length === 0 ? (
        <div class="dx-callout muted">{p.loaded ? L("Niente da fare con quello che hai in borsa, banca e posta.", "Nothing to do with what is in your bags, bank and mail.") : "…"}</div>
      ) : (
        <div class="dx-list dx-rows">
          {useful.map((a) => (
            <StockRow key={a.item_id} a={a} scale={scale} />
          ))}
        </div>
      )}
    </Panel>
  );
}

// ---------------------------------------------------------------- event

function EventPanel(p: { e: GameEventInfo }) {
  const e = p.e;
  const up = e.items
    .filter((i) => i.expect === "up" && i.item_id !== null)
    .slice(0, 4)
    .map((i) => i.name);
  const m = measured(e);
  return (
    <Panel title={L("Prossimo evento", "Next event")} trailing={<GoldLink onClick={() => store.go("dashboard")}>{L("Dettagli", "Details")}</GoldLink>}>
      <div class="col" style={{ gap: "4px" }}>
        <div class="dx-event-head">
          <Swords size={15} />
          <span class="title dx-callout">{e.title}</span>
          <span class="dx-callout num" style={{ color: "var(--gold)" }}>
            {countdown(e.starts_at)}
          </span>
        </div>
        {up.length > 0 && <div class="caption">{L("Domanda in salita per: ", "Demand rising for: ") + up.join(", ") + "."}</div>}
        {m && <div class="caption">{m}</div>}
      </div>
    </Panel>
  );
}

// --------------------------------------------------------------- gold goal

/** Where the first builds kept the goal, in the window's own storage. */
const OLD_GOAL_KEY = "goldGoal";

function oldGoal(): { goal: number; deadline: number } | null {
  try {
    const g = JSON.parse(localStorage.getItem(OLD_GOAL_KEY) || "null");
    return g && g.goal > 0 && g.deadline > 0 ? g : null;
  } catch {
    return null;
  }
}

/**
 * Sets (or, with nulls, removes) the goal kept in the engine's settings.
 * The app's own copy of the settings is saved with it: a later change in
 * Settings would otherwise write the goal it held before back.
 */
async function saveGoal(goal: number | null, deadline: number | null): Promise<boolean> {
  if (!(await act(() => engine.setGoal(goal, deadline)))) return false;
  await store.saveSettings({ goal_gold: goal, goal_deadline: deadline });
  return true;
}

/** A day with its Italian article: `il 10 dic`, `l'8 gen`, `l'11 gen`. */
function theDay(unix: number | null): string {
  const text = Fmt.day(unix);
  return /^(8|11)\b/.test(text) ? `l'${text}` : `il ${text}`;
}

/** A date as the date field takes it (`2026-12-24`), in local time. */
function dateField(unix: number): string {
  const d = new Date(unix * 1000);
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/** The headline's colour by the word of the odds: none for the other states. */
function reachColor(g: GoldGoalInfo): string | undefined {
  if (g.odds !== "odds") return undefined;
  switch (g.reach_word) {
    case "almost_sure":
    case "likely":
      return "var(--profit)";
    case "in_the_balance":
      return "var(--caution)";
    case "hard":
    case "very_hard":
      return "var(--loss)";
    default:
      return undefined;
  }
}

/**
 * When the goal is reached: `Arrivo: tra il 19 dic e il 4 gen, più
 * probabile il 4 gen`, `Arrivo: il 4 gen` when the three fall on the same
 * day (none without a median).
 */
function arrival(g: GoldGoalInfo): string | null {
  if (g.eta_p50 === null) return null;
  const early = g.eta_p10 ?? g.eta_p50;
  const late = g.eta_p90;
  if (late !== null && Fmt.day(early) === Fmt.day(g.eta_p50) && Fmt.day(late) === Fmt.day(g.eta_p50)) {
    return L(`Arrivo: ${theDay(g.eta_p50)}`, `Arrival: ${Fmt.day(g.eta_p50)}`);
  }
  return L(
    `Arrivo: tra ${theDay(early)} e ${late === null ? "più tardi" : theDay(late)}, più probabile ${theDay(g.eta_p50)}`,
    `Arrival: between ${Fmt.day(early)} and ${late === null ? "later" : Fmt.day(late)}, most likely ${Fmt.day(g.eta_p50)}`,
  );
}

/** The note that the plan's value has been falling: the odds may be optimistic. */
function fallingNote(n: string): boolean {
  return n.startsWith("Il valore del piano scende") || n.startsWith("The plan's value has been falling");
}

/**
 * What the odds rest on, and what the app said of the goals of the last
 * days: the last seven days' words, and once a goal's deadline has passed,
 * what came of it.
 */
function goalHelp(log: GoalLogInfo[]) {
  const last = [...log].sort((a, b) => a.day - b.day || a.deadline - b.deadline).slice(-7);
  const lines: { text: string; outcome?: boolean }[] = [];
  last.forEach((e, i) => {
    lines.push({ text: e.text });
    const next = last[i + 1];
    const lastOfGoal = !next || next.goal !== e.goal || next.deadline !== e.deadline;
    if (lastOfGoal && e.reached !== null && e.final_gold !== null) {
      const gold = Fmt.gold(e.final_gold);
      lines.push({
        text: e.reached ? L(`Obiettivo raggiunto: ${gold} alla scadenza`, `Goal reached: ${gold} at the deadline`) : L(`Obiettivo mancato: ${gold} alla scadenza`, `Goal missed: ${gold} at the deadline`),
        outcome: true,
      });
    }
  });
  return (
    <>
      <p>
        {L(
          "La probabilità viene da 2.000 percorsi simulati dei giorni che restano, sulle tue giornate delle ultime quattro settimane; le spese straordinarie restano fuori e sono dette a parte. Un acquisto grosso futuro non lo vede nessuno: per questo c'è il \"se\".",
          "The chance comes from 2,000 simulated paths of the days left, on your days of the last four weeks; extraordinary spending is left out and said apart. A big purchase ahead nobody can see: hence the \"if\".",
        )}
      </p>
      {lines.length > 0 && (
        <div class="dx-goal-memory">
          {lines.map((l, i) => (
            <div key={i} class={l.outcome ? "dx-medium" : undefined}>
              {l.text}
            </div>
          ))}
        </div>
      )}
    </>
  );
}

/** The record's line for Today, its last words a link to the record. */
function RecordLine(p: { line: string }) {
  const open = L("Apri il registro.", "Open the record.");
  const at = p.line.lastIndexOf(open);
  if (at < 0) return <div class="caption dx-goal-record">{p.line}</div>;
  return (
    <div class="caption dx-goal-record">
      {p.line.slice(0, at)}
      <a onClick={() => store.go("accounting")}>{open}</a>
    </div>
  );
}

/**
 * The gold goal kept in the engine's settings, with the chance of reaching
 * it by its deadline from the account's own days, what it needs a day,
 * what moves the odds most and when it comes; under it, the record's line.
 * A goal the first builds kept in the window's storage moves to the engine
 * once (never into the demo's database).
 */
function GoalPanel() {
  const { app } = useStore();
  const quiet = { quiet: true };
  const g = useLoad(() => engine.goal(), [app?.settings?.goal_gold, app?.settings?.goal_deadline], quiet);
  const log = useLoad(() => engine.goalLog(), [g.data], quiet);
  const record = useLoad(() => engine.trackRecord(), [], quiet);
  const [editing, setEditing] = useState(false);
  const [amount, setAmount] = useState<number | null>(null);
  const [date, setDate] = useState("");
  const migrated = useRef(false);
  const loaded = g.data !== undefined && !g.loading;
  const goal = g.data ?? null;

  // The goal of the first builds, moved to the engine once.
  useEffect(() => {
    if (migrated.current || !app || app.demo || !loaded) return;
    migrated.current = true;
    const local = oldGoal();
    if (!local) return;
    if (goal) {
      localStorage.removeItem(OLD_GOAL_KEY);
      return;
    }
    void saveGoal(local.goal, local.deadline).then((ok) => {
      if (ok) localStorage.removeItem(OLD_GOAL_KEY);
      else migrated.current = false;
    });
  }, [loaded, goal, app?.demo]);

  // The goal kept in the settings, also when its odds could not be worked out.
  const kept = goal ?? (app?.settings?.goal_gold != null && app.settings.goal_deadline != null ? { goal: app.settings.goal_gold, deadline: app.settings.goal_deadline } : null);
  const edit = () => {
    setAmount(kept?.goal ?? null);
    setDate(dateField(kept?.deadline ?? Date.now() / 1000 + 14 * 86_400));
    setEditing(true);
  };
  const save = async () => {
    // The end of the chosen day, local time.
    const deadline = Math.floor(new Date(`${date}T23:59:00`).getTime() / 1000);
    if (!amount || amount <= 0 || !(deadline > Date.now() / 1000)) return;
    if (await saveGoal(amount, deadline)) setEditing(false);
  };
  const clear = async () => {
    if (await saveGoal(null, null)) {
      if (!app?.demo) localStorage.removeItem(OLD_GOAL_KEY);
      setEditing(false);
    }
  };

  let body;
  if (editing) {
    body = (
      <div class="row wrap">
        <span>{L("Voglio arrivare a", "I want to reach")}</span>
        <MoneyField value={amount} onChange={setAmount} placeholder="1000g" width={130} label={L("Obiettivo", "Goal")} />
        <span>{L("entro il", "by")}</span>
        <input type="date" value={date} aria-label={L("Scadenza", "Deadline")} onInput={(e) => setDate((e.target as HTMLInputElement).value)} />
        <button class="btn primary" disabled={!amount} onClick={() => void save()}>
          {L("Imposta", "Set")}
        </button>
        <button class="btn" onClick={() => setEditing(false)}>
          {L("Annulla", "Cancel")}
        </button>
        {kept && (
          <button class="btn danger-text" onClick={() => void clear()}>
            {L("Togli l'obiettivo", "Remove the goal")}
          </button>
        )}
      </div>
    );
  } else if (goal) {
    const when = arrival(goal);
    body = (
      <div class="dx-goal-body">
        <div class="dx-goal-head selectable" style={{ color: reachColor(goal) }}>
          {goal.headline}
        </div>
        {goal.sentence && <div class="dx-callout">{goal.sentence}</div>}
        {goal.need_text && <div class="caption">{goal.need_text}</div>}
        {goal.lever_text && <div class="dx-callout">{goal.lever_text}</div>}
        {when && <div class="dx-callout">{when}</div>}
        {goal.notes.length > 0 && (
          <div class="dx-goal-notes">
            {goal.notes.map((n, i) => (
              <div key={i} class="dx-caption2" style={fallingNote(n) ? { color: "var(--caution)" } : undefined}>
                {n}
              </div>
            ))}
          </div>
        )}
      </div>
    );
  } else if (g.error && kept) {
    body = <EmptyLine text={L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now.")} action={{ title: L("Cambia", "Change"), run: edit }} />;
  } else if (loaded || g.error) {
    body = <EmptyLine text={L("Nessun obiettivo", "No goal")} action={{ title: L("Imposta", "Set"), run: edit }} />;
  } else {
    body = <Spinner />;
  }
  return (
    <Panel
      class="dx-goal"
      title={L("Il tuo obiettivo", "Your goal")}
      help={goalHelp(log.data ?? [])}
      helpLabel={L("Su cosa poggia", "What it rests on")}
      trailing={
        goal && !editing ? (
          <div class="dx-goal-trail">
            <span class="caption">{L(`${Fmt.gold(goal.goal)} entro ${theDay(goal.deadline)}`, `${Fmt.gold(goal.goal)} by ${Fmt.day(goal.deadline)}`)}</span>
            <button class="btn link" onClick={edit}>
              {L("Cambia", "Change")}
            </button>
          </div>
        ) : undefined
      }
    >
      {body}
      {record.data?.today_line && <RecordLine line={record.data.today_line} />}
    </Panel>
  );
}
