// «Obiettivo da zero» / "Goal from nothing" on Today: a character's gold
// goal from the presets (a target, a deadline, the time a day: never a
// typed number), with the gold now and the progress, the odds by the
// deadline and the day it is likely in one plain line, the one change that
// moves them most, the rungs of the capital ladder, the next three steps;
// changed or cleared from the card. Its detail opens from the card: the
// odds day by day, each rung with what, where, how long, the gold and where
// each number comes from, the sessions checked against the plan.
//
// The Monte Carlo runs in the engine (`zero_goal`): asked when the page
// opens and when the data are refreshed; the steps alone (`zero_goal_steps`)
// after each refresh and every few minutes while the page is open, as they
// refill when each is done. The Mac's ZeroGoalView.swift shows the same.

import "./ZeroGoal.css";
import { useEffect, useState } from "preact/hooks";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad, useStore, type Loaded } from "../store";
import { engine, type GoalLongerInfo, type GoalPresetsInfo, type GoalStageInfo, type GoalStepInfo, type ZeroGoalInfo } from "../generated/engine";
import { Bar, Dialog, EmptyLine, Panel, Segmented, Spinner } from "../components/ui";
import { TimeChart } from "../components/charts";
import { GoldLink } from "./DashboardParts";

/** How often the steps are asked again while the page is open (ms). */
const STEPS_EVERY = 5 * 60_000;
const DAY = 86_400;

/** The colour of the odds by their word (none before they are measured). */
function wordColor(word: string | null | undefined): string | undefined {
  switch (word) {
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

/** A day inside a sentence: Italian with its article (`il 10 dic`, `l'8 gen`), every other language the date alone. */
function dayIn(unix: number | null): string {
  const text = Fmt.day(unix);
  const it = /^(8|11)\b/.test(text) ? `l'${text}` : `il ${text}`;
  return Lf(it, "{date}", { date: text });
}

/** A deadline preset in words. */
export function deadlineWords(days: number): string {
  switch (days) {
    case 7:
      return L("1 settimana", "1 week");
    case 14:
      return L("2 settimane", "2 weeks");
    case 30:
      return L("1 mese", "1 month");
    default:
      return Lf("{days} giorni", "{days} days", { days });
  }
}

/** A time chip in words, as the game's goal card says it. */
export function chipWords(chip: string): string {
  switch (chip) {
    case "short":
      return L("Poco tempo", "Little time");
    case "long":
      return L("Tanto tempo", "Plenty of time");
    default:
      return L("Il solito", "The usual");
  }
}

/** Minutes as the card says them: `45 min`, `1 h 30 min`. */
function minutesWords(minutes: number): string {
  const m = Math.max(0, Math.round(minutes));
  if (m < 60) return Lf("{minutes} min", "{minutes} min", { minutes: m });
  const h = Math.floor(m / 60);
  const rest = m % 60;
  return rest === 0 ? Lf("{hours} h", "{hours} h", { hours: h }) : Lf("{hours} h {minutes} min", "{hours} h {minutes} min", { hours: h, minutes: rest });
}

/** When a rung comes in: today, else its day (`dal 24 dic`, `dall'8 gen`; the engine's date is the end of that day). */
function rungWhen(s: GoalStageInfo): string {
  if (s.day === 0) return L("da oggi", "from today");
  const text = Fmt.day(s.date - DAY / 2);
  const it = /^(8|11)\b/.test(text) ? `dall'${text}` : `dal ${text}`;
  return Lf(it, "from {date}", { date: text });
}

/** The goal's amount: whole gold when chosen, an item's price as it is (1g 25s is not 1g). */
function targetText(g: ZeroGoalInfo): string {
  return g.item_id !== null ? Fmt.coins(g.target) : Fmt.gold(g.target);
}

/** The goal's progress, 0 to 1 (reached: whole, though its gold is spent). */
function progress(g: ZeroGoalInfo): number {
  if (g.reached_at !== null) return 1;
  return g.target > 0 ? Math.max(0, Math.min(1, g.gold / g.target)) : 0;
}

// ------------------------------------------------------------------ form

/**
 * The goal's choices: the targets (the presets and the next round amount
 * above the gold), the deadlines, the time a day (Today's chips with their
 * minutes). Set saves it for the character; Remove clears it.
 */
function GoalForm(p: { presets: GoalPresetsInfo; current: ZeroGoalInfo | null; onDone: () => void; onCancel?: () => void; onOther?: () => void }) {
  const ps = p.presets;
  const targets = [...ps.targets];
  if (ps.next > 0 && !targets.includes(ps.next)) targets.push(ps.next);
  // The item wanted, while it is the goal: its price is a choice too.
  const item = p.current && p.current.item_id !== null && p.current.reached_at === null ? p.current : null;
  if (item && !targets.includes(item.target)) targets.push(item.target);
  targets.sort((a, b) => a - b);
  const targetWords = (t: number): string => {
    if (item && t === item.target) return item.name;
    return t === ps.next && !ps.targets.includes(t) ? Lf("{gold} (il prossimo traguardo)", "{gold} (the next round amount)", { gold: Fmt.gold(t) }) : Fmt.gold(t);
  };
  const [target, setTarget] = useState<number>(p.current && targets.includes(p.current.target) ? p.current.target : (targets.includes(100 * 10_000) ? 100 * 10_000 : targets[0] ?? 0));
  const [days, setDays] = useState<number>(p.current?.days ?? ps.deadlines[0] ?? 7);
  const [chip, setChip] = useState<string>(p.current?.chip ?? "usual");
  const who = ps.character_id;
  const set = async () => {
    if (!who || !(target > 0)) return;
    if (await act(() => engine.setZeroGoal(who, target, days, chip))) p.onDone();
  };
  const clear = async () => {
    if (!who) return;
    if (await act(() => engine.clearZeroGoal(who))) p.onDone();
  };
  const chipMinutes = ps.chips.find((c) => c.chip === chip);
  return (
    <div class="zg-form">
      <div class="zg-choice">
        <span class="caption zg-label">{L("Quanto", "How much")}</span>
        <Segmented<number>
          title={L("Quanto", "How much")}
          value={target}
          options={targets.map((t) => ({ value: t, label: targetWords(t) }))}
          onChange={setTarget}
        />
      </div>
      <div class="zg-choice">
        <span class="caption zg-label">{L("Entro", "By when")}</span>
        <Segmented<number> title={L("Entro", "By when")} value={days} options={ps.deadlines.map((d) => ({ value: d, label: deadlineWords(d) }))} onChange={setDays} />
      </div>
      <div class="zg-choice">
        <span class="caption zg-label">{L("Tempo al giorno", "Time a day")}</span>
        <Segmented<string>
          title={L("Tempo al giorno", "Time a day")}
          value={chip}
          options={ps.chips.map((c) => ({ value: c.chip, label: `${chipWords(c.chip)} · ${minutesWords(c.minutes)}` }))}
          onChange={setChip}
        />
      </div>
      {chipMinutes && (
        <div class="caption">
          {chipMinutes.measured
            ? L("I minuti sono i tuoi, misurati su una settimana di gioco.", "The minutes are your own, measured over a week of play.")
            : L("I minuti sono quelli dichiarati, finché una settimana di gioco non misura i tuoi.", "The minutes are the stated ones, until a week of play measures yours.")}
        </div>
      )}
      <div class="row wrap">
        <button class="btn primary" disabled={!who || !(target > 0)} onClick={() => void set()}>
          {L("Imposta", "Set")}
        </button>
        {p.onCancel && (
          <button class="btn" onClick={p.onCancel}>
            {L("Annulla", "Cancel")}
          </button>
        )}
        {p.current && (
          <button class="btn danger-text" onClick={() => void clear()}>
            {L("Togli l'obiettivo", "Remove the goal")}
          </button>
        )}
        {p.onOther && <GoldLink onClick={p.onOther}>{L("Un'altra cifra, un giorno preciso o una professione a 300…", "Another amount, an exact day or a profession to 300…")}</GoldLink>}
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ card

function Steps(p: { steps: GoalStepInfo[] }) {
  if (p.steps.length === 0) return null;
  return (
    <div class="zg-section">
      <div class="caption zg-label">{L("Prossimi passi", "Next steps")}</div>
      <ol class="zg-steps">
        {p.steps.map((s, i) => (
          <li key={`${i}:${s.keys.join(",")}`} class="selectable">
            {s.text}
          </li>
        ))}
      </ol>
    </div>
  );
}

function Rungs(p: { stages: GoalStageInfo[] }) {
  if (p.stages.length === 0) return null;
  return (
    <div class="zg-section">
      <div class="caption zg-label">{L("I gradini", "The rungs")}</div>
      <div class="zg-rungs">
        {p.stages.map((s) => (
          <div key={s.rung} class="zg-rung">
            <span class="dx-medium zg-rung-name">{s.name}</span>
            <span class="caption">{rungWhen(s)}</span>
            <span class="zg-rung-what selectable">{s.what}</span>
            {s.per_hour > 0 && <span class="caption num">{Lf("{gold} l'ora", "{gold} an hour", { gold: Fmt.coins(s.per_hour) })}</span>}
          </div>
        ))}
      </div>
    </div>
  );
}

/** The button of the goal that is likely: the longer deadline, or the smaller amount within it. */
function switchWords(l: GoalLongerInfo, g: ZeroGoalInfo): string {
  return l.target === g.target
    ? Lf("Passa a {span}", "Switch to {span}", { span: deadlineWords(l.days) })
    : Lf("Passa a {gold} in {span}", "Switch to {gold} in {span}", { gold: Fmt.gold(l.target), span: deadlineWords(l.days) });
}

/** The card's body with a goal: in this order, so the answer comes first. */
function GoalBody(p: { g: ZeroGoalInfo; steps: GoalStepInfo[]; onSwitch: (l: GoalLongerInfo) => void }) {
  const g = p.g;
  const o = g.odds;
  return (
    <div class="dx-goal-body zg-body">
      <div class="zg-progress">
        <div class="row wrap zg-progress-head">
          <span class="num zg-gold">{Lf("{gold} di {target}", "{gold} of {target}", { gold: Fmt.coins(g.gold), target: targetText(g) })}</span>
          <span class="caption">{Lf("{chip}, {minutes} al giorno", "{chip}, {minutes} a day", { chip: chipWords(g.chip), minutes: minutesWords(g.minutes) })}</span>
        </div>
        <Bar value={progress(g)} color="var(--gold)" />
      </div>
      {o.headline && (
        <div class="dx-goal-head selectable" style={{ color: wordColor(o.word) }}>
          {o.headline}
        </div>
      )}
      {o.sentence && <div class="dx-callout selectable">{o.sentence}</div>}
      {g.moved && <div class="dx-callout selectable">{g.moved}</div>}
      {g.best_lever && <div class="dx-callout selectable">{g.best_lever.text}</div>}
      {g.longer && (
        <div class="dx-callout row wrap">
          <span class="selectable">{g.longer.text}</span>
          <button class="btn" onClick={() => g.longer && p.onSwitch(g.longer)}>
            {switchWords(g.longer, g)}
          </button>
        </div>
      )}
      <Rungs stages={g.stages} />
      <Steps steps={p.steps} />
      {g.notes.length > 0 && (
        <div class="dx-goal-notes">
          {g.notes.map((n, i) => (
            <div key={i} class="dx-caption2">
              {n}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

/** The goals that ended: how they went against the chance given at the start, then each in a line. */
function Past(p: { presets: GoalPresetsInfo }) {
  const ps = p.presets;
  if (ps.past.length === 0) return null;
  return (
    <section class="zg-section">
      <div class="dx-medium">{L("I tuoi obiettivi conclusi", "Your goals that ended")}</div>
      {ps.record && <div class="dx-callout selectable">{ps.record}</div>}
      <ul class="zg-steps">
        {ps.past.slice(0, 10).map((g) => (
          <li key={`${g.ended_at}:${g.target}`} class="selectable">
            {g.text}
          </li>
        ))}
      </ul>
    </section>
  );
}

/**
 * "I want this" on an item's page: when it costs more than the character's
 * gold, one click makes it the goal (its lowest price, the shortest deadline
 * the plan makes) and Today shows it.
 */
export function WantItem(p: { itemId: number; price: number }) {
  const { nav } = useStore();
  const who = nav.craftingCharacter;
  const presets = useLoad(() => engine.goalPresets(market(), who), [who], { quiet: true });
  const ps = presets.data;
  if (!ps || !ps.character_id || p.price <= ps.gold) return null;
  if (ps.goal_item === p.itemId) return <div class="caption">{L("È il tuo obiettivo: lo trovi in Oggi.", "It is your goal: you find it on Today.")}</div>;
  const want = async () => {
    if (await act(() => engine.setItemGoal(market(), ps.character_id, p.itemId))) store.go("today");
  };
  return (
    <div class="row wrap">
      <button class="btn" onClick={() => void want()}>
        {L("Voglio questo", "I want this")}
      </button>
      <span class="caption">
        {Lf("Costa più dell'oro di {character}: fanne l'obiettivo e ti dico quanto è probabile, per quando e cosa fare.", "It costs more than {character}'s gold: make it the goal and I'll tell you how likely it is, by when and what to do.", { character: ps.character ?? "" })}
      </span>
    </div>
  );
}

/** What the card's help says. */
function goalHelp() {
  return (
    <p>
      {L(
        "L'obiettivo si sceglie dalle preimpostazioni, mai un numero scritto. Il piano dà tempo di gioco e oro: prima ciò che non chiede oro (farmare, raccogliere, vendere ciò che hai nelle borse), poi i gradini che chiedono oro man mano che l'oro cresce. La probabilità viene da 500 percorsi simulati dei giorni che restano, con il tuo ritmo misurato e i prezzi di questa casa; il giorno probabile è quello in cui 8 percorsi su 10 sono arrivati. A ogni sessione il piano si confronta con ciò che hai fatto davvero, e si corregge.",
        "The goal is chosen from the presets, never a typed number. The plan gives out play time and gold: first what needs no gold (farming, gathering, selling what the bags hold), then the rungs that need gold as the gold grows. The chance comes from 500 simulated paths of the days left, with your measured pace and this house's prices; the likely day is the one by which 8 paths in 10 have arrived. At each session the plan is set against what you really did, and corrects itself.",
      )}
    </p>
  );
}

/**
 * The goal card on Today: an invitation with the presets without a goal;
 * with one, the goal and its odds, the lever, the rungs and the next steps;
 * "Details" opens its detail.
 */
/**
 * The card. `goal`, asked by the page, which orders its cards by it;
 * `onSaved`: set or cleared here, to be asked again. `onOther`: opens the
 * form of the other goal (none: that one is set, and has its own card).
 */
export function ZeroGoalPanel(p: { character: string | null; goal: Loaded<ZeroGoalInfo | null>; saved: number; onSaved: () => void; onOther?: () => void }) {
  const { app } = useStore();
  const quiet = { quiet: true };
  const { goal, saved } = p;
  const [tick, setTick] = useState(0);
  const [editing, setEditing] = useState(false);
  const [detail, setDetail] = useState(false);
  const presets = useLoad(() => engine.goalPresets(market(), p.character), [p.character, saved], { quiet: true, keep: `goal_presets|${p.character}` });
  // The steps alone: after each refresh, and every few minutes.
  const g = goal.data ?? null;
  const steps = useLoad(() => (g ? engine.zeroGoalSteps(market(), p.character, 3) : Promise.resolve([] as GoalStepInfo[])), [p.character, saved, tick, g?.set_at], quiet);
  useEffect(() => {
    const id = setInterval(() => setTick((n) => n + 1), STEPS_EVERY);
    return () => clearInterval(id);
  }, []);
  if (!app) return null;
  const done = () => {
    setEditing(false);
    p.onSaved();
  };
  const ps = presets.data ?? null;
  // Loaded once: a reload (each refresh of the data) keeps the card on
  // screen, the choices being made in its form included.
  const loaded = goal.data !== undefined || !!goal.error;
  // The goal that is likely, in one click: its deadline (or amount), the time chip kept.
  const switchTo = async (l: GoalLongerInfo) => {
    if (g && (await act(() => engine.setZeroGoal(g.character_id, l.target, l.days, g.chip)))) done();
  };

  let body;
  if (editing && ps) {
    body = <GoalForm presets={ps} current={g} onDone={done} onCancel={() => setEditing(false)} onOther={p.onOther} />;
  } else if (g) {
    body = <GoalBody g={g} steps={steps.data && steps.data.length > 0 ? steps.data : g.steps} onSwitch={(l) => void switchTo(l)} />;
  } else if (!loaded || (!ps && presets.loading)) {
    body = <Spinner />;
  } else if (goal.error || (!ps && presets.error)) {
    body = <EmptyLine text={L("L'obiettivo non si può calcolare adesso.", "The goal cannot be worked out right now.")} />;
  } else if (!ps || !ps.character_id) {
    body = <EmptyLine text={L("Serve un personaggio di questo mercato: entra in gioco una volta con l'addon.", "A character of this market is needed: log in once with the addon.")} />;
  } else {
    body = (
      <div class="col" style={{ gap: "10px" }}>
        <div class="dx-callout">
          {L(
            "Scegli un obiettivo: anche partendo da 1 rame, il piano dice quanto è probabile, entro quando, e cosa fare passo per passo.",
            "Choose a goal: even from 1 copper, the plan says how likely it is, by when, and what to do step by step.",
          )}
        </div>
        <div class="caption">{Lf("Per {character}, che ha {gold}.", "For {character}, who has {gold}.", { character: ps.character ?? "", gold: Fmt.coins(ps.gold) })}</div>
        <GoalForm presets={ps} current={null} onDone={done} onOther={p.onOther} />
        <Past presets={ps} />
      </div>
    );
  }
  return (
    <Panel
      class="dx-goal zg-card"
      title={L("Obiettivo da zero", "Goal from nothing")}
      help={goalHelp()}
      helpLabel={L("Su cosa poggia", "What it rests on")}
      trailing={
        g && !editing ? (
          <div class="dx-goal-trail">
            <span class="caption">{Lf("{character}, livello {level}", "{character}, level {level}", { character: g.character, level: g.level })}</span>
            <GoldLink onClick={() => setDetail(true)}>{L("Dettagli", "Details")}</GoldLink>
            <button class="btn link" onClick={() => setEditing(true)}>
              {L("Cambia", "Change")}
            </button>
          </div>
        ) : undefined
      }
    >
      {body}
      {detail && g && <ZeroGoalDetail g={g} presets={ps} onClose={() => setDetail(false)} />}
    </Panel>
  );
}

// ---------------------------------------------------------------- detail

/** The odds day by day as a line, the deadline and the likely day marked. */
function OddsChart(p: { g: ZeroGoalInfo }) {
  const o = p.g.odds;
  if (!o.measurable || o.by_day.length === 0) {
    return <div class="caption">{o.sentence || o.headline}</div>;
  }
  const today = Math.floor(Date.now() / 1000 / DAY);
  // Each point at the end of its day (UTC, as the engine counts them); its
  // date is said from the middle of that day, or east of UTC it would be
  // the next day's.
  const points = o.by_day.map((v, i) => ({ x: (today + i + 1) * DAY, y: v * 100 }));
  const rules = [{ x: p.g.deadline, label: L("Scadenza", "Deadline"), color: "var(--gold)" }];
  if (o.likely_date !== null) rules.push({ x: o.likely_date, label: L("Probabile", "Likely"), color: "var(--profit)" });
  return (
    <div aria-label={L("Grafico della probabilità giorno per giorno", "Chart of the chance day by day")}>
      <TimeChart
        height={190}
        legend={false}
        yZero
        series={[{ name: L("Probabilità", "Chance"), points, color: "var(--gold)", area: true, width: 2, tip: (i) => Lf("{date}: {pct}", "{date}: {pct}", { date: Fmt.day(points[i].x - DAY / 2), pct: Fmt.percent(points[i].y, false, 0) }) }]}
        rules={rules}
        yFormat={(v) => Fmt.percent(v, false, 0)}
      />
      <div class="caption">
        {Lf(
          "Ogni giorno: la probabilità di esserci arrivati entro la sua fine, da {paths} percorsi simulati.",
          "Each day: the chance of having arrived by its end, from {paths} simulated paths.",
          { paths: Fmt.int(o.paths) },
        )}
      </div>
    </div>
  );
}

/** The detail: the odds day by day, the rungs with what, where, how long, the gold and their sources, the levers, the sessions checked. */
export function ZeroGoalDetail(p: { g: ZeroGoalInfo; presets?: GoalPresetsInfo | null; onClose: () => void }) {
  const g = p.g;
  const rows = [...g.checkpoints].sort((a, b) => b.at - a.at);
  return (
    <Dialog onClose={p.onClose} wide>
      <h2>{Lf("{gold} entro {date}", "{gold} by {date}", { gold: g.item_id !== null ? g.name : targetText(g), date: dayIn(g.deadline) })}</h2>
      <div class="caption">
        {Lf("{character}, livello {level}", "{character}, level {level}", { character: g.character, level: g.level })}
        {" · "}
        {Lf("{gold} di {target}", "{gold} of {target}", { gold: Fmt.coins(g.gold), target: targetText(g) })}
        {" · "}
        {Lf("{minutes} al giorno", "{minutes} a day", { minutes: minutesWords(g.minutes) })}
      </div>

      <section class="zg-section">
        <div class="dx-medium">{L("La probabilità giorno per giorno", "The chance day by day")}</div>
        {g.odds.headline && <div class="dx-callout">{g.odds.headline}</div>}
        {g.odds.sentence && <div class="dx-callout">{g.odds.sentence}</div>}
        <OddsChart g={g} />
      </section>

      <section class="zg-section">
        <div class="dx-medium">{L("I gradini", "The rungs")}</div>
        {g.stages.length === 0 ? (
          <div class="caption">{L("Nessun gradino ancora: serve un ritmo misurato.", "No rung yet: a measured pace is needed.")}</div>
        ) : (
          <div class="table-wrap"><table class="data zg-table">
            <thead>
              <tr>
                <th>{L("Gradino", "Rung")}</th>
                <th>{L("Cosa", "What")}</th>
                <th>{L("Dove", "Where")}</th>
                <th class="num">{L("Quanto tempo", "How long")}</th>
                <th class="num">{L("Oro", "Gold")}</th>
                <th>{L("Da dove vengono i numeri", "Where the numbers come from")}</th>
              </tr>
            </thead>
            <tbody>
              {g.stages.map((s) => {
                // A sale made once: its minutes and its gold, not a day's.
                const once = g.activities.some((a) => a.key === s.key && a.repeat === "once");
                return (
                <tr key={s.rung}>
                  <td>
                    <div class="dx-medium">{s.name}</div>
                    <div class="caption">{rungWhen(s)}</div>
                  </td>
                  <td class="selectable">{s.what}</td>
                  <td class="selectable">{s.location || "—"}</td>
                  <td class="num">{s.minutes <= 0 ? "—" : once ? minutesWords(s.minutes) : Lf("{minutes} al giorno", "{minutes} a day", { minutes: minutesWords(s.minutes) })}</td>
                  <td class="num">
                    <div>{s.gold_day === null ? L("si misura", "being measured") : once ? Fmt.coins(s.gold_day) : Lf("{gold} al giorno", "{gold} a day", { gold: Fmt.coins(s.gold_day) })}</div>
                    {s.per_hour > 0 && <div class="caption">{Lf("{gold} l'ora", "{gold} an hour", { gold: Fmt.coins(s.per_hour) })}</div>}
                  </td>
                  <td class="caption selectable">{s.source}</td>
                </tr>
                );
              })}
            </tbody>
          </table></div>
        )}
      </section>

      {g.levers.length > 0 && (
        <section class="zg-section">
          <div class="dx-medium">{L("Cosa cambia la probabilità", "What changes the chance")}</div>
          <div class="col" style={{ gap: "2px" }}>
            {g.levers.map((l) => (
              <div key={`${l.lever}:${l.profession ?? ""}`} class="caption selectable">
                {l.text}
              </div>
            ))}
          </div>
        </section>
      )}

      <section class="zg-section">
        <div class="dx-medium">{L("Le sessioni controllate", "The sessions checked")}</div>
        <div class="dx-callout">{g.realisation.text}</div>
        {rows.length > 0 && (
          <div class="table-wrap"><table class="data zg-table">
            <thead>
              <tr>
                <th>{L("Quando", "When")}</th>
                <th class="num">{L("Minuti previsti", "Minutes planned")}</th>
                <th class="num">{L("Minuti giocati", "Minutes played")}</th>
                <th class="num">{L("Oro previsto", "Gold planned")}</th>
                <th class="num">{L("Oro fatto", "Gold made")}</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((c) => (
                <tr key={c.at}>
                  <td>{Fmt.date(c.at)}</td>
                  <td class="num">{c.planned_minutes > 0 ? minutesWords(c.planned_minutes) : "—"}</td>
                  <td class="num">{minutesWords(c.minutes)}</td>
                  <td class="num">{c.planned === null ? "—" : Fmt.coins(c.planned)}</td>
                  <td class="num" style={{ color: Fmt.signedColor(c.gold) }}>
                    {Fmt.signedCoins(c.gold)}
                  </td>
                </tr>
              ))}
            </tbody>
          </table></div>
        )}
      </section>

      {p.presets && <Past presets={p.presets} />}

      <div class="row" style={{ justifyContent: "flex-end" }}>
        <button class="btn" onClick={p.onClose}>
          {L("Chiudi", "Close")}
        </button>
      </div>
    </Dialog>
  );
}
