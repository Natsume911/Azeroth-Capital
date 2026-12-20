// A goal that is a choice, not a typed number: a profession of a character
// at 300. The engine derives the gold it asks from the path to 300 at
// today's prices (the next stretch, up to the next rank) and funds it in
// stages: what can be sold first, the earning phase with its chance and
// date, then the purchase, the crafts, the rank and its requirement. Shown
// in Today's goal panel (Today.tsx); the Mac's TodayView.swift shows the
// same.

import { L } from "../i18n";
import * as Fmt from "../format";
import { act, store } from "../store";
import { engine, type GoalChoiceInfo, type GoalPhaseInfo, type GoalPlanInfo } from "../generated/engine";
import { Chip, Money } from "../components/ui";

/** The kinds of goal the player picks from. */
export type GoalKind = "gold" | "profession";

/** The colour of a chance by its word. */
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

/**
 * Sets the goal to a profession of a character at 300 by `deadline`. The
 * gold goal goes first (one goal at a time), also from the app's own copy
 * of the settings, which a later change in Settings would write back.
 */
export async function saveProfessionGoal(choice: GoalChoiceInfo, deadline: number): Promise<boolean> {
  if (!(await act(() => engine.setGoal(null, null)))) return false;
  await store.saveSettings({ goal_gold: null, goal_deadline: null });
  return act(() => engine.setProfessionGoal(choice.character_id, choice.profession, deadline));
}

/** A choice in the picker: `Liraen · Incantamento 213 → 300 · prossimo tratto 16g`. */
export function choiceLabel(c: GoalChoiceInfo): string {
  return c.next_gold !== null ? `${c.label} · ${L("prossimo tratto", "next stretch")} ${Fmt.coins(c.next_gold)}` : c.label;
}

/** The profession choices of the picker, as a select (no typed number). */
export function ProfessionPicker(p: { choices: GoalChoiceInfo[]; value: string; onChange: (key: string) => void }) {
  const options = p.choices.filter((c) => c.kind === "profession");
  if (options.length === 0) {
    return <span class="caption">{L("Nessuna professione sotto 300 con un percorso: servono le professioni dei personaggi.", "No profession under 300 with a path: your characters' professions are needed.")}</span>;
  }
  return (
    <select value={p.value} aria-label={L("Professione", "Profession")} onChange={(e) => p.onChange((e.target as HTMLSelectElement).value)}>
      {options.map((c) => (
        <option key={choiceKey(c)} value={choiceKey(c)}>
          {choiceLabel(c)}
        </option>
      ))}
    </select>
  );
}

/** A choice's key in the picker. */
export function choiceKey(c: GoalChoiceInfo): string {
  return `${c.character_id}|${c.profession}`;
}

function Phase(p: { ph: GoalPhaseInfo; n: number; odds: string | null }) {
  const ph = p.ph;
  const gold = ph.gold > 0 && ph.kind !== "earn" && ph.kind !== "sell";
  return (
    <div class="row top" style={{ gap: "10px" }}>
      <span class="caption num" style={{ minWidth: "1.4em", textAlign: "right" }}>
        {p.n}.
      </span>
      <div class="grow col" style={{ gap: "2px" }}>
        <div class="row wrap" style={{ gap: "8px" }}>
          <span class="dx-medium selectable">{ph.title}</span>
          {gold && <Money copper={ph.gold} />}
          {ph.now && <Chip text={L("si fa ora", "doable now")} color="var(--profit)" />}
          {ph.kind === "earn" && p.odds && <Chip text={p.odds} color={wordColor(ph.word)} />}
        </div>
        {ph.detail && <div class="caption selectable">{ph.detail}</div>}
      </div>
    </div>
  );
}

/** The body of a profession goal: the derived gold, the capital rule's
 *  sentence, the phases in order, the notes. */
export function GoalPlanBody(p: { plan: GoalPlanInfo }) {
  const plan = p.plan;
  const odds = plan.earn && plan.earn.odds === "odds" ? plan.earn.headline : null;
  return (
    <div class="dx-goal-body">
      <div class="dx-goal-head selectable">{plan.headline}</div>
      {plan.sentence && <div class="dx-callout">{plan.sentence}</div>}
      {plan.phases.length > 0 && (
        <div class="col" style={{ gap: "8px" }}>
          {plan.phases.map((ph, i) => (
            <Phase key={i} ph={ph} n={i + 1} odds={odds} />
          ))}
        </div>
      )}
      {plan.notes.length > 0 && (
        <div class="dx-goal-notes">
          {plan.notes.map((n, i) => (
            <div key={i} class="dx-caption2">
              {n}
            </div>
          ))}
        </div>
      )}
      <div>
        <button class="btn link dx-link" onClick={() => store.openPath(plan.character_id, plan.profession)}>
          {L("Apri il percorso", "Open the path")}
        </button>
      </div>
    </div>
  );
}

/** What the goal panel's help says of a profession goal. */
export function goalPlanHelp() {
  return (
    <p>
      {L(
        "L'obiettivo in oro di una professione non si scrive: viene dal percorso a 300 ai prezzi di oggi. Il prossimo tratto (fino al prossimo rango) chiede l'oro da tenere da parte per i materiali, le ricette e il rango; con l'oro meno la riserva, se non basta, la fase di guadagno dice quanto guadagnare, con la probabilità e la data dalle tue giornate. Nessun passo che si fa ora costa più di quanto puoi spendere.",
        "A profession's gold target is not typed: it comes from the path to 300 at today's prices. The next stretch (up to the next rank) asks the gold to keep aside for its materials, recipes and rank; with the gold less the reserve, when that is not enough, the earning phase says how much to earn, with the chance and the date from your own days. No step doable now costs more than what you can spend.",
      )}
    </p>
  );
}
