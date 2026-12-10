// The home page: what to do now to make gold, in the order of the game's
// cycle (buy, craft, sell) and in plain words, as the addon's Next step
// panel says it in game. Every block links to its detail page. Ported from
// the Mac app's TodayView.swift.

import "./Dashboard.css";
import type { ComponentChildren } from "preact";
import { Swords } from "lucide-preact";
import { L } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad, useStore } from "../store";
import { engine, type GameEventInfo, type GoldGoalInfo, type GoldTodayInfo, type Plan, type StockAdviceInfo, type TradingView } from "../generated/engine";
import { Bar, Chip, Coins, EmptyLine, Money, MoneyField, Panel, Spinner } from "../components/ui";
import { useState } from "preact/hooks";
import { GoldLink, SetupStep, chooseGameFolder, countdown, dayStart, installAddon, measured, refreshNow, stockDetail, stockLine, stockTag, howInGame, howInGameLabel } from "./DashboardParts";

export function TodayPage() {
  const { app, nav } = useStore();
  const character = nav.craftingCharacter;
  // As the Mac's quietCall: a call that fails says nothing, the block says
  // in place what is missing. Each block shows as soon as its data is in.
  const quiet = { quiet: true };
  const plan = useLoad(() => engine.productionPlan(market(), character, null, true), [character], quiet);
  const stock = useLoad(() => engine.stockAdvice(market()), [], quiet);
  const deals = useLoad(() => engine.trading(market(), null), [], quiet);
  const events = useLoad(() => engine.upcomingEvents(market()), [], quiet);
  const goldToday = useLoad(() => engine.goldToday(dayStart()), [], quiet);
  const dashboard = useLoad(() => engine.dashboard(market()), [], quiet);
  /** Loaded once (a reload keeps the last answer on screen). */
  const done = (l: { loading: boolean; data: unknown }) => !l.loading || l.data !== undefined;
  const quotes = dashboard.data?.quote_count ?? 0;
  const addonCurrent = app?.addon_status === "current";
  const gameRead = app?.last_game_sync != null;
  // Ready when prices are in, the addon is installed and the game has been read once.
  const ready = (quotes > 0 && addonCurrent && gameRead) || !!app?.demo;
  const gold = goldToday.data;
  const raid = events.data?.find((e) => e.kind === "raid");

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

      <CyclePanel plan={plan.data ?? null} loaded={done(plan)} gold={gold && gold.characters > 0 ? gold : null} />

      <div class="dx-pair">
        <DealsPanel deals={deals.data ?? null} loaded={done(deals)} />
        <StockPanel stock={stock.data ?? []} loaded={done(stock)} />
      </div>

      <GoalPanel />

      {raid && <EventPanel e={raid} />}
    </div>
  );
}

// ---------------------------------------------------------------- cycle

function CyclePanel(p: { plan: Plan | null; loaded: boolean; gold: GoldTodayInfo | null }) {
  const plan = p.plan;
  const goldToday = p.gold && <Figure title={L("Oro oggi", "Gold today")} value={<Money copper={p.gold.change} signed />} />;
  let body;
  if (plan && plan.crafts.length > 0) {
    body = (
      <div class="col" style={{ gap: "16px" }}>
        <div class="dx-figures">
          <Figure title={L("Guadagno atteso", "Expected profit")} value={<Money copper={plan.expected_profit} signed />} />
          <Figure title={L("Da spendere", "To spend")} value={plan.cash_needed > 0 ? <Coins copper={plan.cash_needed} /> : "—"} />
          {plan.character_name && <Figure title={L("Per", "For")} value={plan.character_name} />}
          {goldToday}
        </div>
        <div class="dx-steps">
          <Step n={1} title={L("Compra", "Buy")} text={buyText(plan)} />
          <Step n={2} title={L("Crea", "Craft")} text={craftText(plan)} />
          <Step n={3} title={L("Vendi", "Sell")} text={sellText(plan)} />
        </div>
      </div>
    );
  } else if (plan) {
    body = (
      <div class="col" style={{ gap: "6px" }}>
        {goldToday && <div class="dx-figures">{goldToday}</div>}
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
  const names = top.map((c) => `${c.crafts}× ${c.name} (${Fmt.signedCoins(c.expected_profit)})`).join(", ");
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
  return (
    <Panel title={L("Occasioni di oggi", "Today's bargains")} trailing={<GoldLink onClick={() => store.go("trading")}>{L("Tutte", "All")}</GoldLink>}>
      {vendor.length === 0 && flips.length === 0 ? (
        p.loaded ? (
          <EmptyLine text={L("Nessuna occasione sicura adesso.", "No safe bargain right now.")} action={{ title: L("Apri Occasioni", "Open Bargains"), run: () => store.go("trading") }} />
        ) : (
          <div class="dx-callout muted">…</div>
        )
      ) : (
        <div class="dx-list">
          {vendor.map((v) => (
            <Line
              key={`v${v.item_id}`}
              id={v.item_id}
              name={v.name}
              text={L(`Compra ${v.quantity} a ≤ ${Fmt.coins(v.max_unit)} e vendili al mercante.`, `Buy ${v.quantity} at ≤ ${Fmt.coins(v.max_unit)} and sell them to a vendor.`)}
              profit={v.profit}
            />
          ))}
          {flips.map((f) => (
            <Line
              key={`f${f.item_id}`}
              id={f.item_id}
              name={f.name}
              text={L(`Compra ${f.quantity} a ${Fmt.coins(f.buy_unit)}, rivendi a ${Fmt.coins(f.sell_unit)}.`, `Buy ${f.quantity} at ${Fmt.coins(f.buy_unit)}, resell at ${Fmt.coins(f.sell_unit)}.`)}
              profit={f.total_profit}
            />
          ))}
        </div>
      )}
    </Panel>
  );
}

function Line(p: { id: number; name: string; text: string; profit: number }) {
  return (
    <button class="dx-line" onClick={() => store.openItem(p.id)}>
      <div class="lead">
        <div class="dx-callout dx-medium dx-1line">{p.name}</div>
        <div class="caption">{p.text}</div>
      </div>
      <div class="trail dx-callout">
        <Money copper={p.profit} signed />
      </div>
    </button>
  );
}

// ---------------------------------------------------------------- stock

function StockPanel(p: { stock: StockAdviceInfo[]; loaded: boolean }) {
  const useful = p.stock.filter((a) => a.action !== "keep").slice(0, 3);
  return (
    <Panel title={L("Le tue scorte", "Your stock")} trailing={<GoldLink onClick={() => store.openProduction("stock")}>{L("Tutte", "All")}</GoldLink>}>
      {useful.length === 0 ? (
        <div class="dx-callout muted">{p.loaded ? L("Niente da fare con quello che hai in borsa, banca e posta.", "Nothing to do with what is in your bags, bank and mail.") : "…"}</div>
      ) : (
        <div class="dx-list">
          {useful.map((a) => (
            <div key={a.item_id} class="dx-line">
              <span class="dx-chip-col">
                <Chip text={Fmt.stockAction(a.action)} color={Fmt.stockColor(a.action)} />
              </span>
              <div class="lead">
                <div class="dx-callout dx-medium dx-1line">{`${a.quantity}× ${a.name}`}</div>
                <div class="caption dx-1line" title={stockDetail(a)}>
                  {stockLine(a, true)}
                </div>
              </div>
              {stockTag(a) && (
                <div class="trail">
                  <Chip text={stockTag(a)!} color={Fmt.sellSpeedColor(a.speed)} />
                </div>
              )}
            </div>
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

interface Goal {
  goal: number;
  deadline: number;
}

function loadGoal(): Goal | null {
  try {
    const g = JSON.parse(localStorage.getItem("goldGoal") || "null");
    return g && g.goal > 0 && g.deadline > 0 ? g : null;
  } catch {
    return null;
  }
}

/** A day with its Italian article: `il 10 dic`, `l'8 gen`, `l'11 gen`. */
function theDay(unix: number | null): string {
  const text = Fmt.day(unix);
  return /^(8|11)\b/.test(text) ? `l'${text}` : `il ${text}`;
}

/** The pace's range a day, for the sentence's tooltip. */
function paceRange(d: GoldGoalInfo): string | undefined {
  if (d.pace_low == null || d.pace_high == null) return undefined;
  const days = Math.round(d.pace_days);
  return L(
    `Ritmo degli ultimi ${days} giorni: tra ${Fmt.coins(d.pace_low)} e ${Fmt.coins(d.pace_high)} al giorno.`,
    `Pace of the last ${days} days: between ${Fmt.coins(d.pace_low)} and ${Fmt.coins(d.pace_high)} a day.`,
  );
}

/**
 * When the goal is reached at the account's pace: between two dates (the
 * pace's range over the days measured, one-off spending left out), or the
 * one date when there is no range.
 */
function paceSentence(d: GoldGoalInfo): string {
  if (d.pace_per_day == null) return L("Il ritmo si misura dopo almeno un giorno di dati dell'addon.", "The pace is measured after at least a day of the addon's data.");
  const days = Math.round(d.pace_days);
  if (d.pace_per_day <= 0) return L(`Negli ultimi ${days} giorni il tuo oro non è cresciuto.`, `Your gold has not grown over the last ${days} days.`);
  if (d.eta_early != null && d.eta_late != null && Fmt.day(d.eta_early) !== Fmt.day(d.eta_late)) {
    return L(
      `Al tuo ritmo ci arrivi tra ${theDay(d.eta_early)} e ${theDay(d.eta_late)}, se non fai spese straordinarie.`,
      `At your pace you get there between ${Fmt.day(d.eta_early)} and ${Fmt.day(d.eta_late)}, if you make no one-off spending.`,
    );
  }
  const onTrack = d.eta != null && d.eta <= d.deadline;
  return L(
    `Al ritmo degli ultimi ${days} giorni (${Fmt.coins(d.pace_per_day)} al giorno) ci arrivi ${theDay(d.eta)}: ${onTrack ? "in tempo" : "dopo la scadenza"}.`,
    `At the last ${days} days' pace (${Fmt.coins(d.pace_per_day)} a day) you get there on ${Fmt.day(d.eta)}: ${onTrack ? "in time" : "after the deadline"}.`,
  );
}

/** A gold goal by a date, against the pace the account's gold has had over
 *  the last week (measured, not a promise). */
function GoalPanel() {
  const [goal, setGoal] = useState<Goal | null>(loadGoal());
  const [editing, setEditing] = useState(false);
  const [amount, setAmount] = useState<number | null>(goal?.goal ?? null);
  const [date, setDate] = useState<string>(goal ? new Date(goal.deadline * 1000).toISOString().slice(0, 10) : new Date(Date.now() + 14 * 86_400_000).toISOString().slice(0, 10));
  const g = useLoad(() => (goal ? engine.goldGoal(goal.goal, goal.deadline) : Promise.resolve(null)), [goal?.goal, goal?.deadline], { quiet: true });
  const save = () => {
    const deadline = Math.floor(new Date(`${date}T23:59:00`).getTime() / 1000);
    if (!amount || amount <= 0 || !(deadline > Date.now() / 1000)) return;
    const next = { goal: amount, deadline };
    localStorage.setItem("goldGoal", JSON.stringify(next));
    setGoal(next);
    setEditing(false);
  };
  const clear = () => {
    localStorage.removeItem("goldGoal");
    setGoal(null);
    setEditing(false);
  };
  const help = L(
    "L'app confronta l'oro di tutti i tuoi personaggi con il ritmo che hai tenuto davvero nell'ultima settimana, e ti dice quanto serve al giorno.",
    "The app sets the gold of all your characters against the pace you actually kept over the last week, and tells you what it takes a day.",
  );
  if (!goal && !editing) {
    return (
      <Panel title={L("Il tuo obiettivo", "Your goal")} help={help}>
        <EmptyLine text={L("Nessun obiettivo", "No goal")} action={{ title: L("Imposta", "Set"), run: () => setEditing(true) }} />
      </Panel>
    );
  }
  if (!goal || editing) {
    return (
      <Panel title={L("Il tuo obiettivo", "Your goal")} help={help}>
        <div class="row wrap">
          <span>{L("Voglio arrivare a", "I want to reach")}</span>
          <MoneyField value={amount} onChange={setAmount} placeholder="1000g" width={130} />
          <span>{L("entro il", "by")}</span>
          <input type="date" value={date} onInput={(e) => setDate((e.target as HTMLInputElement).value)} />
          <button class="btn primary" disabled={!amount} onClick={save}>
            {L("Imposta", "Set")}
          </button>
          <button class="btn" onClick={() => setEditing(false)}>
            {L("Annulla", "Cancel")}
          </button>
          {goal && (
            <button class="btn danger-text" onClick={clear}>
              {L("Togli l'obiettivo", "Remove the goal")}
            </button>
          )}
        </div>
      </Panel>
    );
  }
  const d = g.data;
  const share = d && d.goal > 0 ? Math.min(1, d.current / d.goal) : 0;
  return (
    <Panel
      class="dx-goal"
      title={L("Il tuo obiettivo", "Your goal")}
      help={help}
      trailing={
        <button class="btn link" onClick={() => setEditing(true)}>
          {L("Cambia", "Change")}
        </button>
      }
    >
      {d ? (
        <>
          <div class="row" style={{ alignItems: "baseline" }}>
            <span class="dx-big gold">
              <Coins copper={d.current} />
            </span>
            <span class="muted">
              {L(`di ${Fmt.coins(d.goal)} entro ${theDay(d.deadline)}`, `of ${Fmt.coins(d.goal)} by ${Fmt.day(d.deadline)}`)}
            </span>
          </div>
          <Bar value={share} color={d.remaining === 0 ? "var(--profit)" : "var(--gold)"} />
          <div class="caption" style={{ color: "var(--text)" }} title={paceRange(d)}>
            {d.remaining === 0
              ? L("Obiettivo raggiunto.", "Goal reached.")
              : [
                  L(`Mancano ${Fmt.coins(d.remaining)} in ${Math.ceil(d.days_left)} giorni`, `${Fmt.coins(d.remaining)} to go in ${Math.ceil(d.days_left)} days`),
                  d.needed_per_day != null ? L(`: ${Fmt.coins(d.needed_per_day)} al giorno.`, `: ${Fmt.coins(d.needed_per_day)} a day.`) : ".",
                ].join("")}
            {d.remaining > 0 && " " + paceSentence(d)}
          </div>
          {d.remaining > 0 && d.one_off_spending > 0 && (
            <div class="caption">{L(`Spese straordinarie escluse: ${Fmt.coins(d.one_off_spending)}`, `One-off spending left out: ${Fmt.coins(d.one_off_spending)}`)}</div>
          )}
        </>
      ) : (
        <Spinner />
      )}
    </Panel>
  );
}
