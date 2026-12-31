// The home page, at the level of detail chosen at its top (or in Settings):
// the next move first (one action, why, the gold, where in the game, with
// the time the player has today beside it), then the goal that is set
// (ZeroGoal.tsx: the goal, its odds, its rungs and next steps; without one
// its form is under the plan). Simple: then "What to do today",
// the plan's lines as plain cards (the advice, its cost, the profit it
// should bring, when it sells, how far to trust it), the data's quality in
// one line, and the rest of the day under one closed "More for today".
// Advanced: today's plan as one number with its range and every figure of
// each line, the data's quality in full, the stock for the reset apart, the
// cycle (buy, craft, sell) built from the same lines, in plain words. Every
// line says what it is for and opens its "Why?". Every block links to its
// detail page. Before the first character the page is "Connect the game"
// and what the prices alone say (Connect.tsx). Ported from the Mac app's
// TodayView.swift.

import "./Dashboard.css";
import "./Today.css";
import { Fragment, type ComponentChildren } from "preact";
import { ArrowLeftRight, Hammer, Hourglass, Repeat2, Send, Sparkles, Store as StoreIcon, Swords, Tag, TriangleExclamationPoint } from "lucide-preact";
import type { LucideIcon } from "lucide-preact";
import { call } from "../bridge";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { deadlineToEdit, endOfDay, goalNeeds } from "../forms";
import { act, market, store, useKept, useLoad, useStore, type DetailMode, type Loaded } from "../store";
import { startFacts, useDashboard, useStage } from "../dashboard";
import { oldHours, setupNeed, todayCards, type SetupNeed } from "../start";
import { engine, type DataQualityInfo, type GameEventInfo, type GoalLogInfo, type GoldGoalInfo, type GoldTodayInfo, type OutcomeInfo, type PlanLineInfo, type ResetStockInfo, type ResetStockLineInfo, type StockAdviceInfo, type TodayPlanInfo, type TradingView } from "../generated/engine";
import { Chip, Disclosure, EmptyLine, HelpTip, Money, MoneyField, OutcomeFigure, Panel, Segmented, Spinner, TipLines, rangeScale, useTip, type RangeScale, link } from "../components/ui";
import { useEffect, useRef, useState } from "preact/hooks";
import { NoRows } from "../components/NoRows";
import { ConnectCard, PricesAlone, connectGame } from "./Connect";
import { GoldLink, StockRow, countdown, dayStart, measured, refreshNow, howInGame, howInGameLabel } from "./DashboardParts";
import { GoalPlanBody, ProfessionPicker, choiceKey, goalPlanHelp, saveProfessionGoal, type GoalKind } from "./GoalPlan";
import { RaidNightPanel } from "./RaidNight";
import { ShareCard } from "./ShareResults";
import { ZeroGoalPanel } from "./ZeroGoal";

export function TodayPage() {
  useStore();
  const { stage, data } = useStage();
  if (stage !== "connect") return <DayPage />;
  return (
    <div class="page">
      <ConnectCard data={data} />
      <PricesAlone data={data} />
    </div>
  );
}

/** The page of a player whose character the addon has read (and of the demo). */
function DayPage() {
  const { app, nav } = useStore();
  const character = nav.craftingCharacter;
  const { data: dashboard, loading: dashboardLoading } = useDashboard();
  // As the Mac's quietCall: a call that fails says nothing, the block says
  // in place what is missing. Each block shows as soon as its data is in.
  const today = useLoad(() => engine.todayPlan(market(), character), [character, oldHours(dashboard?.snapshot_at)], { quiet: true, keep: `today_plan|${character}` });
  const stock = useLoad(() => engine.stockAdvice(market()), [], { quiet: true, keep: "stock_advice" });
  const deals = useLoad(() => engine.trading(market(), null), [], { quiet: true, keep: "trading" });
  const events = useLoad(() => engine.upcomingEvents(market()), [], { quiet: true, keep: "upcoming_events" });
  const goldToday = useLoad(() => engine.goldToday(dayStart()), [], { quiet: true, keep: "gold_today", account: true });
  const reset = useLoad(() => engine.resetStock(market()), [], { quiet: true, keep: "reset_stock" });
  /** Loaded once (a reload keeps the last answer on screen). */
  const done = (l: { loading: boolean; data: unknown }) => !l.loading || l.data !== undefined;
  // Undefined until the dashboard answers (nothing is said to be missing before), null when it could not.
  const quotes = dashboard?.quote_count ?? (dashboardLoading ? undefined : null);
  const gold = goldToday.data;
  const raid = events.data?.find((e) => e.kind === "raid");
  // The stock for the reset, when it has lines, takes the place of the raid's card (the event is on Wealth › Overview).
  const stockForReset = reset.data && reset.data.lines.length > 0 ? reset.data : null;
  const simple = store.simple();
  const plan = today.data ?? null;
  const [more, setMore] = useKept("more", false);
  // The goal from the presets (its Monte Carlo: when the page opens, the
  // data are refreshed or the goal changes) and the one of the player's own:
  // set, the cards are over the plan; not set, under it.
  const [saved, setSaved] = useState(0);
  const goal = useLoad(() => engine.zeroGoal(market(), character), [character, saved], { quiet: true, keep: `zero_goal|${character}` });
  const [other, setOther] = useState(false);
  const [opening, setOpening] = useState(0);
  // A goal just set moves over the plan: the page follows it there.
  const [justSet, setJustSet] = useState<"goal" | "other" | null>(null);
  const cards = todayCards({ goal: goal.data !== undefined ? !!goal.data : goal.error ? false : undefined, other, lines: plan?.lines.length });
  useEffect(() => {
    if (!justSet || cards.indexOf(justSet) > cards.indexOf("plan")) return;
    document.querySelector(justSet === "goal" ? ".zg-card" : ".dx-goal:not(.zg-card)")?.scrollIntoView({ block: "nearest" });
    setJustSet(null);
  }, [cards.join(" "), justSet]);

  // The rest of the day: open on the advanced page, under one closed "More for today" on the simple one.
  const rest = (
    <>
      {stockForReset && <ResetPanel r={stockForReset} />}

      <RaidNightPanel character={character} />

      <CyclePanel plan={plan} loaded={done(today)} />

      <div class="dx-pair">
        <DealsPanel deals={deals} />
        <StockPanel stock={stock} />
      </div>

      <Record />

      {raid && !stockForReset && <EventPanel e={raid} />}
    </>
  );

  return (
    <div class="page">
      <TodayHeader plan={plan} demo={!!app?.demo} simple={simple} />

      <AddonReadyNotice />

      <NextMovePanel plan={plan} need={setupNeed(startFacts(dashboard))} reload={today.reload} />

      <ShareCard />

      {cards.map((card) =>
        card === "goal" ? (
          <ZeroGoalPanel
            key={card}
            character={character}
            goal={goal}
            saved={saved}
            onSaved={() => {
              setJustSet("goal");
              setSaved((n) => n + 1);
            }}
            onOther={other ? undefined : () => setOpening((n) => n + 1)}
          />
        ) : card === "other" ? (
          <GoalPanel key={card} opening={opening} onSet={setOther} onSaved={() => setJustSet("other")} />
        ) : (
          <Fragment key={card}>
            {simple ? (
              <SimplePlanPanel plan={plan} loaded={done(today)} reload={today.reload} gold={gold && gold.characters > 0 ? gold : null} quotes={quotes} />
            ) : (
              <>
                <PlanPanel plan={plan} loaded={done(today)} reload={today.reload} gold={gold && gold.characters > 0 ? gold : null} quotes={quotes} />
                {plan && <DataQualityPanel d={plan.data} />}
              </>
            )}
          </Fragment>
        ),
      )}

      <LevelPanel />

      {simple ? (
        <div class="td-more">
          <Disclosure
            title={L("Altro per oggi", "More for today")}
            summary={L("scorta per il reset, serata di raid, il tuo giro, occasioni, scorte", "stock for the reset, raid night, your cycle, bargains, stock")}
            open={more}
            onToggle={setMore}
          >
            <div class="td-more-body">{rest}</div>
          </Disclosure>
        </div>
      ) : (
        rest
      )}
    </div>
  );
}

// ------------------------------------------------------- level of detail

/** The data's word as the page says it, and its colour. */
function dataWord(word: string): { text: string; color: string } {
  switch (word) {
    case "good":
      return { text: L("Buona", "Good"), color: "var(--profit)" };
    case "poor":
      return { text: L("Scarsa", "Poor"), color: "var(--loss)" };
    default:
      return { text: L("Discreta", "Fair"), color: "var(--caution)" };
  }
}

/** A line's word of trust as the page says it, and its colour. */
function trustWord(word: string): { text: string; color: string } {
  switch (word) {
    case "high":
      return { text: L("Alta", "High"), color: "var(--profit)" };
    case "low":
      return { text: L("Bassa", "Low"), color: "var(--loss)" };
    default:
      return { text: L("Media", "Medium"), color: "var(--caution)" };
  }
}

/** Where the sales a day come from, in a few words, for the data's compact line. */
function salesShort(d: DataQualityInfo): string {
  switch (d.sales_source) {
    case "demo":
      return L("vendite dimostrative", "demo sales");
    case "region":
      return L("vendite: stima della regione", "sales: the region's estimate");
    default:
      return Lf("vendite misurate {days_observed}/7 giorni", "sales measured {days_observed}/7 days", { days_observed: d.days_observed });
  }
}

/** How the data's word is decided, behind its "?". */
function dataHelp(d: DataQualityInfo | null): string[] {
  const out = [
    L(
      "Buona: prezzi di questa casa di al massimo 3 ore, vendite misurate qui in almeno 5 degli ultimi 7 giorni (un giorno conta con 12 ore osservate) e il tuo personaggio letto dall'addon negli ultimi 3 giorni. Scarsa: nessun prezzo, o prezzi di più di un giorno. Discreta: il resto.",
      "Good: this house's prices at most 3 hours old, sales measured here on 5 of the last 7 days or more (a day counts with 12 hours observed) and your character read by the addon in the last 3 days. Poor: no prices, or prices over a day old. Fair: the rest.",
    ),
  ];
  if (d) {
    out.push(d.reasons.map((r) => r.charAt(0).toUpperCase() + r.slice(1)).join(". ") + ".");
    out.push(...d.sources.map((x) => `${x}.`));
  }
  return out;
}

/**
 * The top of the page: the data's quality in one line on the simple page
 * (its panel is on the advanced one) and the switch between the two levels
 * of detail. The demo says itself in the app's banner and badge.
 */
function TodayHeader(p: { plan: TodayPlanInfo | null; demo: boolean; simple: boolean }) {
  const d = p.plan?.data ?? null;
  return (
    <div class="td-head">
      <div class="td-head-left">
        {p.simple && d && <DataQualityLine d={d} />}
      </div>
      <div class="td-head-right">
        <span class="caption">{L("Dettaglio", "Detail")}</span>
        <Segmented<DetailMode>
          title={L("Quanto mostrare: le schede semplici o ogni cifra", "How much to show: the simple cards or every figure")}
          value={store.detailMode()}
          options={[
            { value: "simple", label: L("Semplice", "Simple") },
            { value: "advanced", label: L("Avanzato", "Advanced") },
          ]}
          onChange={(m) => store.setDetailMode(m)}
        />
      </div>
    </div>
  );
}

/**
 * Fresh prices and today's plan written for the addon: one calm line on
 * what loads them in game, until the game has read them (its next save) or
 * the player hides it. As the Mac app's TodayView.addonReadyNotice.
 */
function AddonReadyNotice() {
  const { app } = useStore();
  if (!app || app.demo || app.addon_ready_at === null) return null;
  return (
    <div class="td-ready" role="status">
      <Send size={16} aria-hidden="true" />
      <span class="grow">
        {L(
          "Il piano di oggi e i prezzi nuovi sono pronti per il gioco: scrivi /reload in gioco (o entra con un personaggio) per caricarli.",
          "Today's plan and fresh prices are ready for the game: type /reload in game (or log in) to load them.",
        )}
      </span>
      <button type="button" class="btn small" onClick={() => void act(() => call("app.dismiss_addon_ready"))}>
        {L("Capito", "Got it")}
      </button>
    </div>
  );
}

/** The data's quality in one line: its word, the prices' age, where the sales come from; the rest behind its "?". */
function DataQualityLine(p: { d: DataQualityInfo }) {
  const w = dataWord(p.d.word);
  return (
    <span class="td-dq-line caption">
      <span class="td-dot" style={{ background: w.color }} aria-hidden="true" />
      <span>
        {L("Dati: ", "Data: ")}
        <span class="dx-semibold" style={{ color: w.color }}>
          {w.text}
        </span>
        {" · "}
        {p.d.updated_at !== null ? Lf("aggiornati {age}", "updated {age}", { age: Fmt.age(p.d.updated_at) }) : L("nessun prezzo", "no prices")}
        {" · "}
        {salesShort(p.d)}
      </span>
      <HelpTip label={L("Qualità dei dati", "Data quality")}>{dataHelp(p.d)}</HelpTip>
    </span>
  );
}

/** The data under the plan in full (advanced): the word and why, the market, the prices' age, the days measured, the sales a day, every source. */
function DataQualityPanel(p: { d: DataQualityInfo }) {
  const d = p.d;
  const w = dataWord(d.word);
  const unknown = L("sconosciute", "unknown");
  const figures: { label: string; value: string; title?: string }[] = [
    { label: L("Mercato", "Market"), value: d.market },
    { label: L("Ultimo aggiornamento", "Last update"), value: d.updated_at !== null ? Fmt.age(d.updated_at) : L("mai", "never"), title: d.updated_at !== null ? Fmt.date(d.updated_at) : undefined },
    { label: L("Giorni osservati", "Days observed"), value: `${d.days_observed}/7`, title: L("Giorni degli ultimi 7 con le vendite di questa casa misurate (almeno 12 ore).", "Days of the last 7 with this house's sales measured (12 hours at least).") },
    { label: L("Prezzi salvati", "Saved prices"), value: Lf("{history_days} giorni", "{history_days} days", { history_days: Fmt.int(Math.floor(d.history_days)) }) },
    { label: L("Vendite al giorno", "Sales a day"), value: d.sales_per_day !== null ? Fmt.sales(d.sales_per_day) : unknown, title: d.sales_text ?? L("Nessuna riga del piano ha vendite al giorno note qui.", "No line of the plan has known sales a day here.") },
  ];
  return (
    <Panel class="td-dq" title={L("Qualità dei dati", "Data quality")} help={dataHelp(null)} helpLabel={L("Come si decide", "How it is decided")}>
      <div class="td-dq-head">
        <span class="td-dq-word" style={{ color: w.color }}>
          {w.text}
        </span>
        <span class="caption">{d.reasons.join("; ")}</span>
      </div>
      <div class="dx-plan-figures caption td-dq-figures">
        {figures.map((f) => (
          <span key={f.label} class="dx-plan-figure" title={f.title}>
            <span class="dx-plan-figure-label">{f.label}</span> <span class="selectable">{f.value}</span>
          </span>
        ))}
      </div>
      <div class="caption td-dq-sources">
        {d.sources.map((x) => (
          <div key={x}>{x}</div>
        ))}
      </div>
    </Panel>
  );
}

/**
 * The panel behind a line's "Why?" (both levels): why it is advised, what it
 * can earn, what would change the advice, how reliable the estimate is, how
 * fresh the data are, in the engine's sentences.
 */
function WhyPanel(p: { l: PlanLineInfo }) {
  const x = p.l.explain;
  const parts: [string, string[]][] = [
    [L("Perché te la consiglio?", "Why do you advise it?"), x.why],
    [L("Quanto posso guadagnare?", "How much can I earn?"), x.earn],
    [L("Cosa cambierebbe il consiglio?", "What would change this advice?"), x.change],
    [L("Quanto è affidabile la stima?", "How reliable is the estimate?"), x.reliable],
    [L("Quanto sono freschi i dati?", "How fresh are the data?"), x.fresh],
  ];
  return (
    <div class="td-why selectable">
      {parts.filter(([, lines]) => lines.length > 0).map(([title, lines]) => (
        <div key={title} class="td-why-part">
          <div class="td-why-title">{title}</div>
          {lines.map((t, i) => (
            <div key={i} class="td-why-line">
              {t}
            </div>
          ))}
        </div>
      ))}
    </div>
  );
}

/** The "Why?" button of a line or a card. */
function WhyButton(p: { open: boolean; onToggle: () => void }) {
  return (
    <button type="button" class="btn link td-why-btn" aria-expanded={p.open} onClick={p.onToggle}>
      {p.open ? L("Chiudi", "Close") : L("Perché?", "Why?")}
    </button>
  );
}

/** What a line adds without a range, said to be a first estimate when it is one: `+87s`, `circa +9g` / `about +9g`. */
function profitWords(l: PlanLineInfo): string {
  if (Fmt.hasBand(l.outcome)) return Fmt.compactCoins(l.outcome.p50, true);
  return Lf("circa {band}", "about {band}", { band: Fmt.compactCoins(l.outcome.mean, true) });
}

/**
 * "What to do today" (simple): the day's gain without its range, then the
 * plan's lines as plain cards, the best first: five, the rest behind "Show
 * all". Each card answers the advice, its cost, the profit it should bring
 * and when it sells, then how far to trust it and how fresh the data are;
 * a line to check says so and why; "Why?" opens the explanation.
 */
function SimplePlanPanel(p: { plan: TodayPlanInfo | null; loaded: boolean; reload: () => void; gold: GoldTodayInfo | null; quotes: number | null | undefined }) {
  const t = p.plan;
  const [all, setAll] = useKept("all", false);
  let body;
  // An empty plan waits for the prices' count before it says why it is empty.
  if (t && (t.lines.length > 0 || p.quotes !== undefined)) {
    const empty = t.lines.length === 0;
    const missing = empty && dataMissing(t, p.quotes);
    const value = Fmt.median(t.outcome, t.outcome.mean);
    const meta = [t.character ? Lf("per {character}", "for {character}", { character: t.character }) : null, empty ? null : pace(t)].filter((x): x is string => !!x).join(" · ");
    const sorted = [...t.lines].sort((a, b) => lineValue(b) - lineValue(a));
    const shown = all ? sorted : sorted.slice(0, FOLD);
    body = (
      <div class="dx-plan">
        <div class="dx-plan-head">
          <div class="dx-plan-number">
            {!missing && <div class="caption dx-figure-label">{L("Guadagno previsto oggi", "Expected gain today")}</div>}
            <div class="dx-headline selectable">{missing ? L("Ancora nessun piano", "No plan yet") : empty ? t.headline : Fmt.aboutAmount(value)}</div>
            {meta && <div class="caption">{meta}</div>}
          </div>
          {p.gold && (
            <Figure
              title={L("Già guadagnati oggi", "Already made today")}
              value={<Money copper={p.gold.change} signed />}
              hint={L("Quanto è cambiato l'oro di tutti i tuoi personaggi da mezzanotte.", "How much the gold of all your characters changed since midnight.")}
            />
          )}
        </div>
        {empty ? (
          <div class="dx-plan-empty">
            <span class="dx-callout">{emptyPlanText(t, p.quotes)}</span>
            {p.quotes === 0 && (
              <button class="btn" onClick={refreshNow}>
                {L("Aggiorna", "Refresh")}
              </button>
            )}
          </div>
        ) : (
          <div class="td-cards">
            {shown.map((l, i) => (
              <PlanCard key={`${l.key}:${i}`} l={l} />
            ))}
            {sorted.length > FOLD && (
              <button type="button" class="dx-plan-fold" aria-expanded={all} onClick={() => setAll(!all)}>
                {all ? L("Mostra meno", "Show fewer") : Lf("Mostra tutte ({sorted})", "Show all ({sorted})", { sorted: sorted.length })}
              </button>
            )}
          </div>
        )}
        {t.concentration && (
          <div class="dx-concentration">
            <TriangleExclamationPoint size={14} />
            <span>{t.concentration}</span>
          </div>
        )}
      </div>
    );
  } else if (!t && p.loaded) {
    body = <EmptyLine text={L("Questo elenco non si è caricato.", "This list did not load.")} action={{ title: L("Riprova", "Try again"), run: p.reload }} />;
  } else {
    body = <Spinner />;
  }
  return (
    <Panel
      class="dx-today-plan"
      title={L("Cosa fare oggi", "What to do today")}
      help={simpleHelp()}
      helpLabel={L("Come leggere le schede", "How to read the cards")}
      trailing={<GoldLink onClick={() => store.openProduction("planner")}>{L("Apri il piano", "Open the plan")}</GoldLink>}
    >
      {body}
    </Panel>
  );
}

/** What the simple cards say, behind the panel's "?". */
function simpleHelp(): string[] {
  return [
    L(
      "Ogni scheda è una riga del piano di oggi: il consiglio, quanto oro impegna, il profitto stimato (netto, dopo il taglio della casa d'aste) e in quanto tempo si vende. «circa» vuol dire una stima iniziale, ancora senza fascia.",
      "Each card is a line of today's plan: the advice, the gold it ties up, the estimated profit (net, after the auction house cut) and how long it takes to sell. «about» means a first estimate, with no range yet.",
    ),
    L(
      "Affidabilità: Alta quando la fascia è misurata sui prezzi di questa casa su almeno 30 casi, perde al massimo 1 volta su 10 e i giorni per vendere sono noti; Bassa con un segnale da controllare, una stima che qui non si può fare o una fascia che perde 3 volte su 10 o più; Media il resto (una stima iniziale, pochi casi, giorni sconosciuti).",
      "Reliability: High when the range is measured on this house's prices on 30 cases or more, loses at most 1 time in 10 and the days to sell are known; Low with a sign to check, an estimate that cannot be made here or a range that loses 3 times in 10 or more; Medium the rest (a first estimate, few cases, days unknown).",
    ),
    L("Ogni cifra, la fascia e il resto: Dettaglio › Avanzato, in alto.", "Every figure, the range and the rest: Detail › Advanced, at the top."),
  ];
}

/**
 * A card of the simple page: the item (a click opens its page), the four
 * answers, how far to trust it (a line to check says what to check); the
 * explanation behind "Why?". How fresh the data are is at the page's top.
 */
function PlanCard(p: { l: PlanLineInfo }) {
  const l = p.l;
  const [why, setWhy] = useState(false);
  const Icon = kindIcon(l.kind);
  const trust = trustWord(l.reliability);
  const inert = l.item_id === 0;
  const cost = l.gold > 0 ? Fmt.coins(l.gold) : l.kind === "sell" ? L("niente: la merce è già tua", "nothing: the goods are yours") : L("niente: i materiali li hai già", "nothing: you have the materials");
  const when = l.sell_when ? l.sell_when.charAt(0).toUpperCase() + l.sell_when.slice(1) : L("Sconosciuto", "Unknown");
  const answers: { label: string; value: ComponentChildren; title?: string }[] = [
    { label: L("Consiglio", "Advice"), value: l.advice },
    { label: L("Costo", "Cost"), value: cost },
    {
      label: L("Profitto stimato", "Estimated profit"),
      value: (
        <span class="num" style={{ color: Fmt.signedColor(lineValue(l)) }}>
          {profitWords(l)}
          {l.kind === "sell" && <span class="caption td-card-note">{L("sul mercante", "over a merchant")}</span>}
        </span>
      ),
      title: l.kind === "sell" ? L("Quello che la vendita aggiunge al prezzo del mercante.", "What the sale adds over a merchant's price.") : undefined,
    },
    { label: L("Tempo di vendita", "Selling time"), value: when, title: l.sell_text ?? undefined },
  ];
  return (
    <div class={`td-card ${l.doubt.length > 0 ? "doubt" : ""}`}>
      <div class="td-card-head">
        <span class="dx-plan-icon" aria-hidden="true">
          <Icon size={14} />
        </span>
        <button type="button" class={`btn link td-card-name dx-1line ${inert ? "inert" : ""}`} disabled={inert} onClick={() => openLine(l)}>
          {l.name}
        </button>
        <PurposeChip kind={l.kind} />
        {l.doubt.length > 0 && <Chip text={L("da controllare", "to check")} color="var(--caution)" />}
        <span class="grow" />
        <WhyButton open={why} onToggle={() => setWhy(!why)} />
      </div>
      <div class="td-card-grid">
        {answers.map((a) => (
          <div key={a.label} class="td-q" title={a.title}>
            <div class="caption td-q-label">{a.label}</div>
            <div class="td-q-value">{a.value}</div>
          </div>
        ))}
      </div>
      <div class={`caption td-card-foot ${l.doubt_text ? "doubt" : ""}`}>
        {l.doubt_text && <TriangleExclamationPoint size={13} />}
        <span title={l.reliability_text}>
          <span class="td-trust">
            {L("Affidabilità: ", "Reliability: ")}
            <span class="dx-semibold" style={{ color: trust.color }}>
              {trust.text}
            </span>
          </span>
          {" — "}
          {l.doubt_text ?? l.reliability_text}
        </span>
      </div>
      {l.held_text && <div class="caption selectable">{l.held_text}</div>}
      {why && <WhyPanel l={l} />}
    </div>
  );
}

// ----------------------------------------------------------- today's plan

/** The kinds of a line, in the order the plan lists them. */
const KINDS = ["cooldown", "craft", "flip", "resale", "disenchant", "carry", "sell"];

/** The symbol of each kind of line. */
function kindIcon(kind: string): LucideIcon {
  switch (kind) {
    case "craft":
      return Hammer;
    case "cooldown":
      return Hourglass;
    case "flip":
      return Repeat2;
    case "resale":
      return StoreIcon;
    case "disenchant":
      return Sparkles;
    case "carry":
      return ArrowLeftRight;
    default:
      return Tag;
  }
}

function kindName(kind: string): string {
  switch (kind) {
    case "craft":
      return L("Creazioni", "Crafts");
    case "cooldown":
      return L("Cooldown pronti", "Cooldowns ready");
    case "flip":
      return L("Compra e rivendi", "Buy and resell");
    case "resale":
      return L("Dal mercante all'asta", "Merchant to auction");
    case "disenchant":
      return L("Da disincantare", "To disenchant");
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
    return Lf("circa {g} g l'ora", "about {g}g an hour", { g });
  }
  return t.counts_text;
}

/** What is in the number, and what more gold or time would bring: the block's "?". */
function planHelp(t: TodayPlanInfo | null): string[] {
  const out = [
    L(
      "Guadagno previsto oggi, netto: dopo il taglio della casa d'aste e i depositi delle aste che scadono. Creazioni, cooldown pronti, occasioni, scambi tra case e vendite dalle scorte insieme; una vendita dalle scorte conta quello che aggiunge al prezzo del mercante. La scorta per il reset è a parte e non si somma.",
      "Today's expected gain, net: after the auction house cut and the deposits of listings that expire. Crafts, ready cooldowns, bargains, trades between houses and sales from stock together; a sale from stock counts what it adds over a merchant's price. The stock for the reset is apart and not added.",
    ),
    L(
      "Sotto ogni riga, per ogni tipo allo stesso modo: il capitale che impegna, i minuti (misurati sulle tue sessioni; prima, una stima con ~; o perché non ci sono: il viaggio, il mercante), in quanti giorni rientra l'oro (le stesse regole delle tue scorte), quante volte su 10 perde e su che cosa si basa; e, se l'hai già fatta, com'è andata l'ultima volta. Quando stringe il tempo misurato, ciò che non ha minuti resta fuori.",
      "Under each line, the same way for every kind: the gold it ties up, the minutes (measured on your sessions; before that, an estimate marked ~; or why there are none: the trip, the merchant), in how many days the gold is back (the same rule as your stock), how many times in 10 it loses and what it rests on; and, if you did it before, how it went last time. When measured time is short, what has no minutes is left out.",
    ),
    L(
      "Sulla seconda riga: l'affidabilità, la fascia, la resa sull'oro impegnato, le vendite al giorno e le unità in vendita in questa casa, quante volte su 10 un'asta di 24 ore le vende tutte; «sconosciuto» quando i dati non lo dicono (il perché passandoci sopra). «Perché?» apre la spiegazione.",
      "On the second row: the reliability, the range, the return on the gold tied up, the sales a day and the units on sale at this house, how many times in 10 a 24-hour listing sells them all; «unknown» when the data do not say it (why on hover). «Why?» opens the explanation.",
    ),
  ];
  if (!t) return out;
  if (Fmt.hasBand(t.outcome)) out.push(L("La fascia contiene otto casi su dieci, misurata sui prezzi di questa casa.", "The range holds eight cases in ten, measured on this house's prices."));
  if (t.gold_worth !== null) out.push(Lf("100 g in più oggi renderebbero circa {gold_worth}.", "100g more would bring about {gold_worth} today.", { gold_worth: Fmt.rangeCoins(t.gold_worth) }));
  if (t.hour_worth !== null) out.push(Lf("Un'ora in più renderebbe circa {hour_worth}.", "An hour more would bring about {hour_worth}.", { hour_worth: Fmt.rangeCoins(t.hour_worth) }));
  out.push(Lf("Il piano spende {gold} dei {cash} che puoi spendere.", "The plan spends {gold} of the {cash} you can spend.", { gold: Fmt.coins(t.gold), cash: Fmt.coins(t.cash) }));
  if (t.kept_previous) out.push(L("Il piano è quello di prima: il nuovo non valeva il cambio.", "The plan is the one from before: the new one was not worth the change."));
  out.push(Fmt.GLOSSARY.fascia(), Fmt.GLOSSARY.taglio());
  return out;
}

/** Prices or the character missing: the plan cannot be made yet (not "nothing to do"). */
function dataMissing(t: TodayPlanInfo, quotes: number | null | undefined): boolean {
  return quotes === 0 || !t.character;
}

/** The sentence an empty plan shows: what is missing and where to go, else that nothing earns enough today. */
function emptyPlanText(t: TodayPlanInfo, quotes: number | null | undefined): string {
  const why = t.evidence_text ? t.evidence_text.charAt(0).toUpperCase() + t.evidence_text.slice(1) + "." : "";
  if (!dataMissing(t, quotes)) return `${why} ${L("Guarda le occasioni e le tue scorte qui sotto.", "Look at the bargains and your stock below.")}`.trim();
  return why;
}

/** Today's plan: one labelled number with its range, then every line by kind, what was left out. */
function PlanPanel(p: { plan: TodayPlanInfo | null; loaded: boolean; reload: () => void; gold: GoldTodayInfo | null; quotes: number | null | undefined }) {
  const t = p.plan;
  const [leftOut, setLeftOut] = useKept("left_out", false);
  let body;
  // An empty plan waits for the prices' count before it says why it is empty.
  if (t && (t.lines.length > 0 || p.quotes !== undefined)) {
    const empty = t.lines.length === 0;
    const missing = empty && dataMissing(t, p.quotes);
    const meta = [t.character ? Lf("per {character}", "for {character}", { character: t.character }) : null, empty ? null : pace(t)].filter((x): x is string => !!x).join(" · ");
    body = (
      <div class="dx-plan">
        <div class="dx-plan-head">
          <div class="dx-plan-number">
            {!missing && <div class="caption dx-figure-label">{L("Guadagno previsto oggi", "Expected gain today")}</div>}
            <div class="dx-headline selectable">{missing ? L("Ancora nessun piano", "No plan yet") : t.headline}</div>
            {!empty && <div class="caption">{t.evidence_text}</div>}
            {meta && <div class="caption">{meta}</div>}
          </div>
          {p.gold && (
            <Figure
              title={L("Già guadagnati oggi", "Already made today")}
              value={<Money copper={p.gold.change} signed />}
              hint={L("Quanto è cambiato l'oro di tutti i tuoi personaggi da mezzanotte.", "How much the gold of all your characters changed since midnight.")}
            />
          )}
        </div>
        {empty ? (
          <div class="dx-plan-empty">
            <span class="dx-callout">{emptyPlanText(t, p.quotes)}</span>
            {p.quotes === 0 && (
              <button class="btn" onClick={refreshNow}>
                {L("Aggiorna", "Refresh")}
              </button>
            )}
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
            <a {...link(() => store.openSettings("strategia"))}>{L("Impostazioni › Strategia", "Settings › Strategy")}</a>
          </div>
        )}
        {t.left_out.length > 0 && (
          <div class="dx-plan-left">
            <Disclosure title={Lf("Lasciati fuori ({left_out})", "Left out ({left_out})", { left_out: t.left_out.length })} open={leftOut} onToggle={setLeftOut}>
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
  } else if (!t && p.loaded) {
    body = <EmptyLine text={L("Questo elenco non si è caricato.", "This list did not load.")} action={{ title: L("Riprova", "Try again"), run: p.reload }} />;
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
        <span>
          {kindName(p.kind)}
          {/* A sale from stock counts what it adds over a merchant's price: said once, on the group. */}
          {p.kind === "sell" && <span class="dx-plan-kind-note">{L("in più rispetto al mercante", "over a merchant's price")}</span>}
        </span>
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
          {open ? L("Mostra meno", "Show fewer") : Lf("+ altri {count} · {about_amount}", "+ {count} more · {about_amount}", { count: rest.length, about_amount: Fmt.aboutAmount(restTotal) })}
        </button>
      )}
    </div>
  );
}

/** A plan line's own page: a craft its recipe in Professions › Plan, anything else its item. */
function openLine(l: { kind: string; item_id: number; spell_id: number; name: string }) {
  if ((l.kind === "craft" || l.kind === "cooldown") && l.spell_id > 0) store.openRecipe(l.spell_id);
  else if (l.item_id > 0) store.openItem(l.item_id, l.name);
}

/** A purchase from a merchant to sell at auction, or at auction to disenchant, is a bargain too; a cooldown's craft is a craft. */
function purposeOf(kind: string) {
  return Fmt.purpose(kind === "resale" || kind === "disenchant" ? "flip" : kind === "cooldown" ? "craft" : kind);
}

/** What a line is for, as its coloured tag (the addon's words). */
function PurposeChip(p: { kind: string }) {
  const tag = purposeOf(p.kind);
  return <Chip text={tag.text} color={tag.color} title={tag.title} />;
}

/**
 * Days to cash in words, as the Professions page's chip says the same batch's days
 * (`in giornata`, `oltre 1 giorno`, `~2 giorni`); unknown, said so.
 */
function cashWords(days: number | null): string {
  return Fmt.sellDaysChip(days)?.text ?? L("sconosciuto", "unknown");
}

/** The chance of a loss, with the band; without one, said so. */
function lossWords(o: OutcomeInfo): string {
  if (!Fmt.hasBand(o) || o.loss_tenths === null) return L("senza fascia", "no range");
  const n = o.loss_tenths;
  if (n <= 0) return L("meno di 1 volta su 10", "less than once in 10");
  if (n >= 10) return L("più di 9 volte su 10", "more than 9 times in 10");
  return n === 1 ? L("1 volta su 10", "1 time in 10") : Lf("{n} volte su 10", "{n} times in 10", { n });
}

/**
 * The figures every line carries, the same way whatever its kind: the gold
 * it ties up, its minutes (or why they are not measured), the days until
 * its gold is back, how often it loses, what the figures rest on; a
 * cooldown's worth a day. One number each, with its label; the sentence
 * behind each on hover.
 */
function lineFigures(l: PlanLineInfo): { label: string; value: string; title?: string }[] {
  // The addon's minutes until the player's are measured: "~", the words on hover.
  const minutes =
    l.minutes !== null && Number.isFinite(l.minutes)
      ? `${l.minutes_why !== null ? "~" : ""}${Fmt.int(Math.max(1, Math.round(l.minutes)))}`
      : L("non misurati", "not measured");
  const out: { label: string; value: string; title?: string }[] = [
    { label: L("Capitale", "Capital"), value: Fmt.coins(l.gold), title: l.kind === "sell" ? L("Merce già tua: nessun oro da spendere.", "Goods already yours: no gold to spend.") : undefined },
    { label: L("Minuti", "Minutes"), value: minutes, title: l.minutes_why ?? undefined },
    { label: L("Incasso", "Cash back"), value: cashWords(l.sell_days), title: l.sell_text ?? undefined },
    { label: L("Perde", "Loses"), value: lossWords(l.outcome) },
    { label: L("Prova", "Evidence"), value: l.evidence_text },
  ];
  if (l.per_day !== null) out.splice(1, 0, { label: L("Al giorno", "A day"), value: Fmt.coins(l.per_day), title: l.why });
  return out;
}

/**
 * The figures an experienced player asks for (advanced), when the engine
 * has them: how far to trust it, the range, the return on the gold tied
 * up, the sales a day and the units on sale here, the chance a day's
 * listing sells it out. Unknown is said so, why on hover; never a figure
 * made up.
 */
function advancedFigures(l: PlanLineInfo): { label: string; value: string; title?: string; color?: string }[] {
  const unknown = L("sconosciuto", "unknown");
  const band = Fmt.hasBand(l.outcome);
  const trust = trustWord(l.reliability);
  const roi =
    l.roi === null
      ? L("n.d.", "n/a")
      : band
        ? Fmt.ratio(l.roi)
        : // A first estimate: to the nearest ten, said to be one.
          `~${Fmt.int(Math.round(l.roi * 10) * 10)}%`;
  return [
    { label: L("Affidabilità", "Reliability"), value: trust.text, title: l.reliability_text, color: trust.color },
    {
      label: L("Fascia", "Range"),
      value: band ? `${Fmt.rangeCoins(l.outcome.p10!, true)} – ${Fmt.rangeCoins(l.outcome.p90!, true)}` : L("senza fascia", "no range"),
      title: band ? L("Otto casi su dieci cadono qui (P10–P90).", "Eight cases in ten fall here (P10–P90).") : l.evidence_text,
    },
    { label: L("Resa", "ROI"), value: roi, title: l.roi_why ?? L("Profitto stimato sull'oro impegnato.", "Estimated profit over the gold tied up.") },
    { label: L("Vendite/g", "Sales/day"), value: l.sold_per_day !== null ? Fmt.sales(l.sold_per_day) : unknown, title: l.sold_per_day_why ?? L("Unità vendute al giorno in questa casa.", "Units sold a day at this house.") },
    { label: L("In vendita", "On sale"), value: l.on_sale !== null ? Fmt.int(l.on_sale) : unknown, title: l.on_sale_why ?? L("Unità in vendita adesso in questa casa.", "Units on sale now at this house.") },
    {
      label: L("Vende in 24 h", "Sells in 24 h"),
      value: l.sell_24h !== null ? Lf("{n} su 10", "{n} in 10", { n: Math.round(l.sell_24h * 10) }) : unknown,
      title: l.sell_24h_why ?? L("Quante volte su 10 un'asta di 24 ore le vende tutte.", "How many times in 10 a 24-hour listing sells them all."),
    },
  ];
}

/**
 * A line of the plan: on one row its symbol and `12× name`, what it is for,
 * the tags of why it has that quantity (a sale's length and speed, the
 * limit that cut it), the median and its band as a bar; under it the
 * figures every line carries ([`lineFigures`]); the band in words and the
 * whole reason in its tooltip. A click opens the recipe in the plan (a
 * craft, a cooldown) or the item.
 */
function PlanLine(p: { l: PlanLineInfo; scale: RangeScale | null }) {
  const l = p.l;
  const tip = useTip<HTMLButtonElement>();
  const [why, setWhy] = useState(false);
  const Icon = kindIcon(l.kind);
  const name = `${Fmt.int(l.quantity)}× ${l.name}`;
  const speed = Fmt.speedChip(l.speed);
  const limit = l.kind === "cooldown" ? null : Fmt.limitChip(l.stop, l.limit);
  const inert = l.item_id === 0;
  // A sale's reason is its length and speed, already on the chips.
  const chipsSayWhy = l.kind === "sell" && l.stop === "whole";
  const over = l.kind === "sell" ? L("In più rispetto al mercante.", "Over a merchant's price.") : null;
  return (
    <div class="dx-plan-entry">
      <button type="button" class={`dx-line dx-plan-line ${inert ? "inert" : ""}`} aria-disabled={inert} onClick={() => !inert && openLine(l)} {...tip.anchor}>
        <span class="dx-plan-icon" aria-hidden="true">
          <Icon size={14} />
        </span>
        <span class="dx-plan-name dx-1line">{name}</span>
        <span class="dx-plan-tags">
          <PurposeChip kind={l.kind} />
          {l.outlet === "disenchant" && <Chip text={L("da disincantare", "to disenchant")} color="var(--secondary)" />}
          {l.duration_hours !== null && <Chip text={`${l.duration_hours} h`} color="var(--secondary)" />}
          {speed && <Chip text={speed} color={Fmt.sellSpeedColor(l.speed)} />}
          {limit && <Chip text={limit.text} color={limit.color} />}
          {l.doubt.length > 0 && <Chip text={L("da controllare", "to check")} color="var(--caution)" />}
        </span>
        <OutcomeFigure o={l.outcome} fallback={l.outcome.mean} loss scale={p.scale} tip={false} />
        {tip.pop(<TipLines title={name} lines={[over, ...Fmt.outcomeTip(l.outcome, l.outcome.mean)]} note={[l.doubt_text ? Lf("Da controllare: {doubt_text}.", "To check: {doubt_text}.", { doubt_text: l.doubt_text }) : null, chipsSayWhy ? null : l.why || null, l.sell_text]} />)}
      </button>
      <div class="dx-plan-figures caption">
        {lineFigures(l).map((f) => (
          <span key={f.label} class="dx-plan-figure" title={f.title}>
            <span class="dx-plan-figure-label">{f.label}</span> <span class="selectable">{f.value}</span>
          </span>
        ))}
      </div>
      <div class="dx-plan-figures caption td-adv-figures">
        {advancedFigures(l).map((f) => (
          <span key={f.label} class="dx-plan-figure" title={f.title}>
            <span class="dx-plan-figure-label">{f.label}</span>{" "}
            <span class="selectable" style={f.color ? { color: f.color } : undefined}>
              {f.value}
            </span>
          </span>
        ))}
        <WhyButton open={why} onToggle={() => setWhy(!why)} />
      </div>
      {l.held_text && <div class="caption dx-plan-last selectable">{l.held_text}</div>}
      {l.essence_note && <div class="caption dx-plan-last selectable">{l.essence_note}</div>}
      {l.last_time && <div class="caption dx-plan-last selectable">{l.last_time}</div>}
      {why && (
        <div class="td-why-wrap">
          <WhyPanel l={l} />
        </div>
      )}
    </div>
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
  const range = Lf("fascia a {days} giorni", "{days}-day range", { days });
  switch (state) {
    case "passed":
      return { text: range, color: "var(--secondary)" };
    case "failed":
      return { text: Lf("{range}: non passa", "{range}: fails its test", { range }), color: "var(--caution)" };
    case "not_measured":
      return { text: Lf("{range}: non misurata", "{range}: not measured", { range }), color: "var(--secondary)" };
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
    <Panel class="dx-reset" title={`${L("Scorta per il reset", "Stock for the reset")} · ${r.when_short}`} help={resetHelp(r)} helpLabel={L("Come si calcola", "How it is worked out")}>
      <div class="dx-plan">
        <div class="dx-plan-number">
          <div class="caption dx-figure-label" title={Fmt.GLOSSARY.reset()}>
            {L("Scorta per il reset (a parte, non si somma al guadagno di oggi)", "Stock for the reset (apart, not added to today's gain)")}
          </div>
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
    <button type="button" class={`dx-line dx-plan-line ${inert ? "inert" : ""}`} aria-disabled={inert} onClick={() => !inert && store.openItem(l.item_id, l.name)} {...tip.anchor}>
      <span class="dx-plan-icon" aria-hidden="true">
        <Icon size={14} />
      </span>
      <span class="dx-plan-name dx-1line">{l.name}</span>
      <span class="dx-reset-qty num">
        {craft ? Lf("da fare {left}", "to make {left}", { left: Fmt.int(l.left) }) : Lf("da vendere {units}", "to sell {units}", { units: Fmt.int(l.units) })}
        {craft && l.in_today > 0 && <span class="dx-reset-today">{Lf("+{in_today} oggi", "+{in_today} today", { in_today: Fmt.int(l.in_today) })}</span>}
      </span>
      <span class="dx-plan-tags">
        <PurposeChip kind="reset" />
        {l.lots > 0 && <Chip text={`${Fmt.int(l.lots)} × ${Fmt.int(l.lot_size)}`} color="var(--secondary)" title={Lf("{lots} lotti da {lot_size}. ", "{lots} batches of {lot_size}. ", { lots: Fmt.int(l.lots), lot_size: Fmt.int(l.lot_size) }) + Fmt.GLOSSARY.lotto()} />}
        {l.duration_hours !== null && <Chip text={`${l.duration_hours} h`} color="var(--secondary)" />}
        {l.best_weekday !== null && <Chip text={l.best_weekday} />}
      </span>
      <OutcomeFigure o={l.outcome} fallback={l.outcome.mean} loss scale={p.scale} tip={false} point={!Fmt.hasBand(l.outcome)} bar={!store.simple()} />
      {tip.pop(<TipLines title={l.name} lines={Fmt.outcomeTip(l.outcome, l.outcome.mean)} note={[l.why, l.risk_text]} />)}
    </button>
  );
}

// ------------------------------------------------------------ next move

/** What a line asks to do, in one imperative sentence (the engine's words, `next_text`, for the line it ranks first). */
function moveWhat(l: PlanLineInfo): string {
  const n = `${Fmt.int(l.quantity)}× ${l.name}`;
  switch (l.kind) {
    case "craft":
      return l.gold > 0 ? Lf("Compra i materiali e crea {n}", "Buy the materials and craft {n}", { n }) : Lf("Crea {n}", "Craft {n}", { n });
    case "cooldown":
      return l.gold > 0 ? Lf("Compra i materiali e crea {n} (cooldown pronto)", "Buy the materials and craft {n} (cooldown ready)", { n }) : Lf("Crea {n} (cooldown pronto)", "Craft {n} (cooldown ready)", { n });
    case "flip":
      return Lf("Compra {n} e rimettili all'asta", "Buy {n} and post them again", { n });
    case "resale":
      return Lf("Compra {n} dal mercante e rivendili all'asta", "Buy {n} from the merchant and sell them at auction", { n });
    case "disenchant":
      return Lf("Compra {n} all'asta e disincantali", "Buy {n} at auction and disenchant them", { n });
    case "carry":
      return Lf("Compra {n} e rivendili nell'altra casa d'aste", "Buy {n} and sell them at the other auction house", { n });
    default:
      return Lf("Vendi {n}", "Sell {n}", { n });
  }
}

/** Where in the game a line is done: the game's own windows, as the addon marks them. */
function moveWhere(l: PlanLineInfo): string {
  const strip = L("casa d'aste, riga «Da comprare» sopra la ricerca (quantità già scritta)", "auction house, «To buy» row over the search (quantity written)");
  switch (l.kind) {
    case "craft":
    case "cooldown": {
      const place =
        l.gold > 0
          ? `${strip}; ${L("poi la finestra della professione, quantità già scritta", "then the profession window, quantity written")}`
          : L("finestra della professione: la ricetta è segnata in oro, la quantità già scritta", "the profession window: the recipe is marked in gold, the quantity written");
      return l.outlet === "disenchant" ? `${place}; ${L("poi Disincanta dalle borse e metti all'asta polveri, essenze e frammenti", "then Disenchant from the bags and post the dust, essences and shards")}` : place;
    }
    case "flip":
      return `${strip}; ${L("poi rimettili all'asta col prezzo già scritto", "then post them again, price written")}`;
    case "resale":
      return L("il mercante (Commercio › Occasioni › Dal mercante all'asta); poi la casa d'aste, prezzo già scritto", "the merchant (Trade › Bargains › Merchant to auction); then the auction house, price written");
    case "disenchant":
      return `${strip}; ${L("poi Disincanta dalle borse e metti all'asta polveri, essenze e frammenti", "then Disenchant from the bags and post the dust, essences and shards")}`;
    case "carry":
      return `${strip}; ${L("poi l'altra casa d'aste (Mercato › Tra mercati)", "then the other auction house (Market › Cross-market)")}`;
    default:
      return L("casa d'aste: angolo d'oro nelle borse, clic destro, prezzo già scritto", "auction house: gold corner in the bags, right-click, price written");
  }
}

/** The setup step still to do (`setupNeed`), as the next move: what, why, where, its button. */
function setupMove(need: SetupNeed): { what: string; why: string; where: string; button: { title: string; run: () => void } } {
  if (need === "prices") {
    return {
      what: L("Scarica i prezzi del mercato", "Download the market prices"),
      why: L("Senza prezzi il piano non sa cosa rende.", "Without prices the plan cannot tell what pays."),
      where: L("qui nell'app: Aggiorna (Ctrl+R)", "here in the app: Refresh (Ctrl+R)"),
      button: { title: L("Aggiorna", "Refresh"), run: refreshNow },
    };
  }
  // Nothing to install: the folder is only to be found again.
  if (need === "folder") {
    return {
      what: L("Ritrova la cartella del gioco", "Find the game's folder"),
      why: L("Non è più dov'era: finché manca, oro e borse restano quelli dell'ultima lettura.", "It is no longer where it was: until it is back, gold and bags stay those of the last read."),
      where: L("collega il disco del gioco, o scegli di nuovo la cartella qui nell'app", "connect the game's disk, or choose the folder again here in the app"),
      button: { title: L("Scegli la cartella…", "Choose the folder…"), run: () => void act(() => call("app.choose_game_folder")) },
    };
  }
  // An old addon the app could not replace by itself is updated, not installed.
  if (need === "update") {
    return {
      what: L("Aggiorna l'addon", "Update the addon"),
      why: store.app?.addon_status === "outdated" ? L("Quello nel gioco è più vecchio di quello dell'app.", "The one in the game is older than the app's.") : L("Manca il catalogo del mondo: aggiorna l'addon.", "The world catalogue is missing: update the addon."),
      where: L("qui nell'app", "here in the app"),
      button: { title: L("Aggiorna", "Update"), run: () => void act(connectGame) },
    };
  }
  return {
    what: L("Installa l'addon", "Install the addon"),
    why: L("L'addon legge oro, borse, banca e ricette dei tuoi personaggi.", "The addon reads your characters' gold, bags, bank and recipes."),
    where: L("qui nell'app; poi in gioco attivalo in AddOns nella schermata dei personaggi", "here in the app; then enable it under AddOns on the character screen"),
    button: { title: L("Installa", "Install"), run: () => void act(connectGame) },
  };
}

/** The time choice: how much of the player's usual session today's plan may take. */
function TimeChoice(p: { plan: TodayPlanInfo | null }) {
  const settings = store.settings();
  if (!settings) return null;
  const limit = p.plan?.time_limit ?? null;
  return (
    <div class="dx-time">
      <div class="caption dx-figure-label">{L("Quanto tempo hai oggi?", "How much time do you have today?")}</div>
      <Segmented
        title={L("Quanto tempo hai oggi?", "How much time do you have today?")}
        value={settings.time_choice}
        options={[
          { value: "short", label: L("Ho poco tempo", "Little time") },
          { value: "usual", label: L("Il solito", "The usual") },
          { value: "long", label: L("Tanto tempo", "Plenty of time") },
        ]}
        onChange={(time_choice) => {
          if (settings.time_choice !== time_choice) void store.saveSettings({ time_choice });
        }}
      />
      <div class="caption">
        {limit === null
          ? null
          : p.plan!.time_measured
            ? Lf("Circa {limit} minuti, misurati sulle tue sessioni.", "About {limit} minutes, measured on your sessions.", { limit: Fmt.int(Math.round(limit)) })
            : Lf("Circa {limit} minuti: una stima, finché l'addon non ha misurato una settimana di gioco.", "About {limit} minutes: an estimate until the addon has measured a week of play.", { limit: Fmt.int(Math.round(limit)) })}
      </div>
    </div>
  );
}

/**
 * The next move, at the top of the page: one action (the setup step still
 * to do, else the plan's line that earns most), why, the gold, where in the
 * game; the time the player has today beside it.
 */
function NextMovePanel(p: { plan: TodayPlanInfo | null; need: SetupNeed | null; reload: () => void }) {
  const { app } = useStore();
  const [why, setWhy] = useState(false);
  if (!app) return null;
  const t = p.plan;
  const setup = p.need ? setupMove(p.need) : null;
  // The engine's next step (the one the game's guide shows first). When
  // every line carries a sign of doubt, or the player skipped the others,
  // there is none: the card says which (`next_why`), and the plan below
  // stays as it is.
  const top = t && t.next !== null ? (t.lines[t.next] ?? null) : null;
  const what = top && t && t.next_text ? t.next_text : top ? moveWhat(top) : "";
  const none = !setup && !top && t && t.lines.length > 0;
  // (With nothing left to do, what is never offered can still be allowed again.)
  const excluded = !setup && !top && !none && t && t.excluded.length > 0;
  if (!setup && !top && !none && !excluded) return null;
  let body: ComponentChildren;
  if (setup) {
    body = (
      <div class="dx-move-main">
        <div class="dx-move-what">{setup.what}</div>
        <div class="dx-callout">{setup.why}</div>
        <div class="caption">
          <span class="dx-move-where">{L("Dove: ", "Where: ")}</span>
          {setup.where}
        </div>
        <div>
          <button class="btn primary" onClick={setup.button.run}>
            {setup.button.title}
          </button>
        </div>
      </div>
    );
  } else if (none) {
    body = (
      <div class="dx-move-main">
        <div class="dx-move-what">{t.lines.every((l) => l.doubt.length > 0) ? L("Oggi nessuna mossa senza dubbi", "No move without doubts today") : L("Nessun'altra mossa per oggi", "No other move for today")}</div>
        <div class="dx-callout">{t.next_why}</div>
      </div>
    );
  } else if (excluded) {
    body = (
      <div class="dx-move-main">
        <div class="dx-move-what">{L("Nessuna mossa adesso", "No move right now")}</div>
      </div>
    );
  } else if (top && t) {
    const value = lineValue(top);
    body = (
      <div class="dx-move-main">
        <div class="row dx-move-head">
          <button type="button" class="btn link dx-move-what" onClick={() => openLine(top)}>
            {what}
          </button>
          <PurposeChip kind={top.kind} />
        </div>
        {t.next_why && <div class="dx-callout">{t.next_why}</div>}
        {top.held_text && !top.held_by && <div class="caption dx-move-facts">{top.held_text}</div>}
        {t.next_facts && <div class="caption dx-move-facts">{t.next_facts}</div>}
        {top.essence_note && <div class="caption dx-move-facts">{top.essence_note}</div>}
        {top.last_time && <div class="caption dx-move-facts">{top.last_time}</div>}
        <div class="dx-move-gold">
          <span class="caption">{top.kind === "sell" ? L("In più rispetto al mercante: ", "Over a merchant's price: ") : L("Guadagno previsto: ", "Expected gain: ")}</span>
          <span class="num" style={{ color: Fmt.signedColor(value), fontWeight: 600 }}>
            {Fmt.aboutAmount(value, true)}
          </span>
        </div>
        <div class="caption">
          <span class="dx-move-where">{L("Dove: ", "Where: ")}</span>
          {moveWhere(top)}
        </div>
        <div class="row dx-move-actions">
          <button type="button" class="btn" onClick={async () => (await act(() => engine.skipMove(top.key))) && p.reload()}>
            {L("Salta per oggi", "Skip for today")}
          </button>
          {top.item_id > 0 && (
            <button type="button" class="btn" onClick={async () => (await act(() => engine.setItemExcluded(top.item_id, true))) && p.reload()}>
              {L("Mai questo oggetto", "Never this item")}
            </button>
          )}
          <WhyButton open={why} onToggle={() => setWhy(!why)} />
        </div>
        {why && <WhyPanel l={top} />}
      </div>
    );
  }
  return (
    <Panel class="dx-move" title={L("Prossima mossa", "Next move")} help={howInGame()} helpLabel={howInGameLabel()}>
      <div class="dx-move-body">
        {body}
        {!setup && <TimeChoice plan={t} />}
      </div>
      {t && t.excluded.length > 0 && (
        <div class="caption dx-move-excluded">
          {L("Mai proposti: ", "Never offered: ")}
          {t.excluded.map((x, i) => (
            <span key={x.item_id}>
              {i > 0 && " · "}
              {x.name}{" "}
              <button type="button" class="btn link" onClick={async () => (await act(() => engine.setItemExcluded(x.item_id, false))) && p.reload()}>
                {L("consenti di nuovo", "allow again")}
              </button>
            </span>
          ))}
        </div>
      )}
    </Panel>
  );
}

// ---------------------------------------------------------------- cycle

/**
 * The cycle that makes gold, built from today's plan itself (the same
 * lines, never another plan): what to buy, what to craft, what to sell,
 * one line each, and where in the game; how each is done is behind the "?".
 */
function CyclePanel(p: { plan: TodayPlanInfo | null; loaded: boolean }) {
  const t = p.plan;
  let body;
  if (t && t.lines.length > 0) {
    body = (
      <div class="dx-steps">
        <Step n={1} title={L("Compra", "Buy")} text={buyText(t.lines)} where={buyWhere(t.lines)} />
        <Step n={2} title={L("Crea", "Craft")} text={craftText(t.lines)} where={L("Finestra della professione: quantità già scritta.", "Profession window: quantity already written.")} />
        <Step n={3} title={L("Vendi", "Sell")} text={sellText(t.lines)} where={L("Casa d'aste: angolo d'oro nelle borse, clic destro.", "Auction house: gold corner in the bags, right-click.")} />
      </div>
    );
  } else if (t || p.loaded) {
    return null;
  } else {
    body = <Spinner />;
  }
  return (
    <Panel title={L("Il tuo giro", "Your cycle")} help={howInGame()} helpLabel={howInGameLabel()} trailing={<GoldLink onClick={() => store.openProduction("planner")}>{L("Apri il piano", "Open the plan")}</GoldLink>}>
      {body}
    </Panel>
  );
}

function Figure(p: { title: string; value: ComponentChildren; hint?: string }) {
  return (
    <div class="col" style={{ gap: "2px" }} title={p.hint}>
      <div class="caption dx-figure-label">{p.title}</div>
      <div class="dx-big">{p.value}</div>
    </div>
  );
}

function Step(p: { n: number; title: string; text: string; where?: string }) {
  return (
    <div class="dx-step">
      <span class="dx-step-n">{p.n}</span>
      <div>
        <div class="dx-semibold">{p.title}</div>
        <div class="dx-callout selectable">{p.text}</div>
        {p.where && <div class="caption">{p.where}</div>}
      </div>
    </div>
  );
}

/** A list of names in words: `a, b e altri 3` (never `e altri 1`: the last one is named). */
function listWords(names: string[], max = 3): string {
  if (names.length <= max + 1) return names.join(", ");
  return names.slice(0, max).join(", ") + Lf(" e altri {names}", " and {names} more", { names: names.length - max });
}

/** What today's plan buys: the materials of its crafts, the bargains and the trades between houses, and the gold it spends. */
function buyText(lines: PlanLineInfo[]): string {
  const buys = lines.filter((l) => ((l.kind === "craft" || l.kind === "cooldown") && l.gold > 0) || l.kind === "flip" || l.kind === "resale" || l.kind === "disenchant" || l.kind === "carry");
  if (buys.length === 0) {
    return lines.some((l) => l.kind === "craft" || l.kind === "cooldown")
      ? L("Niente da comprare: i materiali li hai già.", "Nothing to buy: you already have the materials.")
      : L("Niente da comprare oggi.", "Nothing to buy today.");
  }
  const names = buys.map((l) => {
    const n = `${Fmt.int(l.quantity)}× ${l.name}`;
    if (l.kind === "craft" || l.kind === "cooldown") return Lf("i materiali per {n}", "the materials for {n}", { n });
    return `${n} (${purposeOf(l.kind).text})`;
  });
  const spend = buys.reduce((n, l) => n + l.gold, 0);
  return `${listWords(names)}. ${Lf("Spendi in tutto {spend}.", "You spend {spend} in all.", { spend: Fmt.coins(spend) })}`;
}

/** Where in the game: what is resold from a merchant is bought from the merchant, never on the auction house's «To buy» row. */
function buyWhere(lines: PlanLineInfo[]): string {
  const strip = L("Casa d'aste: riga «Da comprare» sopra la ricerca.", "Auction house: «To buy» row over the search.");
  const merchant = L("Dal mercante: Commercio › Occasioni › Dal mercante all'asta dice quale.", "From the merchant: Trade › Bargains › Merchant to auction says which.");
  const atAuction = lines.some((l) => l.kind !== "resale" && l.kind !== "sell" && l.gold > 0);
  if (!lines.some((l) => l.kind === "resale")) return strip;
  return atAuction ? `${strip} ${merchant}` : merchant;
}

/** What today's plan crafts. */
function craftText(lines: PlanLineInfo[]): string {
  const crafts = lines.filter((l) => l.kind === "craft" || l.kind === "cooldown");
  if (crafts.length === 0) return L("Nessuna creazione oggi.", "No crafts today.");
  return listWords(crafts.map((l) => `${Fmt.int(l.quantity)}× ${l.name}`)) + ".";
}

/** What today's plan sells here: the crafts' products, the bargains and the sales from stock (a trade sells at the other house). */
function sellText(lines: PlanLineInfo[]): string {
  const here = lines.filter((l) => l.kind !== "carry");
  const away = lines.filter((l) => l.kind === "carry");
  const names = here.map((l) =>
    (l.kind === "craft" || l.kind === "cooldown") && l.outlet !== "disenchant"
      ? Lf("{name} (dalle creazioni)", "{name} (from the crafts)", { name: l.name })
      : l.kind !== "sell" && (l.kind === "disenchant" || l.outlet === "disenchant")
        ? Lf("quello che danno {quantity}× {name} disincantati", "what {quantity}× {name} give disenchanted", { quantity: Fmt.int(l.quantity), name: l.name })
        : l.held_by
          ? Lf("{quantity}× {name} (ce li ha {who})", "{quantity}× {name} ({who} has them)", { quantity: Fmt.int(l.quantity), name: l.name, who: l.held_by })
          : `${Fmt.int(l.quantity)}× ${l.name}`,
  );
  let s = names.length > 0 ? listWords(names) + "." : "";
  if (away.length > 0) s += (s ? " " : "") + Lf("Nell'altra casa d'aste: {other}.", "At the other auction house: {other}.", { other: listWords(away.map((l) => l.name)) });
  return s + " " + L("Il prezzo è già scritto, mai sotto il tuo costo (taglio della casa d'aste e deposito compresi).", "The price is already written, never under your cost (auction house cut and deposit included).");
}

// ------------------------------------------------------------- bargains

function DealsPanel(p: { deals: Loaded<TradingView> }) {
  const deals = p.deals.data;
  const vendor = (deals?.vendor_flips ?? []).slice(0, 2);
  const flips = (deals?.flips ?? []).slice(0, 3 - vendor.length);
  // Room left: goods from a merchant, then gear to disenchant some character can.
  const resales = (deals?.merchant_resales ?? []).slice(0, Math.max(0, 3 - vendor.length - flips.length));
  const skill = deals?.enchanting ?? null;
  const de = (deals?.disenchant_deals ?? []).filter((d) => skill !== null && skill >= d.skill).slice(0, Math.max(0, 3 - vendor.length - flips.length - resales.length));
  const scale = rangeScale(flips.map((f) => f.outcome));
  return (
    <Panel title={L("Occasioni di oggi", "Today's bargains")} trailing={<GoldLink onClick={() => store.go("trading")}>{L("Tutte", "All")}</GoldLink>}>
      {vendor.length === 0 && flips.length === 0 && resales.length === 0 && de.length === 0 ? (
        <NoRows of={p.deals} prices>
          <EmptyLine text={L("Nessuna occasione sicura adesso.", "No safe bargain right now.")} action={{ title: L("Apri Occasioni", "Open Bargains"), run: () => store.go("trading") }} />
        </NoRows>
      ) : (
        <div class="dx-list dx-rows">
          {vendor.map((v) => (
            <Line
              key={`v${v.item_id}`}
              id={v.item_id}
              item={v.name}
              name={`${Fmt.int(v.quantity)}× ${v.name}`}
              text={Lf("Compra {quantity} a non più di {max_unit} l'uno e vendili al mercante.", "Buy {quantity} at no more than {max_unit} each and sell them to a merchant.", { quantity: v.quantity, max_unit: Fmt.coins(v.max_unit) })}
              profit={v.profit}
              scale={scale}
            />
          ))}
          {flips.map((f) => (
            <Line
              key={`f${f.item_id}`}
              id={f.item_id}
              item={f.name}
              name={`${Fmt.int(f.quantity)}× ${f.name}`}
              text={Lf("Compra {quantity} a {buy_unit} l'uno, rivendi a {sell_unit} l'uno.", "Buy {quantity} at {buy_unit} each, resell at {sell_unit} each.", { quantity: f.quantity, buy_unit: Fmt.coins(f.buy_unit), sell_unit: Fmt.coins(f.sell_unit) })}
              profit={f.total_profit}
              outcome={f.outcome}
              scale={scale}
            />
          ))}
          {resales.map((r) => (
            <Line
              key={`r${r.item_id}`}
              id={r.item_id}
              item={r.name}
              name={`${Fmt.int(r.quantity)}× ${r.name}`}
              text={Lf("Compra {quantity} da {merchant} a {buy_unit} l'uno e rivendili all'asta: {net_unit} netti l'uno.", "Buy {quantity} from {merchant} at {buy_unit} each and sell them at auction: {net_unit} net each.", { quantity: r.quantity, merchant: r.merchant, buy_unit: Fmt.coins(r.buy_unit), net_unit: Fmt.coins(r.net_unit) })}
              profit={r.profit}
              scale={scale}
            />
          ))}
          {de.map((d) => (
            <Line
              key={`d${d.item_id}`}
              id={d.item_id}
              item={d.name}
              name={`${Fmt.int(d.quantity)}× ${d.name}`}
              text={Lf("Compra {quantity} a non più di {max_unit} l'uno e disincantali: in media {expected} l'uno.", "Buy {quantity} at no more than {max_unit} each and disenchant them: {expected} each on average.", { quantity: d.quantity, max_unit: Fmt.coins(d.max_unit), expected: Fmt.coins(d.expected) })}
              profit={d.profit}
              scale={scale}
            />
          ))}
        </div>
      )}
    </Panel>
  );
}

/** A bargain on one row: what and how many, what it is for, what it brings; what to do and the band in words in its tooltip. */
function Line(p: { id: number; item: string; name: string; text: string; profit: number; outcome?: OutcomeInfo | null; scale: RangeScale | null }) {
  const tip = useTip<HTMLButtonElement>();
  return (
    <button type="button" class="dx-line dx-row" onClick={() => store.openItem(p.id, p.item)} {...tip.anchor}>
      <span class="dx-row-name dx-1line">{p.name}</span>
      <span class="dx-plan-tags">
        <PurposeChip kind="deal" />
      </span>
      <OutcomeFigure o={p.outcome} fallback={p.profit} loss scale={p.scale} tip={false} point={p.outcome === undefined} bar={!store.simple()} />
      {tip.pop(<TipLines title={p.name} lines={Fmt.outcomeTip(p.outcome, p.profit)} note={p.text} />)}
    </button>
  );
}

// ---------------------------------------------------------------- stock

function StockPanel(p: { stock: Loaded<StockAdviceInfo[]> }) {
  const useful = (p.stock.data ?? []).filter((a) => a.action !== "keep").slice(0, 3);
  const scale = rangeScale(useful.map((a) => a.outcome));
  return (
    <Panel title={L("Le tue scorte", "Your stock")} trailing={<GoldLink onClick={() => store.openProduction("stock")}>{L("Tutte", "All")}</GoldLink>}>
      {useful.length === 0 ? (
        <NoRows of={p.stock} prices>
          <div class="dx-callout muted">{L("Niente da fare con quello che hai in borsa, banca e posta.", "Nothing to do with what is in your bags, bank and mail.")}</div>
        </NoRows>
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

// ------------------------------------------------------ level a profession

/**
 * The professions still under 300, each with what its next stretch asks at
 * today's prices and the way into its path (Professions › Path to 300).
 * Nothing when no character has one.
 */
function LevelPanel() {
  const choices = useLoad(() => engine.goalChoices(), [], { quiet: true, keep: "goal_choices" });
  const list = (choices.data ?? []).filter((c) => c.kind === "profession").slice(0, 4);
  if (list.length === 0) return null;
  return (
    <Panel title={L("Sali di professione", "Level a profession")} trailing={<GoldLink onClick={() => store.openPath()}>{L("Percorso a 300", "Path to 300")}</GoldLink>}>
      <div class="dx-list divided">
        {list.map((c) => (
          <div key={choiceKey(c)} class="row wrap td-level">
            <span class="dx-medium">{`${c.profession_name} ${c.skill} → ${c.target}`}</span>
            <span class="caption">{c.character}</span>
            <span class="grow" />
            {c.next_gold !== null && (
              <span class="caption">
                {L("prossimo tratto", "next stretch")} <Money copper={c.next_gold} />
              </span>
            )}
            <GoldLink onClick={() => store.openPath(c.character_id, c.profession)}>{L("Apri il percorso", "Open the path")}</GoldLink>
          </div>
        ))}
      </div>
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

/** A day inside a sentence: Italian with its article ([`theDay`]), every other language the date alone. */
function dayIn(unix: number | null): string {
  return Lf(theDay(unix), "{date}", { date: Fmt.day(unix) });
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
    return Lf("Arrivo: {date}", "Arrival: {date}", { date: dayIn(g.eta_p50) });
  }
  return late === null
    ? Lf("Arrivo: tra {early} e più tardi, più probabile {likely}", "Arrival: between {early} and later, most likely {likely}", { early: dayIn(early), likely: dayIn(g.eta_p50) })
    : Lf("Arrivo: tra {early} e {late}, più probabile {likely}", "Arrival: between {early} and {late}, most likely {likely}", { early: dayIn(early), late: dayIn(late), likely: dayIn(g.eta_p50) });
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
        text: e.reached ? Lf("Obiettivo raggiunto: {gold} alla scadenza", "Goal reached: {gold} at the deadline", { gold }) : Lf("Obiettivo mancato: {gold} alla scadenza", "Goal missed: {gold} at the deadline", { gold }),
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
      <a {...link(() => store.go("accounting"))}>{open}</a>
    </div>
  );
}

/** How the plans went so far, in one line, once there is something to say. */
function Record() {
  const record = useLoad(() => engine.trackRecord(), [], { quiet: true });
  return record.data?.today_line ? <RecordLine line={record.data.today_line} /> : null;
}

/**
 * The goal: gold kept in the engine's settings, with the chance of reaching
 * it by its deadline from the account's own days, what it needs a day,
 * what moves the odds most and when it comes; or a profession of a
 * character at 300 (a choice: its gold derived from the path, funded in
 * stages, GoalPlan.tsx). Without a goal there is no card: its form opens
 * from the other goal's (`opening` counts the asks), and `onSet` says when
 * there is one. A goal the first builds kept in the window's storage moves
 * to the engine once (never into the demo's database).
 */
function GoalPanel(p: { opening: number; onSet: (set: boolean) => void; onSaved: () => void }) {
  const { app } = useStore();
  const quiet = { quiet: true };
  const [saved, setSaved] = useState(0);
  const g = useLoad(() => engine.goal(), [app?.settings?.goal_gold, app?.settings?.goal_deadline, saved], quiet);
  const planned = useLoad(() => engine.goalPlan(), [app?.settings?.goal_gold, app?.settings?.goal_deadline, saved], { quiet: true, keep: "goal_plan", account: true });
  const log = useLoad(() => engine.goalLog(), [g.data], quiet);
  const [editing, setEditing] = useState(false);
  const [kind, setKind] = useState<GoalKind>("gold");
  const choices = useLoad(() => (editing ? engine.goalChoices() : Promise.resolve([])), [editing], quiet);
  const [picked, setPicked] = useState("");
  const [amount, setAmount] = useState<number | null>(null);
  const [date, setDate] = useState("");
  const migrated = useRef(false);
  const loaded = g.data !== undefined && !g.loading;
  const goal = g.data ?? null;
  const plan = planned.data ?? null;

  // The goal of the first builds, moved to the engine once.
  useEffect(() => {
    if (migrated.current || !app || app.demo || !loaded || planned.loading) return;
    migrated.current = true;
    const local = oldGoal();
    if (!local) return;
    if (goal || plan) {
      localStorage.removeItem(OLD_GOAL_KEY);
      return;
    }
    void saveGoal(local.goal, local.deadline).then((ok) => {
      if (ok) localStorage.removeItem(OLD_GOAL_KEY);
      else migrated.current = false;
    });
  }, [loaded, goal, plan, planned.loading, app?.demo]);

  // The goal kept in the settings, also when its odds could not be worked out.
  const kept = goal ?? (app?.settings?.goal_gold != null && app.settings.goal_deadline != null ? { goal: app.settings.goal_gold, deadline: app.settings.goal_deadline } : null);
  const edit = () => {
    setKind(plan ? "profession" : "gold");
    setPicked(plan ? `${plan.character_id}|${plan.profession}` : "");
    setAmount(kept?.goal ?? null);
    setDate(dateField(deadlineToEdit(plan?.deadline ?? kept?.deadline, Date.now() / 1000)));
    setEditing(true);
  };
  const asked = useRef(p.opening);
  useEffect(() => {
    if (asked.current === p.opening) return;
    asked.current = p.opening;
    edit();
  }, [p.opening]);
  const set = !!(goal || plan || kept);
  useEffect(() => p.onSet(set), [set]);
  const professions = (choices.data ?? []).filter((c) => c.kind === "profession");
  const choice = professions.find((c) => choiceKey(c) === picked) ?? professions[0] ?? null;
  // What is still missing: said by the button, which waits for it.
  const needs = goalNeeds({ kind, amount, profession: !!choice, date, now: Date.now() / 1000 });
  const save = async () => {
    if (needs) return;
    const deadline = endOfDay(date);
    if (kind === "profession") {
      if (choice && (await saveProfessionGoal(choice, deadline))) {
        p.onSaved();
        setEditing(false);
        setSaved((n) => n + 1);
      }
      return;
    }
    if (await saveGoal(amount, deadline)) {
      p.onSaved();
      setEditing(false);
      setSaved((n) => n + 1);
    }
  };
  const clear = async () => {
    if (await saveGoal(null, null)) {
      if (!app?.demo) localStorage.removeItem(OLD_GOAL_KEY);
      setEditing(false);
      setSaved((n) => n + 1);
    }
  };

  let body;
  if (editing) {
    body = (
      <div class="col" style={{ gap: "8px" }}>
        <Segmented<GoalKind>
          value={kind}
          options={[
            { value: "gold", label: L("Oro", "Gold") },
            { value: "profession", label: L("Professione a 300", "Profession to 300") },
          ]}
          onChange={setKind}
        />
        <div class="row wrap">
          {kind === "gold" ? (
            <>
              <span>{L("Voglio arrivare a", "I want to reach")}</span>
              <MoneyField value={amount} onChange={setAmount} live placeholder="1000g" width={130} label={L("Obiettivo", "Goal")} />
            </>
          ) : (
            <>
              <span>{L("Voglio portare a 300", "I want to take to 300")}</span>
              <ProfessionPicker choices={choices.data ?? []} value={choice ? choiceKey(choice) : ""} onChange={setPicked} />
            </>
          )}
          <span>{L("entro il", "by")}</span>
          <input type="date" value={date} min={dateField(Date.now() / 1000)} aria-label={L("Scadenza", "Deadline")} onInput={(e) => setDate((e.target as HTMLInputElement).value)} />
          <button class="btn primary" disabled={!!needs} title={needs ?? undefined} onClick={() => void save()}>
            {L("Imposta", "Set")}
          </button>
          <button class="btn" onClick={() => setEditing(false)}>
            {L("Annulla", "Cancel")}
          </button>
          {(kept || plan) && (
            <button class="btn danger-text" onClick={() => void clear()}>
              {L("Togli l'obiettivo", "Remove the goal")}
            </button>
          )}
        </div>
        {kind === "profession" && (
          <div class="caption">
            {L(
              "L'oro non si scrive: viene dal percorso a 300 ai prezzi di oggi, tratto per tratto.",
              "The gold is not typed: it comes from the path to 300 at today's prices, one stretch at a time.",
            )}
          </div>
        )}
      </div>
    );
  } else if (plan) {
    body = <GoalPlanBody plan={plan} />;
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
  } else if ((g.error && kept) || (planned.error && !goal)) {
    body = <EmptyLine text={L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now.")} action={{ title: L("Cambia", "Change"), run: edit }} />;
  } else if (kept) {
    body = <Spinner />;
  } else {
    return null;
  }
  return (
    <Panel
      class="dx-goal"
      title={L("Il tuo obiettivo", "Your goal")}
      help={plan ? goalPlanHelp() : goalHelp(log.data ?? [])}
      helpLabel={L("Su cosa poggia", "What it rests on")}
      trailing={
        (plan || goal) && !editing ? (
          <div class="dx-goal-trail">
            <span class="caption">
              {plan
                ? Lf("{profession} a {target} entro {date}", "{profession} to {target} by {date}", { profession: plan.profession_name, target: plan.target, date: dayIn(plan.deadline) })
                : goal
                  ? Lf("{gold} entro {date}", "{gold} by {date}", { gold: Fmt.gold(goal.goal), date: dayIn(goal.deadline) })
                  : ""}
            </span>
            <button class="btn link" onClick={edit}>
              {L("Cambia", "Change")}
            </button>
          </div>
        ) : undefined
      }
    >
      {body}
    </Panel>
  );
}
