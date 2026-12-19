// The Production page, as the Mac app's CraftingView (Views/CraftingView.swift):
// the plan first (what to buy, craft and sell), then what to do with what you
// own, every recipe last.

import type { ComponentChildren } from "preact";
import { useEffect, useMemo, useState } from "preact/hooks";
import { BadgeCheck, CircleExclamationPoint, ClipboardList, Clock, FlagTriangleRight, FlaskConical, Package, SquareFunction, X } from "lucide-preact";
import { call } from "../bridge";
import { L, locale } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad, useStore } from "../store";
import { engine, type Craft, type LevelingStepInfo, type LevelingViewInfo, type Plan, type RecipeOfferInfo, type StockAdviceInfo } from "../generated/engine";
import { BandFigure, byNum, byText, Chip, Coins, EmptyState, ItemIcon, MetricTile, Money, MoneyField, OutcomeFigure, Panel, Segmented, Select, Spinner, Table, Tabs, TileGrid, Toggle, WarningChips, rangeScale, type Column } from "../components/ui";
import { SaleChips, holdersText, howInGame, howInGameLabel, paidLine, stockDetail, stockLine } from "./DashboardParts";
import "./Crafting.css";

/** Swift's `String.capitalized`: every word with a capital first letter. */
/** What one craft's output fetches where it fetches the most (the profit
 * counts that): at auction, from a merchant when it pays more, or
 * disenchanted by a character of the account when that gives more still. */
function craftRevenue(c: Craft): number {
  if (c.outlet === "disenchant" && c.disenchant_net !== null) return c.disenchant_net;
  return c.outlet === "merchant" && c.merchant_net !== null ? c.merchant_net : c.outlet === "none" ? 0 : c.revenue_net;
}

/** "Disenchanted by Liraen: on average, estimate" (or "observed over 34"). */
function disenchantTitle(who: string | null, observed: number | null): string {
  const basis = observed !== null ? L(`in media, osservato su ${observed} tuoi disincanti`, `on average, observed over ${observed} of your disenchants`) : L("in media, stima dalle regole del gioco", "on average, an estimate from the game's rules");
  return who ? L(`Lo disincanta ${who}: ${basis}.`, `${who} disenchants it: ${basis}.`) : L(`Da disincantare: ${basis}.`, `To disenchant: ${basis}.`);
}

function capitalized(s: string): string {
  return s.toLowerCase().replace(/(^|[^\p{L}\p{N}])(\p{L})/gu, (_, a: string, b: string) => a + b.toUpperCase());
}

type CraftTab = "planner" | "stock" | "lab" | "path" | "recipes";

/** Each tab's longer note, behind the "?" beside the tabs. */
function tabHelp(tab: CraftTab): ComponentChildren {
  switch (tab) {
    case "planner":
      return L(
        "Il piano condivide budget e scorte tra le ricette, riduce il prezzo atteso man mano che aumenti l'offerta e non supera la tua quota del volume giornaliero. Compra e vendi sempre manualmente in gioco.",
        "The plan shares budget and stock between recipes, lowers the expected price as you add supply and never exceeds your share of daily volume. Always buy and sell manually in game.",
      );
    case "stock":
      return L(
        "Somma le scorte di tutti i personaggi di questa casa d'aste. Una creazione è consigliata solo se rende almeno 50 argento e il 3% più che vendere i materiali, entro due giorni di vendite (un'asta lunga) e i tempi di ricarica. Le creazioni condividono i reagenti: per un piano completo usa la scheda Piano. Incassi: quello che resta dopo il taglio della casa d'aste.",
        "Adds up the stock of every character of this auction house. A craft is advised only when it beats selling the materials by at least 50 silver and 3%, within two days of sales (one long auction) and cooldowns. Crafts share reagents: for a complete plan use the Plan tab. Takings: what is left after the auction house cut.",
      );
    case "recipes":
      return L(
        "Le ricette in vendita qui che un tuo personaggio può imparare: quanto costano, quanto rende una creazione ai prezzi di oggi e in quanto tempo si ripagano vendendo la tua parte delle vendite del prodotto (un decimo). Passa il mouse sul giudizio per il perché.",
        "The recipes on sale here that a character of yours can learn: what they cost, what one craft earns at today's prices, and how soon they pay for themselves selling your share of the product's sales (a tenth). Hover the verdict for the reason.",
      );
    default:
      return null;
  }
}

export function CraftingPage() {
  const { nav } = useStore();
  const tab: CraftTab = (["lab", "stock", "recipes", "path"] as string[]).includes(nav.craftingTab) ? (nav.craftingTab as CraftTab) : "planner";
  const characterId = nav.craftingCharacter;
  return (
    <div class={`page cr-page ${tab === "planner" ? "" : "fill"}`}>
      {/* The plan first: what to buy, craft and sell; then what to do with
          what you own; every recipe last. */}
      <Tabs<CraftTab>
        class="cr-tabs"
        value={tab}
        tabs={[
          { value: "planner", label: L("Piano", "Plan") },
          { value: "stock", label: L("Le tue scorte", "Your stock") },
          { value: "lab", label: L("Tutte le ricette", "All recipes") },
          { value: "path", label: L("Percorso a 300", "Path to 300") },
          { value: "recipes", label: L("Ricette da comprare", "Recipes to buy") },
        ]}
        onChange={(v) => store.setNav({ craftingTab: v })}
        help={tabHelp(tab)}
        trailing={<CharacterPicker value={characterId} onChange={(id) => store.setNav({ craftingCharacter: id })} />}
      />
      {tab === "lab" ? <Lab characterId={characterId} /> : tab === "planner" ? <Planner characterId={characterId} /> : tab === "recipes" ? <RecipesToBuy /> : tab === "path" ? <PathTo300 characterId={characterId} /> : <StockAdvice />}
    </div>
  );
}

// ------------------------------------------------------------ character

/** The characters to choose from; none means everyone (or, on the
    Character page, the one played last). */
export function CharacterPicker(p: { value: string | null; onChange: (id: string | null) => void; noneLabel?: string }) {
  const characters = useLoad(() => engine.characters(), [], { quiet: true });
  const list = characters.data ?? [];
  const options: { value: string; label: string }[] = [
    { value: "", label: p.noneLabel ?? L("Tutti i personaggi", "All characters") },
    ...list.map((c) => ({ value: c.id, label: c.name })),
  ];
  // A character not (or no longer) in the list still shows by its id.
  if (p.value && !list.some((c) => c.id === p.value)) options.push({ value: p.value, label: p.value });
  return (
    <label class="row cr-picker">
      <span class="muted">{L("Personaggio", "Character")}</span>
      <Select value={p.value ?? ""} options={options} onChange={(v) => p.onChange(v === "" ? null : v)} width={210} />
    </label>
  );
}

// ------------------------------------------------------------------ lab

function Lab(p: { characterId: string | null }) {
  const view = useLoad(() => engine.crafting(market(), p.characterId), [p.characterId]);
  const [profession, setProfession] = useState("");
  const [knownOnly, setKnownOnly] = useState(true);
  const [selection, setSelection] = useState<number | null>(null);

  const filtered = useMemo(
    () => (view.data?.crafts ?? []).filter((c) => (!knownOnly || c.known) && (profession === "" || c.profession === profession)),
    [view.data, knownOnly, profession],
  );
  const selected = selection === null ? undefined : filtered.find((c) => c.spell_id === selection);

  const columns: Column<Craft>[] = [
    {
      key: "name",
      title: L("Ricetta", "Recipe"),
      sort: byText((c) => c.name),
      render: (c) => (
        <span class="row cr-recipe" title={c.name}>
          {c.known && <BadgeCheck size={13} class="profit" aria-label={L("Ricetta nota", "Known recipe")} />}
          <span class="cr-ellipsis">{c.name}</span>
        </span>
      ),
    },
    { key: "cost", title: L("Costo", "Cost"), num: true, sort: byNum((c) => (c.complete ? c.cost : null)), render: (c) => (c.complete ? <Coins copper={c.cost} /> : "—") },
    {
      key: "revenue",
      title: L("Ricavo netto", "Net revenue"),
      num: true,
      sort: byNum((c) => craftRevenue(c)),
      render: (c) => (
        <span>
          <Coins copper={craftRevenue(c)} />
          {c.outlet === "merchant" && <span class="faint small"> {L("(mercante)", "(merchant)")}</span>}
          {c.outlet === "disenchant" && (
            <span class="faint small" title={disenchantTitle(c.disenchanter, c.disenchant_observed)}>
              {" "}
              {L("(da disincantare)", "(to disenchant)")}
            </span>
          )}
        </span>
      ),
    },
    { key: "profit", title: L("Profitto", "Profit"), num: true, sort: byNum((c) => c.profit), render: (c) => <Money copper={c.profit} signed /> },
    { key: "margin", title: L("Margine", "Margin"), num: true, width: 70, sort: byNum((c) => c.margin), render: (c) => Fmt.ratio(c.margin) },
    { key: "daily", title: L("Al giorno", "Per day"), num: true, sort: byNum((c) => c.daily_potential), render: (c) => <Coins copper={c.daily_potential} /> },
    {
      key: "notes",
      title: L("Note", "Notes"),
      render: (c) => (
        <span class="cr-chips">
          <WarningChips codes={c.warnings} />
        </span>
      ),
    },
  ];

  return (
    <div class="cr-lab">
      <div class="row wrap cr-filters">
        <label class="row cr-picker">
          <span class="muted">{L("Professione", "Profession")}</span>
          <Select
            value={profession}
            width={170}
            options={[{ value: "", label: L("Tutte", "All") }, ...(view.data?.professions ?? []).map((x) => ({ value: x, label: capitalized(x) }))]}
            onChange={setProfession}
          />
        </label>
        <Toggle checked={knownOnly} onChange={setKnownOnly} label={L("Solo ricette note", "Known recipes only")} />
        <div class="grow" />
        {view.loading && <Spinner />}
      </div>
      <div class={`cr-lab-body ${selection !== null ? "with-detail" : ""}`}>
        <div class="card cr-table-card">
          {filtered.length === 0 ? (
            view.loading && !view.data ? (
              <div class="empty">
                <Spinner />
              </div>
            ) : (
              <EmptyState
                icon={FlaskConical}
                title={L("Nessuna ricetta da mostrare", "No crafts to show")}
                message={L(
                  "Servono prezzi del mercato e ricette: aggiorna il mercato e apri le professioni in gioco (poi /reload e importa).",
                  "Market prices and recipes are needed: refresh the market and open your professions in game (then /reload and import).",
                )}
              />
            )
          ) : (
            <Table rows={filtered} columns={columns} rowKey={(c) => c.spell_id} selected={selection} onRow={(c) => setSelection(selection === c.spell_id ? null : c.spell_id)} />
          )}
        </div>
        {/* The recipe's detail opens beside the table, as the Mac's inspector. */}
        {selection !== null && (
          <aside class="card cr-detail">
            <button class="btn icon cr-close" title={L("Chiudi", "Close")} aria-label={L("Chiudi", "Close")} onClick={() => setSelection(null)}>
              <X size={16} />
            </button>
            {selected ? (
              <CraftDetail craft={selected} />
            ) : (
              <EmptyState
                icon={ClipboardList}
                title={L("Dettaglio ricetta", "Recipe detail")}
                message={L("Seleziona una ricetta per vedere il costo di ogni reagente e da dove conviene comprarlo.", "Select a recipe to see each reagent's cost and where to buy it.")}
              />
            )}
          </aside>
        )}
      </div>
    </div>
  );
}

function CraftDetail(p: { craft: Craft }) {
  const craft = p.craft;
  const row = (label: string, value: ComponentChildren) => (
    <div class="row cr-kv">
      <span class="muted grow">{label}</span>
      <span class="num">{value}</span>
    </div>
  );
  return (
    <div class="col cr-detail-body">
      <div class="cr-detail-title">{craft.name}</div>
      <div class="caption">{`${capitalized(craft.profession)} · ${L("produce", "makes")} ${Fmt.number(craft.expected_yield, 1)}× ${craft.product_name}`}</div>
      <Panel title={L("Reagenti", "Reagents")} class="cr-inner">
        <div class="col cr-tight">
          {craft.reagents.map((r) => (
            <div class="row cr-kv" key={r.item_id}>
              <span class="num cr-q">{r.quantity}×</span>
              <span class="grow cr-wrap">
                {r.name}
                {r.source === "vendor" && <span class="cr-tag">{L("mercante", "vendor")}</span>}
              </span>
              <Coins copper={r.total_cost} />
            </div>
          ))}
        </div>
        <div class="cr-divider" />
        <div class="row cr-kv strong">
          <span class="grow">{L("Costo totale", "Total cost")}</span>
          <Coins copper={craft.cost} />
        </div>
      </Panel>
      <Panel title={L("Conti di una creazione", "Craft economics")} class="cr-inner">
        <div class="col cr-tight">
          {row(L("Prezzo di vendita unitario", "Unit sale price"), <Coins copper={craft.sale_unit} />)}
          <span title={Fmt.GLOSSARY.deposito()}>{row(L("Deposito perso atteso", "Expected deposit loss"), <Coins copper={craft.expected_deposit_loss} />)}</span>
          {row(L("Incassi all'asta (dopo il taglio della casa d'aste)", "Takings at auction (after the auction house cut)"), <Coins copper={craft.revenue_net} />)}
          {craft.merchant_net !== null && row(L("Dal mercante", "From a merchant"), <Coins copper={craft.merchant_net} />)}
          {craft.disenchant_net !== null && (
            <span title={disenchantTitle(craft.disenchanter, craft.disenchant_observed)}>
              {row(
                craft.disenchant_observed !== null
                  ? L(`Disincantato (in media, osservato su ${craft.disenchant_observed})`, `Disenchanted (on average, observed over ${craft.disenchant_observed})`)
                  : L("Disincantato (in media, stima)", "Disenchanted (on average, estimate)"),
                <Coins copper={craft.disenchant_net} />,
              )}
            </span>
          )}
          {row(L("Probabilità di vendita", "Sell-through"), Fmt.ratio(craft.sell_through))}
          {row(L("Venduti al giorno", "Sold per day"), Fmt.salesLine(craft.sold_per_day))}
        </div>
        <div class="cr-divider" />
        <div class="row cr-kv strong">
          <span class="grow">
            {L("Profitto per creazione", "Profit per craft")}
            {craft.outlet === "merchant" && <span class="faint small"> {L("· venduto al mercante", "· sold to a merchant")}</span>}
            {craft.outlet === "disenchant" && (
              <span class="faint small">
                {" "}
                {craft.disenchanter ? L(`· da disincantare (${craft.disenchanter})`, `· to disenchant (${craft.disenchanter})`) : L("· da disincantare", "· to disenchant")}
              </span>
            )}
          </span>
          <Money copper={craft.profit} signed />
        </div>
      </Panel>
      {craft.warnings.some((w) => w !== "estimated_prices") && <WarningChips codes={craft.warnings} />}
    </div>
  );
}

// -------------------------------------------------------------- planner

function Planner(p: { characterId: string | null }) {
  const { app, nav } = useStore();
  const [budget, setBudget] = useState<number | null>(null);
  const [includeBank, setIncludeBank] = useState(true);
  // Built again when the data or the character change, or on "Build plan".
  const plan = useLoad(() => engine.productionPlan(market(), p.characterId, budget, includeBank), [p.characterId]);
  const pl = plan.data;
  // What the reserve keeps aside: the plan may spend the rest of the gold (or
  // of the budget), `cash_available` = gold × (1 − reserve).
  const reserve = store.settings()?.planner_reserve ?? 0.25;
  const kept = pl && reserve > 0 && reserve < 1 ? Math.round((pl.cash_available * reserve) / (1 - reserve)) : 0;
  // A recipe opened from another page (Today's plan): its row shown and marked.
  const focus = nav.craftingFocus;
  useEffect(() => {
    if (focus === null || !pl) return;
    const row = document.querySelector(`[data-spell="${focus}"]`);
    row?.scrollIntoView({ block: "center" });
    const t = setTimeout(() => store.setNav({ craftingFocus: null }), 4000);
    return () => clearTimeout(t);
  }, [focus, pl]);
  // The bars of the plan's crafts on one scale.
  const craftScale = rangeScale((pl?.crafts ?? []).map((c) => c.outcome));
  // When the plan on screen was built.
  const [builtAt, setBuiltAt] = useState<string | null>(null);
  useEffect(() => {
    if (pl) setBuiltAt(new Date().toLocaleTimeString(locale(), { hour: "2-digit", minute: "2-digit" }));
  }, [pl]);

  const exportCSV = () =>
    void act(async () => {
      const csv = await engine.productionPlanCsv(market(), p.characterId, budget, includeBank);
      const saved = await call<boolean>("app.save_text", { name: L("lista-della-spesa.csv", "shopping-list.csv"), text: csv });
      if (saved) store.notice(L("Lista esportata.", "List exported."));
    });

  const copy = (x: Plan) => {
    const text = x.shopping.map((s) => `${s.quantity}x ${s.name} — ${Fmt.money(s.cost)}`).join("\n");
    void act(async () => {
      await copyText(text);
      store.notice(L("Lista copiata.", "List copied."));
    });
  };

  return (
    <>
      {/* The budget, the stock it may use, and the button that builds the plan, side by side. */}
      <div class="row wrap cr-planner-bar">
        <MoneyField value={budget} onChange={setBudget} placeholder={L("Budget (vuoto = tutto l'oro)", "Budget (empty = all gold)")} width={230} />
        <span
          title={L(
            "Conta anche ciò che hai in banca, nella posta e gli acquisti in arrivo, come l'esportazione per il gioco.",
            "Also count what is in the bank, in the mail and purchases on their way, as the export to the game does.",
          )}
        >
          <Toggle checked={includeBank} onChange={setIncludeBank} label={L("Usa banca e posta", "Use bank and mail")} />
        </span>
        <button class="btn primary" onClick={() => plan.reload()}>
          {L("Calcola piano", "Build plan")}
        </button>
        {plan.loading && <Spinner />}
      </div>
      {pl ? (
        <>
          <TileGrid>
            <MetricTile
              title={L("Puoi spendere", "You can spend")}
              value={<Coins copper={pl.cash_available} />}
              detail={kept > 0 ? L(`${Fmt.coins(kept)} restano da parte (riserva)`, `${Fmt.coins(kept)} kept aside (reserve)`) : L("niente resta da parte", "nothing kept aside")}
              help={Fmt.GLOSSARY.riserva()}
            />
            <MetricTile title={L("Il piano spende", "The plan spends")} value={pl.cash_needed > 0 ? <Coins copper={pl.cash_needed} /> : <Coins copper={0} />} />
            <MetricTile title={L("Guadagno previsto", "Expected gain")} value={<BandFigure o={pl.outcome} fallback={pl.expected_profit} />} detail={Fmt.ownTag(pl.outcome) ?? undefined} />
          </TileGrid>
          {builtAt && <div class="caption">{L(`Piano calcolato alle ${builtAt}.`, `Plan built at ${builtAt}.`)}</div>}
          {pl.crafts.length > 0 && <Cycle plan={pl} />}
          <Panel title={L("Produzione", "Production")}>
            <div class="col cr-lines">
              {pl.crafts.map((c) => (
                <div class={`cr-line cr-craft-line ${focus === c.spell_id ? "cr-focus" : ""}`} key={c.spell_id} data-spell={c.spell_id}>
                  <span class="num cr-qty" style={{ width: "44px" }}>
                    {c.crafts}×
                  </span>
                  <div class="grow cr-craft-name">
                    <span class="cr-ellipsis" title={c.name}>
                      {c.name}
                    </span>
                    <Chip text={Fmt.purpose("earn").text} color={Fmt.purpose("earn").color} title={Fmt.purpose("earn").title} />
                    {c.outlet === "disenchant" && (
                      <Chip
                        text={L("da disincantare", "to disenchant")}
                        color="var(--purpose-deal)"
                        title={
                          c.disenchanter
                            ? L(
                                `Lo disincanta ${c.disenchanter}: rende in media più che venderlo. Polveri, essenze e frammenti si vendono all'asta.`,
                                `${c.disenchanter} disenchants it: on average it gives more than selling it. The dust, essences and shards sell at auction.`,
                              )
                            : L("Disincantato rende in media più che venderlo.", "Disenchanted it gives more than selling it, on average.")
                        }
                      />
                    )}
                    <LimitChip limit={c.limit} />
                    <SellDaysChip days={c.sell_days} text={c.sell_text} />
                    {c.event_note && <EventNote text={c.event_note} inline />}
                  </div>
                  <span class="caption cr-spend">
                    {L("spendi ", "spend ")}
                    <Coins copper={c.cash} />
                  </span>
                  <OutcomeFigure o={c.outcome} fallback={c.expected_profit} loss scale={craftScale} />
                </div>
              ))}
            </div>
            {pl.crafts.length === 0 && <div class="muted">{L("Niente da produrre con questi vincoli.", "Nothing to craft with these constraints.")}</div>}
            {pl.notes.length > 0 && (
              <div class="col cr-notes">
                {pl.notes.map((n, i) => (
                  <div class="caption" key={i}>
                    {"· " + n}
                  </div>
                ))}
              </div>
            )}
          </Panel>
          <Panel
            title={L("Lista della spesa", "Shopping list")}
            trailing={
              <div class="row cr-actions">
                <button class="btn small" onClick={() => copy(pl)}>
                  {L("Copia", "Copy")}
                </button>
                <button class="btn small" onClick={exportCSV}>
                  {L("CSV…", "CSV…")}
                </button>
                <button
                  class="btn small"
                  title={app?.demo ? L("In modalità demo non si scrive nulla nel gioco.", "Demo mode writes nothing to the game.") : undefined}
                  onClick={() => void act(() => call("app.export_addon_data", { character_id: p.characterId }))}
                >
                  {L("Esporta all'addon", "Export to addon")}
                </button>
              </div>
            }
          >
            <div class="col cr-lines">
              {pl.shopping.map((s) => (
                <div class="cr-line" key={s.item_id}>
                  <span class="num cr-qty" style={{ width: "60px" }}>
                    {s.quantity}×
                  </span>
                  <div class="grow">
                    <div class="row" style={{ gap: "6px" }}>
                      {s.name}
                      {s.from_vendor && <span class="cr-tag">{L("mercante", "vendor")}</span>}
                      <Chip text={Fmt.purpose("earn").text} color={Fmt.purpose("earn").color} title={Fmt.purpose("earn").title} />
                    </div>
                    {s.used_for.length > 0 && <div class="caption">{L("per ", "for ") + s.used_for.slice(0, 3).join(", ")}</div>}
                    {s.event_note && <EventNote text={s.event_note} />}
                  </div>
                  <Coins copper={s.cost} />
                </div>
              ))}
            </div>
            {pl.shopping.length === 0 && <div class="muted">{L("Hai già tutto quello che serve.", "You already have everything.")}</div>}
          </Panel>
          <StockPanel plan={pl} />
        </>
      ) : (
        <EmptyState
          icon={SquareFunction}
          title={L("Pianificatore di produzione", "Production planner")}
          message={L("Indica il budget e calcola: il piano usa solo ricette che conosci.", "Set a budget and build: the plan only uses recipes you know.")}
        />
      )}
    </>
  );
}

/** Text to the clipboard; the older way when the web view refuses the new one. */
async function copyText(text: string) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    const area = document.createElement("textarea");
    area.value = text;
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand("copy");
    area.remove();
    if (!ok) throw new Error(L("Impossibile copiare negli appunti.", "Could not copy to the clipboard."));
  }
}

/** What cut a batch short, as its chip (`poco oro`, `ricarica`); none for any other reason. */
function LimitChip(p: { limit: string | null }) {
  const chip = Fmt.limitChip("whole", p.limit);
  return chip ? <Chip text={chip.text} color={chip.color} /> : null;
}

/** How long the batch takes to sell behind the units on sale, the engine's sentence as its tooltip. */
function SellDaysChip(p: { days: number | null; text: string | null }) {
  const chip = Fmt.sellDaysChip(p.days);
  return chip ? <Chip text={chip.text} color={chip.color} title={p.text ?? undefined} /> : null;
}

/** An event that moves the item's price; `inline` beside a name, cut to the room left. */
function EventNote(p: { text: string; inline?: boolean }) {
  return (
    <div class={`row cr-event ${p.inline ? "inline" : ""}`} title={p.text}>
      <FlagTriangleRight size={12} />
      <span class={p.inline ? "cr-ellipsis" : undefined}>{p.text}</span>
    </div>
  );
}

/** The plan as three steps, one line each; how each is done in game behind the "?". */
function Cycle(p: { plan: Plan }) {
  const pl = p.plan;
  const buying = pl.shopping.filter((s) => !s.from_vendor).length;
  const vendor = pl.shopping.filter((s) => s.from_vendor).length;
  const crafts = pl.crafts.reduce((n, c) => n + c.crafts, 0);
  const need = Fmt.coins(Math.max(0, pl.cash_needed));
  return (
    <Panel title={L("Il giro: compra, crea, vendi", "The cycle: buy, craft, sell")} help={howInGame()} helpLabel={howInGameLabel()}>
      <div class="col cr-steps">
        <Step
          n={1}
          title={L("Compra i reagenti", "Buy the reagents")}
          summary={L(`${buying} all'asta` + (vendor > 0 ? `, ${vendor} dal mercante` : "") + ` · spendi ${need}`, `${buying} at the auction house` + (vendor > 0 ? `, ${vendor} from a vendor` : "") + ` · spend ${need}`)}
        />
        <Step
          n={2}
          title={L("Crea", "Craft")}
          summary={
            L(`${crafts} ${crafts === 1 ? "creazione" : "creazioni"}: `, `${crafts} ${crafts === 1 ? "craft" : "crafts"}: `) +
            pl.crafts
              .slice(0, 3)
              .map((c) => `${c.crafts}× ${c.name}`)
              .join(", ")
          }
        />
        <Step
          n={3}
          title={L("Vendi", "Sell")}
          summary={L(`Guadagno previsto ${Fmt.compactCoins(Fmt.median(pl.outcome, pl.expected_profit), true)} · prezzo già scritto in gioco`, `Expected gain ${Fmt.compactCoins(Fmt.median(pl.outcome, pl.expected_profit), true)} · price written in game`)}
          hint={Fmt.outcomeTip(pl.outcome, pl.expected_profit).join("\n")}
        />
      </div>
    </Panel>
  );
}

/** A step of the cycle: its number, its name, one line of summary (`hint`: that line's tooltip). */
function Step(p: { n: number; title: string; summary: string; hint?: string }) {
  return (
    <div class="cr-step">
      <span class="cr-step-n num">{p.n}</span>
      <div class="cr-step-head">
        <span class="cr-step-title">{p.title}</span>
        <span class="caption" title={p.hint}>
          {p.summary}
        </span>
      </div>
    </div>
  );
}

/** What the plan takes from what the character owns, and how fresh that
    inventory is: a bank seen days ago may no longer hold those reagents. */
function StockPanel(p: { plan: Plan }) {
  const pl = p.plan;
  return (
    <Panel
      title={L("Dalle tue scorte", "From your stock")}
      help={L(
        "Borse, banca e posta si aggiornano quando l'addon le vede: apri banca e posta in gioco, poi /reload.",
        "Bags, bank and mail update when the addon sees them: open the bank and the mailbox in game, then /reload.",
      )}
    >
      <div class="row wrap cr-seen">
        {pl.character_name && <span class="cr-seen-name">{pl.character_name}</span>}
        {pl.stock_seen.map((s) => (
          <span key={s.section} class="row cr-seen-item" style={{ color: s.at === null ? "var(--caution)" : "var(--secondary)" }}>
            {s.at === null ? <CircleExclamationPoint size={12} /> : <Clock size={12} />}
            {Fmt.location(s.section) + ": " + (s.at !== null ? Fmt.age(s.at) : L("mai vista", "never seen"))}
          </span>
        ))}
      </div>
      {pl.from_stock.length === 0 && <div class="muted">{L("Il piano non usa nulla delle tue scorte.", "The plan uses nothing from your stock.")}</div>}
      {pl.from_stock.length > 0 && (
        <div class="col cr-lines">
          {pl.from_stock.map((s) => (
            <div class="cr-line" key={s.item_id}>
              <span class="num cr-qty" style={{ width: "60px" }}>
                {s.quantity}×
              </span>
              <span class="grow">{s.name}</span>
            </div>
          ))}
        </div>
      )}
    </Panel>
  );
}

// ---------------------------------------------------------------- stock

/** Every material the characters own, with its best use. */
function StockAdvice() {
  const advice = useLoad(() => engine.stockAdvice(market()), []);
  const rows = advice.data ?? [];
  // What the sales bring, on one scale for the whole table.
  const scale = rangeScale(rows.map((a) => a.outcome));
  const columns: Column<StockAdviceInfo>[] = [
    {
      key: "name",
      title: L("Materiale", "Material"),
      sort: byText((a) => a.name),
      render: (a) => {
        const holders = holdersText(a);
        // The market value only in the tooltip: one figure per stack, its takings.
        const worth = L(`Valore di mercato: ${Fmt.coins(a.value)}`, `Market value: ${Fmt.coins(a.value)}`);
        return (
          <div class="cr-material cr-ellipsis" title={[a.name, holders, worth].filter((x) => !!x).join("\n")}>
            {a.name}
            {holders && <span class="cr-holders">{` · ${holders}`}</span>}
          </div>
        );
      },
    },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 64, sort: byNum((a) => a.quantity), render: (a) => a.quantity },
    {
      key: "action",
      title: L("Consiglio", "Advice"),
      sort: byText((a) => Fmt.stockAction(a.action)),
      render: (a) => (
        <span class="cr-action">
          <Chip text={Fmt.stockAction(a.action)} color={Fmt.stockColor(a.action)} />
          {a.action === "sell" && <SaleChips duration={a.duration_hours} speed={a.speed} />}
        </span>
      ),
    },
    {
      // The advice in one line, the whole sentence (the band in words, whether waiting pays) as its tooltip.
      key: "detail",
      title: L("Cosa fare", "What to do"),
      // What the units held were bought for, beside what they net today, under it.
      render: (a) => {
        const paid = paidLine(a);
        return (
          <div class="cr-advice" title={paid ? `${stockDetail(a)}\n${paid}` : stockDetail(a)}>
            {stockLine(a, true)}
            {paid && <div class="caption muted">{paid}</div>}
          </div>
        );
      },
    },
    {
      key: "sell",
      title: L("Incassi (dopo il taglio)", "Takings (after the cut)"),
      help: Fmt.GLOSSARY.taglio(),
      num: true,
      sort: byNum((a) => (a.action === "sell" && a.outcome ? Fmt.median(a.outcome, a.sell_net ?? 0) : a.sell_net)),
      // A sale at auction with its band and bar; any other row what a sale would bring, a point in grey.
      render: (a) =>
        a.action === "sell" && a.outcome ? (
          <OutcomeFigure o={a.outcome} fallback={a.sell_net ?? a.value} signed={false} scale={scale} />
        ) : a.sell_net !== null ? (
          <span class="muted">
            <OutcomeFigure o={null} fallback={a.sell_net} signed={false} point tip={false} />
          </span>
        ) : (
          "—"
        ),
    },
  ];
  let body: ComponentChildren;
  if (rows.length > 0) {
    body = (
      <div class="card cr-table-card">
        <Table rows={rows} columns={columns} rowKey={(a) => a.item_id} />
      </div>
    );
  } else if (advice.loading && !advice.data) {
    body = (
      <div class="empty">
        <Spinner />
      </div>
    );
  } else {
    body = (
      <EmptyState
        icon={Package}
        title={L("Nessuna scorta da valutare", "No stock to assess")}
        message={L(
          "Importa i personaggi con l'addon (borse, banca e posta) e aggiorna il mercato: qui comparirà, per ogni materiale, se conviene usarlo in una creazione, venderlo o tenerlo.",
          "Import your characters with the addon (bags, bank and mail) and refresh the market: for each material you will see whether to craft it, sell it or keep it.",
        )}
      />
    );
  }
  return <div class="cr-stock">{body}</div>;
}

// -------------------------------------------------------- recipes to buy

const VERDICT_COLOR: Record<string, string> = {
  good: "var(--profit)",
  slow: "var(--caution)",
  bad: "var(--loss)",
  unknown: "var(--secondary)",
  known: "var(--secondary)",
};

function verdictLabel(v: string): string {
  switch (v) {
    case "good":
      return L("Conviene", "Worth it");
    case "slow":
      return L("Lenta", "Slow");
    case "bad":
      return L("Non conviene", "Not worth it");
    case "known":
      return L("Già nota", "Known");
    default:
      return L("Da capire", "Unclear");
  }
}

/** Where a recipe's price comes from, under it: the merchant (and how many
 *  it had), the trainer, the auction house; a Favor cost alone, never as
 *  gold. Every source is in the cell's tooltip. */
function RecipePrice(p: { o: RecipeOfferInfo }) {
  const o = p.o;
  const where =
    o.source === "merchant"
      ? `${o.merchant}${o.merchant_left !== null ? L(` · ne aveva ${o.merchant_left}`, ` · ${o.merchant_left} left`) : ""}`
      : o.source === "trainer"
        ? L("dall'istruttore", "from the trainer")
        : o.source === "favor"
          ? o.favor_merchant
          : L(`all'asta · ${o.auctions} in vendita`, `at auction · ${o.auctions} on sale`);
  return (
    <div class="col" style={{ gap: "1px", alignItems: "flex-end" }} title={o.sources.join("\n")}>
      {o.source === "favor" ? <span class="num">{L(`Favor ${o.favor ?? 0}`, `Favor ${o.favor ?? 0}`)}</span> : <Coins copper={o.price} />}
      <span class="caption">{where}</span>
    </div>
  );
}

/** Recipes as investments: every recipe item on sale here (at the auction
 *  house, or at a merchant the addon saw, for gold or Favor) that a
 *  character of the account could learn, with what it costs and in how
 *  long it pays for itself. The same rule as the addon's tooltip on a
 *  recipe item. */
function RecipesToBuy() {
  const { app } = useStore();
  const offers = useLoad(() => engine.recipeOffers(market()), []);
  const [all, setAll] = useState(false);
  const rows = (offers.data ?? []).filter((o) => all || o.verdict === "good" || o.verdict === "slow");
  const columns: Column<RecipeOfferInfo>[] = [
    {
      key: "item",
      title: L("Ricetta", "Recipe"),
      sort: byText((o) => o.recipe),
      render: (o) => (
        <div class="col" style={{ gap: "2px" }}>
          <span class="row" style={{ gap: "8px" }}>
            <ItemIcon icon={o.icon} quality={o.quality} size={22} />
            <a onClick={() => store.openItem(o.item_id)}>{o.recipe}</a>
          </span>
          <span class="caption">
            {Fmt.profession(o.profession)}
            {o.skill !== null ? ` · ${L("abilità", "skill")} ${o.skill}` : ""} · {o.product_name}
          </span>
        </div>
      ),
    },
    {
      key: "price",
      title: L("Prezzo", "Price"),
      num: true,
      sort: byNum((o) => (o.source === "favor" ? null : o.price)),
      render: (o) => <RecipePrice o={o} />,
      help: L(
        "Il prezzo più basso in oro: all'asta, da un mercante visto dall'addon o dall'istruttore. Una ricetta che si compra solo a Favor dice il suo costo in Favor, mai in oro.",
        "The lowest gold price: at auction, from a merchant the addon saw, or from the trainer. A recipe bought only with Favor says its cost in Favor, never in gold.",
      ),
    },
    { key: "profit", title: L("Profitto a creazione", "Profit a craft"), num: true, sort: byNum((o) => o.profit), render: (o) => (o.profit === null ? "—" : <Money copper={o.profit} signed />) },
    { key: "sold", title: L("Venduti/giorno", "Sold/day"), num: true, sort: byNum((o) => o.sold_per_day), render: (o) => Fmt.sales(o.sold_per_day) },
    { key: "back", title: L("Si ripaga in", "Pays back in"), num: true, sort: byNum((o) => o.days_to_pay_back), render: (o) => (o.crafts_to_pay_back === null ? "—" : `${o.crafts_to_pay_back} ${o.crafts_to_pay_back === 1 ? L("creazione", "craft") : L("creazioni", "crafts")}${o.days_to_pay_back !== null ? ` · ${Fmt.days(o.days_to_pay_back)}` : ""}`) },
    {
      key: "who",
      title: L("Chi", "Who"),
      render: (o) => (
        <span class="caption" title={o.later.length ? L(`Più avanti: ${o.later.join(", ")}`, `Later: ${o.later.join(", ")}`) : undefined}>
          {o.learners.length ? o.learners.join(", ") : o.later.length ? L(`più avanti: ${o.later.join(", ")}`, `later: ${o.later.join(", ")}`) : o.known_by.join(", ")}
        </span>
      ),
    },
    {
      key: "verdict",
      title: L("Giudizio", "Verdict"),
      sort: byText((o) => o.verdict),
      render: (o) => (
        <span title={[o.reason, ...o.sources].join("\n")}>
          <Chip text={verdictLabel(o.verdict)} color={VERDICT_COLOR[o.verdict]} />
        </span>
      ),
    },
  ];
  return (
    <div class="col" style={{ gap: "var(--gap)", minHeight: 0, flex: 1 }}>
      <div class="row">
        <Toggle checked={all} onChange={setAll} label={L("Anche quelle che non convengono", "Also those not worth it")} />
      </div>
      <div class="card" style={{ flex: 1, minHeight: 0, display: "flex" }}>
        {rows.length ? (
          <Table rows={rows} columns={columns} rowKey={(o) => o.item_id} />
        ) : offers.loading ? (
          <EmptyState icon={FlaskConical} title={L("Cerco le ricette in vendita…", "Looking for recipes on sale…")} />
        ) : (
          <div
            class="empty"
            title={L(
              "Qui compaiono le ricette, gli schemi e le formule in vendita in questa casa, o dai mercanti che l'addon ha visto, che un tuo personaggio può usare. Servono il catalogo delle ricette (si scarica da solo) e i tuoi personaggi con le loro professioni (dall'addon o da Battle.net).",
              "Here appear the recipes, patterns and formulas on sale in this house, or at the merchants the addon saw, that a character of yours can use. It needs the recipe catalogue (downloaded by itself) and your characters with their professions (from the addon or Battle.net).",
            )}
          >
            <FlaskConical size={34} strokeWidth={1.5} />
            <div class="e-title">{L("Nessuna ricetta da comprare", "No recipe to buy")}</div>
            <div class="e-text">{L("Servono le professioni dei personaggi.", "Your characters' professions are needed.")}</div>
            {app?.wow_folder ? (
              <button class="btn" onClick={() => void act(() => call("app.import_game"))}>
                {L("Importa dal gioco", "Import from the game")}
              </button>
            ) : (
              <button class="btn" onClick={() => store.openSettings("battlenet")}>
                {L("Collega Battle.net", "Link Battle.net")}
              </button>
            )}
          </div>
        )}
      </div>
    </div>
  );
}

// ---------------------------------------------------------- path to 300

function learnLabel(s: LevelingStepInfo): string {
  switch (s.learn) {
    case "known":
      return L("La conosci", "Known");
    case "trainer":
      return L(`Dall'istruttore (${s.learn_skill})`, `From the trainer (${s.learn_skill})`);
    case "trainer_estimated":
      return L(`Dall'istruttore da ${s.learn_skill}, da confermare`, `From the trainer from ${s.learn_skill}, to be confirmed`);
    case "vendor":
      return L("Dal mercante", "From a merchant");
    case "auction":
      return L("All'asta", "At auction");
    default:
      return s.learn;
  }
}

/** `+1g 66s, 2 creazioni in più (ricetta 20s compresa)`: what a weighed
 *  recipe would have cost the stretch more. */
function alternativeText(a: LevelingStepInfo["alternatives"][number]): string {
  const parts = [a.extra === 0 ? L("stesso costo", "same cost") : Fmt.signedCoins(a.extra)];
  if (a.extra_crafts > 0) parts.push(L(`${a.extra_crafts} ${a.extra_crafts === 1 ? "creazione" : "creazioni"} in più`, `${a.extra_crafts} more ${a.extra_crafts === 1 ? "craft" : "crafts"}`));
  if (a.extra_crafts < 0) parts.push(L(`${-a.extra_crafts} ${a.extra_crafts === -1 ? "creazione" : "creazioni"} in meno`, `${-a.extra_crafts} fewer ${a.extra_crafts === -1 ? "craft" : "crafts"}`));
  const text = parts.join(", ");
  return a.recipe_cost > 0 ? `${text} ${L(`(ricetta ${Fmt.coins(a.recipe_cost)} compresa)`, `(recipe ${Fmt.coins(a.recipe_cost)} included)`)}` : text;
}

/** Under a step, folded: the other recipes the path weighed for the
 *  stretch with what each would cost more, and those it could not use. */
function PathAlternatives(p: { s: LevelingStepInfo }) {
  const s = p.s;
  const [open, setOpen] = useState(false);
  const count = s.alternatives.length + s.excluded.length;
  return (
    <div class="col" style={{ gap: "2px", paddingLeft: "84px" }} onClick={(e) => e.stopPropagation()}>
      <a class="caption" onClick={() => setOpen(!open)}>
        {open ? "▾" : "▸"} {L("Alternative considerate", "Alternatives considered")}
        {count > 0 ? ` (${count})` : ""}
      </a>
      {open && (
        <div class="col" style={{ gap: "2px" }}>
          {s.alternatives.length === 0 && <div class="caption">{L("Nessun'altra ricetta nota fa tutto questo tratto.", "No other known recipe takes all of this stretch.")}</div>}
          {s.alternatives.map((a) => (
            <div key={a.spell_id} class="row caption" style={{ color: "var(--text)" }}>
              <span class="grow">{a.name}</span>
              <span class="num" style={{ color: a.extra > 0 ? "var(--loss)" : undefined }}>
                {alternativeText(a)}
              </span>
            </div>
          ))}
          {s.excluded.length > 0 && <div class="caption strong">{L("Non usabili qui", "Not usable here")}</div>}
          {s.excluded.map((x) => (
            <div key={x.spell_id} class="row caption">
              <span class="grow">{x.name}</span>
              <span>{x.text}</span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

function PathStep(p: { s: LevelingStepInfo }) {
  const s = p.s;
  const [open, setOpen] = useState(false);
  if (s.kind === "rank") {
    const fee = s.extra_cost + (s.fee_known ? s.fee : 0);
    return (
      <div class="well col" style={{ gap: "4px", borderLeft: "3px solid var(--gold)" }}>
        <div class="row">
          <span class="strong gold">{s.title}</span>
          <span class="caption">{L(`da abilità ${s.from}`, `from skill ${s.from}`)}</span>
          <div class="grow" />
          {!s.fee_known && <span class="caption caution">{L("prezzo dell'istruttore non letto", "trainer's price not read")}</span>}
          {fee > 0 && <Coins copper={fee} />}
        </div>
        {s.lines.map((l, i) => (
          <div key={i} class="caption" style={{ color: "var(--text)" }}>
            {l}
          </div>
        ))}
      </div>
    );
  }
  return (
    <div class="list-row click" style={{ flexDirection: "column", alignItems: "stretch", gap: "4px" }} onClick={() => setOpen(!open)}>
      <div class="row">
        <span class="num caption" style={{ width: "74px", textAlign: "left" }}>
          {s.from} → {s.to}
        </span>
        <span class="strong grow">{s.title}</span>
        <Chip text={learnLabel(s)} color={s.learn === "known" ? "var(--profit)" : "var(--gold)"} title={s.learn_where || undefined} />
        <span class="num" style={{ width: "120px" }} title={L(`Bastano 19 volte su 20: ${s.crafts_95}`, `Enough 19 times in 20: ${s.crafts_95}`)}>
          {s.crafts} {L(s.crafts === 1 ? "creazione" : "creazioni", s.crafts === 1 ? "craft" : "crafts")}
        </span>
        <span style={{ width: "120px", textAlign: "right" }} title={L("Netto della tappa: ricavi meno costi", "The step's net: revenue less costs")}>
          <Money copper={-s.net} signed />
        </span>
      </div>
      <div class="caption" style={{ paddingLeft: "84px" }}>
        {s.reagents.map((r) => `${r.quantity}× ${r.name}`).join(" · ")}
        {s.made > 0 && ` — ${L("ne fai", "makes")} ${s.made}: ${s.to_auction} ${L("all'asta", "to auction")}, ${s.to_vendor} ${L("al mercante", "to the merchant")}`}
      </div>
      {open && (
        <div class="col" style={{ gap: "2px", paddingLeft: "84px" }}>
          {s.lines
            .filter((l) => l !== s.alt_line)
            .map((l, i) => (
              <div key={i} class="caption" style={{ color: "var(--text)" }}>
                {l}
              </div>
            ))}
        </div>
      )}
      <PathAlternatives s={s} />
    </div>
  );
}

/**
 * The path's one headline: what it likely costs, its median with the band
 * under it (or the point figure without the house's bands), everything
 * included (materials, recipes, ranks), less what is sold back. Titled by
 * its sign: a red "Costo netto", or a green "Guadagno netto +X" when the
 * products pay for the path.
 */
function PathHeadline(p: { v: LevelingViewInfo }) {
  const v = p.v;
  const o = v.cost_outcome;
  const gain = Fmt.median(o, v.total) < 0;
  // A gain is shown as the cost turned around.
  const shown = o && gain ? { ...o, p10: o.p90 === null ? null : -o.p90, p50: o.p50 === null ? null : -o.p50, p90: o.p10 === null ? null : -o.p10, mean: -o.mean } : o;
  const unread = v.fees_unknown > 0 ? L(` · istruttore non letto per ${v.fees_unknown} ${v.fees_unknown === 1 ? "rango" : "ranghi"}: non compreso`, ` · trainer not read for ${v.fees_unknown} ${v.fees_unknown === 1 ? "rank" : "ranks"}: not included`) : "";
  return (
    <MetricTile
      title={gain ? L("Guadagno netto", "Net gain") : L("Costo netto", "Net cost")}
      value={<BandFigure o={shown} fallback={gain ? -v.total : v.total} signed={gain} loss={false} />}
      detail={L("probabile, con ricette e ranghi, meno ciò che rivendi", "likely, recipes and ranks included, less what you sell back") + unread}
      tint={gain ? "var(--profit)" : "var(--loss)"}
    />
  );
}

/** The cheapest way to 300 of each profession a character has not
 *  finished, at today's prices: the same path the addon shows in game. */
function PathTo300(p: { characterId: string | null }) {
  const paths = useLoad(() => engine.levelingPaths(market(), p.characterId), [p.characterId]);
  const list = paths.data ?? [];
  const [pick, setPick] = useState<string | null>(null);
  const v: LevelingViewInfo | undefined = list.find((x) => x.profession === pick) ?? list[0];
  if (!v) {
    return (
      <div class="card" style={{ flex: 1, display: "flex" }}>
        <EmptyState
          icon={FlaskConical}
          title={paths.loading ? L("Calcolo il percorso…", "Working out the path…") : L("Nessun percorso da mostrare", "No path to show")}
          message={L(
            "Il percorso compare per ogni professione di un tuo personaggio non ancora al massimo: servono il personaggio (dall'addon o da Battle.net), il catalogo delle ricette e i prezzi di questa casa. In gioco lo stesso percorso è nel pannello accanto alla finestra della professione.",
            "The path appears for every profession of a character of yours not at its top yet: it needs the character (from the addon or Battle.net), the recipe catalogue and this house's prices. In game the same path is in the panel beside the profession window.",
          )}
        />
      </div>
    );
  }
  return (
    <div class="col" style={{ gap: "var(--gap)" }}>
      {list.length > 1 && <Segmented value={v.profession} options={list.map((x) => ({ value: x.profession, label: `${x.profession_name} ${x.skill}` }))} onChange={setPick} />}
      <TileGrid>
        <MetricTile title={L("Abilità", "Skill")} value={`${v.skill} → ${v.to}`} detail={`${v.character} · ${v.profession_name}${v.to < v.target ? L(` · obiettivo ${v.target}`, ` · target ${v.target}`) : ""}`} />
        <PathHeadline v={v} />
        <MetricTile
          title={L("Da tenere da parte", "To keep aside")}
          value={<Coins copper={v.keep_aside} />}
          detail={
            v.spare_crafts > 0
              ? L(`per stare tranquilli 19 volte su 20: anche ${v.spare_crafts} creazioni in più; prima di rivendere`, `to be safe 19 times in 20: ${v.spare_crafts} more crafts too; before selling back`)
              : L("materiali, ricette e ranghi, prima di rivendere", "materials, recipes and ranks, before selling back")
          }
        />
        <MetricTile title={L("Ricette e ranghi", "Recipes and ranks")} value={<Coins copper={v.cost_recipes + v.rank_costs + v.rank_fees} />} detail={L("compresi nel costo netto", "included in the net cost")} />
        <MetricTile title={L("Materiali", "Materials")} value={<Coins copper={v.cost_materials} />} />
        <MetricTile title={L("Rivendendo", "Selling back")} value={<Coins copper={v.recovered} />} tint="var(--profit)" />
        <MetricTile title={L("Creazioni", "Crafts")} value={String(v.crafts)} detail={v.spare_crafts > 0 ? L(`+${v.spare_crafts} per stare tranquilli (19 su 20)`, `+${v.spare_crafts} to be safe (19 in 20)`) : undefined} />
      </TileGrid>
      {v.stop && (
        <div class="well caution" style={{ fontSize: "13px" }}>
          {v.stop}
        </div>
      )}
      <Panel title={L("Le tappe", "The steps")} trailing={<span class="caption">{L("Clic su una tappa per i dettagli", "Click a step for details")}</span>}>
        <div class="col" style={{ gap: "6px" }}>
          {v.steps.map((s, i) => (
            <PathStep key={i} s={s} />
          ))}
        </div>
      </Panel>
      {v.shopping.length > 0 && (
        <Panel title={L("Da comprare", "To buy")}>
          <Table
            rows={v.shopping}
            rowKey={(b) => b.item_id}
            columns={[
              { key: "name", title: L("Oggetto", "Item"), sort: byText((b) => b.name), render: (b) => <a onClick={() => store.openItem(b.item_id, b.name)}>{b.name}</a> },
              { key: "qty", title: L("Quantità", "Quantity"), num: true, sort: byNum((b) => b.quantity), render: (b) => b.quantity },
              { key: "short", title: L("Non in vendita", "Not on sale"), num: true, sort: byNum((b) => b.short), render: (b) => (b.short > 0 ? <span class="caution">{b.short}</span> : "") },
              { key: "where", title: L("Dove", "Where"), render: (b) => (b.vendor ? L("mercante", "merchant") : L("asta", "auction")) },
              { key: "total", title: L("Totale", "Total"), num: true, sort: byNum((b) => b.total), render: (b) => <Coins copper={b.total} /> },
            ]}
          />
        </Panel>
      )}
      {v.notes.length > 0 && (
        <div class="caption">
          {v.notes.map((n, i) => (
            <div key={i}>· {n}</div>
          ))}
        </div>
      )}
    </div>
  );
}
