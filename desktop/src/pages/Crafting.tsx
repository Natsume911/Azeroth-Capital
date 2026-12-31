// The Production page, as the Mac app's CraftingView (Views/CraftingView.swift):
// the path to 300 first (what a profession costs to level at today's prices),
// then the plan (what to buy, craft and sell), what to do with what you own,
// every recipe last.

import type { ComponentChildren } from "preact";
import { useEffect, useMemo, useState } from "preact/hooks";
import { BadgeCheck, CircleExclamationPoint, ClipboardList, Clock, FlagTriangleRight, FlaskConical, Package, SquareFunction, X } from "lucide-preact";
import { call } from "../bridge";
import { L, isOne, locale, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useKept, useLoad, useStore } from "../store";
import { engine, type Craft, type LevelingStepInfo, type LevelingViewInfo, type Plan, type RankedRecipeInfo, type RecipeOfferInfo, type StockAdviceInfo } from "../generated/engine";
import { BandFigure, BudgetField, byNum, byText, Chip, Coins, EmptyState, Illustration, ItemIcon, MetricTile, Money, OutcomeFigure, Panel, Segmented, Select, Spinner, Table, Tabs, TileGrid, Toggle, WarningChips, rangeScale, type Column, link } from "../components/ui";
import { NoRows } from "../components/NoRows";
import { startFacts, useDashboard } from "../dashboard";
import { listGoesByItself, pricesStep } from "../start";
import { gameAction } from "./Connect";
import { SaleChips, holdersText, howInGame, howInGameLabel, paidLine, pathLine, refreshNow, stockDetail, stockLine } from "./DashboardParts";
import "./Crafting.css";

/** "Disenchanted by Liraen: on average, estimate" (and "34 of yours counted"). */
function disenchantTitle(who: string | null, observed: number | null): string {
  const basis = observed !== null ? Lf("in media, contati i tuoi disincanti: {observed}", "on average, your disenchants counted: {observed}", { observed }) : L("in media, stima dalle regole del gioco", "on average, an estimate from the game's rules");
  return who ? Lf("Lo disincanta {who}: {basis}.", "{who} disenchants it: {basis}.", { who, basis }) : Lf("Da disincantare: {basis}.", "To disenchant: {basis}.", { basis });
}

type CraftTab = "planner" | "stock" | "lab" | "path" | "recipes";

/** Each tab's longer note, behind the "?" beside the tabs. */
function tabHelp(tab: CraftTab): ComponentChildren {
  switch (tab) {
    case "planner":
      return L(
        "Il piano condivide budget e scorte tra le ricette, riduce il prezzo atteso man mano che aumenti l'offerta e non supera la tua quota del volume giornaliero, a meno che di solito tu non ne venda di più. Compra e vendi sempre manualmente in gioco.",
        "The plan shares budget and stock between recipes, lowers the expected price as you add supply and never exceeds your share of daily volume, unless you usually sell more. Always buy and sell manually in game.",
      );
    case "stock":
      return L(
        "Somma le scorte di tutti i personaggi di questa casa d'aste. Una creazione è consigliata solo se rende almeno 50 argento e il 3% più che vendere i materiali, entro due giorni di vendite (un'asta lunga) e i tempi di ricarica. Le creazioni condividono i reagenti: per un piano completo usa la scheda Piano. Incassi: quello che resta dopo il taglio della casa d'aste.",
        "Adds up the stock of every character of this auction house. A craft is advised only when it beats selling the materials by at least 50 silver and 3%, within two days of sales (one long auction) and cooldowns. Crafts share reagents: for a complete plan use the Plan tab. Takings: what is left after the auction house cut.",
      );
    case "lab":
      return L(
        "Le ricette che i tuoi personaggi conoscono e quelle ancora da imparare di cui si conosce una fonte. Ordinale per una cifra: profitto al giorno (la tua parte delle vendite del prodotto, come nel piano), in una settimana, ROI, velocità di rientro, liquidità, capitale necessario, domanda vicino agli eventi. Passa il mouse su una cifra per come è calcolata, o perché è sconosciuta: le sconosciute vanno in fondo.",
        "The recipes your characters know and those still to learn with a known source. Sort them by one figure: daily profit (your share of the product's sales, as in the plan), weekly profit, ROI, payback speed, liquidity, capital needed, demand near events. Hover a figure for how it was worked out, or why it is unknown: unknown ones go last.",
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
  const tab: CraftTab = (["lab", "stock", "recipes", "planner"] as string[]).includes(nav.craftingTab) ? (nav.craftingTab as CraftTab) : "path";
  const characterId = nav.craftingCharacter;
  return (
    <div class={`page cr-page ${tab === "planner" ? "" : "fill"}`}>
      {/* The path to 300 first, the first view of Professions; then the
          plan (what to buy, craft and sell), what to do with what you own,
          every recipe last. */}
      <Tabs<CraftTab>
        class="cr-tabs"
        value={tab}
        tabs={[
          { value: "path", label: L("Percorso a 300", "Path to 300") },
          { value: "planner", label: L("Piano", "Plan") },
          { value: "stock", label: L("Le tue scorte", "Your stock") },
          { value: "lab", label: L("Tutte le ricette", "All recipes") },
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
  const characters = useLoad(() => engine.characters(), [], { quiet: true, account: true });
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

/** What the list of recipes sorts by: the engine's ranking (`recipe_rank`). */
type RankSort = "daily" | "weekly" | "roi" | "payback" | "liquidity" | "capital" | "events";
/** Which recipes it shows. */
type RankShow = "all" | "known" | "learn";

const RANK_SORTS: RankSort[] = ["daily", "weekly", "roi", "payback", "liquidity", "capital", "events"];

function sortLabel(by: RankSort): string {
  switch (by) {
    case "daily":
      return L("Profitto al giorno", "Daily profit");
    case "weekly":
      return L("Profitto in una settimana", "Weekly profit");
    case "roi":
      return L("ROI", "ROI");
    case "payback":
      return L("Velocità di rientro", "Payback speed");
    case "liquidity":
      return L("Liquidità", "Liquidity");
    case "capital":
      return L("Capitale necessario", "Capital needed");
    case "events":
      return L("Domanda vicino agli eventi", "Demand near events");
  }
}

/** The sorted figure's column title. */
function figureTitle(by: RankSort): string {
  switch (by) {
    case "daily":
      return L("Al giorno", "A day");
    case "weekly":
      return L("In 7 giorni", "In 7 days");
    case "roi":
      return L("ROI", "ROI");
    case "payback":
      return L("Si ripaga in", "Pays back in");
    case "liquidity":
      return L("Venduti/giorno", "Sold/day");
    case "capital":
      return L("Capitale", "Capital");
    case "events":
      return L("Vicino agli eventi", "Near events");
  }
}

/** The figure a sort reads, the smaller first (the engine's `recipe_rank::rank`): the most
 *  gold, return, sales and move near events first; the fastest payback and the least capital
 *  first. `null`: unknown, last. */
function rankKey(r: RankedRecipeInfo, by: RankSort): number | null {
  const neg = (v: number | null) => (v === null || !Number.isFinite(v) ? null : -v);
  switch (by) {
    case "daily":
      return neg(r.daily);
    case "weekly":
      return neg(r.weekly);
    case "roi":
      return neg(r.roi);
    case "payback":
      return r.payback_days !== null && Number.isFinite(r.payback_days) ? r.payback_days : null;
    case "liquidity":
      return neg(r.sold_per_day);
    case "capital":
      return r.capital;
    case "events":
      return neg(r.event_change);
  }
}

/** The rows in the sort's order, the unknown last; ties by daily profit, then by name. */
function rankRows(rows: RankedRecipeInfo[], by: RankSort): RankedRecipeInfo[] {
  const cmp = (a: number | null, b: number | null) => (a === null ? (b === null ? 0 : 1) : b === null ? -1 : a - b);
  return [...rows].sort((a, b) => cmp(rankKey(a, by), rankKey(b, by)) || cmp(rankKey(a, "daily"), rankKey(b, "daily")) || a.craft.name.localeCompare(b.craft.name) || a.craft.spell_id - b.craft.spell_id);
}

/** Why a figure is what it is, or why it is unknown: the engine's sentence. */
function rankWhy(r: RankedRecipeInfo, by: RankSort): string {
  switch (by) {
    case "daily":
      return r.daily_why;
    case "weekly":
      return r.weekly_why;
    case "roi":
      return r.roi_why;
    case "payback":
      return r.payback_why;
    case "liquidity":
      return r.liquidity_why;
    case "capital":
      return r.capital_why;
    case "events":
      return r.event_why;
  }
}

/** A row's figure for a sort, as the table shows it; unknown in words (why on hover). */
function RankFigure(p: { r: RankedRecipeInfo; by: RankSort; strong?: boolean }) {
  const { r, by } = p;
  const why = rankWhy(r, by);
  // A recipe at a loss never pays back (a known one: the materials' gold never all comes back).
  const never = by === "payback" && r.craft.complete && (r.to_learn ? r.craft.profit <= 0 : r.craft.profit < 0);
  const unknown = (
    <span class="faint cr-unknown" title={why}>
      {by === "events" ? L("non misurato", "not measured") : never ? L("mai", "never") : L("sconosciuto", "unknown")}
    </span>
  );
  let body: ComponentChildren;
  switch (by) {
    case "daily":
      body = r.daily === null ? null : <Money copper={r.daily} signed />;
      break;
    case "weekly":
      body = r.weekly === null ? null : <Money copper={r.weekly} signed />;
      break;
    case "roi":
      body = r.roi === null ? null : <span style={{ color: Fmt.signedColor(r.roi) }}>{Fmt.percent(r.roi * 100, true, 0)}</span>;
      break;
    case "payback":
      body = r.payback_days === null ? null : <span>{Fmt.days(r.payback_days)}</span>;
      break;
    case "liquidity":
      body = r.sold_per_day === null ? null : <span>{Fmt.sales(r.sold_per_day)}</span>;
      break;
    case "capital":
      body = r.capital === null ? null : <Coins copper={r.capital} />;
      break;
    case "events":
      body = r.event_change === null ? null : <span style={{ color: Fmt.signedColor(r.event_change) }}>{Fmt.percent(r.event_change, true, 0)}</span>;
      break;
  }
  if (body === null) return unknown;
  return (
    <span class={`num ${p.strong ? "cr-figure" : ""}`} title={why}>
      {body}
    </span>
  );
}

/** What learning a recipe takes, as its chip: where, and the price in gold when one is known. */
function learnChip(r: RankedRecipeInfo): { text: string; title: string } {
  const where: Record<string, string> = {
    auction: L("all'asta", "at auction"),
    merchant: L("dal mercante", "from a merchant"),
    trainer: L("dall'istruttore", "from the trainer"),
    favor: L("a Favor", "for Favor"),
    drop: L("cade nel mondo", "drops"),
  };
  const price = r.learn_price !== null ? ` ${Fmt.coins(r.learn_price)}` : "";
  const skill = r.skill_required !== null ? [Lf("Serve abilità {skill_required}.", "Needs skill {skill_required}.", { skill_required: r.skill_required })] : [];
  return { text: `${L("da imparare", "to learn")} · ${where[r.learn_source ?? ""] ?? ""}${price}`, title: [...r.learn_sources, ...skill].join("\n") };
}

function Lab(p: { characterId: string | null }) {
  const view = useLoad(() => engine.recipeRanking(market(), p.characterId), [p.characterId]);
  const [profession, setProfession] = useKept("profession", "");
  const [show, setShow] = useKept<RankShow>("show", "all");
  const [by, setBy] = useKept<RankSort>("by", "daily");
  const [rare, setRare] = useKept("rare", false);
  const [cooldown, setCooldown] = useKept("cooldown", false);
  const [affordable, setAffordable] = useKept("affordable", false);
  const [selection, setSelection] = useKept<number | null>("recipe", null);
  const v = view.data;
  const budget = v?.budget ?? null;
  // Rarity is offered as a filter only where it was measured.
  const rarityKnown = (v?.recipes ?? []).some((r) => r.rare !== null);

  // One engine call; filtered and sorted here, so changing either is instant.
  const rows = useMemo(
    () =>
      rankRows(
        (v?.recipes ?? []).filter(
          (r) =>
            (profession === "" || r.craft.profession === profession) &&
            (show === "all" || (show === "learn") === r.to_learn) &&
            (!rare || r.rare === true) &&
            (!cooldown || r.cooldown) &&
            (!affordable || (budget !== null && r.start_cost !== null && r.start_cost <= budget)),
        ),
        by,
      ),
    [v, profession, show, rare, cooldown, affordable, budget, by],
  );
  const selected = selection === null ? undefined : rows.find((r) => r.craft.spell_id === selection);

  const columns: Column<RankedRecipeInfo>[] = [
    {
      key: "name",
      title: L("Ricetta", "Recipe"),
      render: (r) => {
        const learn = r.to_learn ? learnChip(r) : null;
        return (
          <div class="col cr-rank-name">
            <span class="row cr-recipe" title={r.craft.name}>
              {r.craft.known && <BadgeCheck size={13} class="profit" aria-label={L("Ricetta nota", "Known recipe")} />}
              <span class="cr-ellipsis">{r.craft.name}</span>
              {learn && <Chip text={learn.text} color="var(--gold)" title={learn.title} />}
              {r.cooldown && <Chip text={L("ricarica", "cooldown")} color="var(--secondary)" title={L("Una creazione per tempo di ricarica.", "One craft per cooldown.")} />}
              {r.rare === true && <Chip text={L("rara", "rare")} color="var(--purpose-deal)" title={r.rarity_why} />}
            </span>
            <span class="caption cr-ellipsis">{`${Fmt.profession(r.craft.profession)} · ${r.craft.product_name}`}</span>
          </div>
        );
      },
    },
    { key: "figure", title: figureTitle(by), num: true, help: sortLabel(by), render: (r) => <RankFigure r={r} by={by} strong /> },
    { key: "profit", title: L("Profitto a creazione", "Profit a craft"), num: true, render: (r) => (r.craft.complete ? <Money copper={r.craft.profit} signed /> : <span class="faint" title={r.roi_why}>{L("sconosciuto", "unknown")}</span>) },
    ...(by === "daily" ? [] : [{ key: "daily", title: L("Al giorno", "A day"), num: true, render: (r: RankedRecipeInfo) => <RankFigure r={r} by="daily" /> }]),
    ...(by === "capital" ? [] : [{ key: "capital", title: L("Capitale", "Capital"), num: true, help: L("I materiali del lotto di un giorno.", "The materials of a day's batch."), render: (r: RankedRecipeInfo) => <RankFigure r={r} by="capital" /> }]),
    {
      key: "notes",
      title: L("Note", "Notes"),
      render: (r) => (
        <span class="cr-chips">
          <WarningChips codes={r.craft.warnings.filter((w) => w !== "cooldown")} />
        </span>
      ),
    },
  ];

  return (
    <div class="cr-lab">
      <div class="row wrap cr-filters">
        <label class="row cr-picker">
          <span class="muted">{L("Ordina per", "Sort by")}</span>
          <Select value={by} width={210} options={RANK_SORTS.map((x) => ({ value: x, label: sortLabel(x) }))} onChange={setBy} />
        </label>
        <label class="row cr-picker">
          <span class="muted">{L("Professione", "Profession")}</span>
          <Select
            value={profession}
            width={150}
            options={[{ value: "", label: L("Tutte", "All") }, ...(v?.professions ?? []).map((x) => ({ value: x, label: Fmt.profession(x) }))]}
            onChange={setProfession}
          />
        </label>
        <Select<RankShow>
          value={show}
          title={L("Note o da imparare", "Known or to learn")}
          width={190}
          options={[
            { value: "all", label: L("Note e da imparare", "Known and to learn") },
            { value: "known", label: L("Solo note", "Known only") },
            { value: "learn", label: L("Da imparare", "Still to learn") },
          ]}
          onChange={setShow}
        />
        {rarityKnown && (
          <span class="row" title={L("Ricette che nessun istruttore o mercante noto insegna, in vendita qui meno di un giorno su due.", "Recipes no known trainer or merchant teaches, on sale here fewer than one day in two.")}>
            <Toggle checked={rare} onChange={setRare} label={L("Rare", "Rare")} />
          </span>
        )}
        <Toggle checked={cooldown} onChange={setCooldown} label={L("Con ricarica", "Cooldowns")} />
        <span class="row" title={v?.budget_why}>
          <Toggle checked={affordable} onChange={setAffordable} disabled={budget === null} label={budget !== null ? Lf("Entro {budget}", "Within {budget}", { budget: Fmt.coins(budget) }) : L("Entro il mio oro", "Within my gold")} />
        </span>
        <div class="grow" />
        {view.loading && <Spinner />}
      </div>
      {(by === "roi" || by === "payback") && (
        <div class="caption cr-hint">
          {L(
            "Si ripaga prima non vuol dire che renda più oro: confronta anche il profitto al giorno.",
            "The fastest payback is not necessarily the one that earns the most gold: compare the daily profit too.",
          )}
        </div>
      )}
      <div class={`cr-lab-body ${selection !== null ? "with-detail" : ""}`}>
        <div class="card cr-table-card">
          {rows.length === 0 ? (
            view.loading && !v ? (
              <div class="empty">
                <Spinner />
              </div>
            ) : !v ? (
              <NoRows of={view} sheet>
                {null}
              </NoRows>
            ) : (v.recipes.length ?? 0) > 0 ? (
              <EmptyState art="lens" icon={FlaskConical} title={L("Nessuna ricetta con questi filtri", "No recipe with these filters")} message={L("Togli un filtro per vederne altre.", "Remove a filter to see more.")} />
            ) : (
              <EmptyState art="flask"
                icon={FlaskConical}
                title={L("Nessuna ricetta da mostrare", "No crafts to show")}
                message={L(
                  "Servono prezzi del mercato e ricette: aggiorna il mercato e apri le professioni in gioco (poi /reload e importa).",
                  "Market prices and recipes are needed: refresh the market and open your professions in game (then /reload and import).",
                )}
              />
            )
          ) : (
            <Table rows={rows} columns={columns} rowKey={(r) => r.craft.spell_id} selected={selection} onRow={(r) => setSelection(selection === r.craft.spell_id ? null : r.craft.spell_id)} />
          )}
        </div>
        {/* The recipe's detail opens beside the table, as the Mac's inspector. */}
        {selection !== null && (
          <aside class="card cr-detail">
            <button class="btn icon cr-close" title={L("Chiudi", "Close")} aria-label={L("Chiudi", "Close")} onClick={() => setSelection(null)}>
              <X size={16} />
            </button>
            {selected ? (
              <div class="col cr-detail-body">
                <CraftDetail craft={selected.craft} />
                <RankDetail r={selected} />
              </div>
            ) : (
              <EmptyState art="flask"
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

/** Every figure of the ranking for one recipe, each with why on hover. */
function RankDetail(p: { r: RankedRecipeInfo }) {
  const r = p.r;
  const line = (by: RankSort) => (
    <div class="row cr-kv" key={by} title={rankWhy(r, by)}>
      <span class="muted grow">{sortLabel(by)}</span>
      {by === "liquidity" && r.sold_per_day !== null ? (
        <span class="num">{Fmt.salesLine(r.sold_per_day) + (r.sell_days !== null ? ` · ${L("lotto in", "batch in")} ${Fmt.days(r.sell_days)}` : "")}</span>
      ) : (
        <RankFigure r={r} by={by} />
      )}
    </div>
  );
  return (
    <Panel title={L("In classifica", "Ranking")} class="cr-inner">
      <div class="col cr-tight">
        {RANK_SORTS.map(line)}
        <div class="row cr-kv" title={r.rarity_why}>
          <span class="muted grow">{L("Rarità", "Rarity")}</span>
          <span>{r.rare === null ? <span class="faint">{L("non misurata", "not measured")}</span> : r.rare ? L("rara", "rare") : L("non rara", "not rare")}</span>
        </div>
      </div>
      <div class="cr-divider" />
      <div class="col cr-tight">
        {RANK_SORTS.map((by) => (
          <div class="caption" key={by}>
            <span class="strong">{sortLabel(by)}:</span> {rankWhy(r, by)}
          </div>
        ))}
        <div class="caption">
          <span class="strong">{L("Rarità", "Rarity")}:</span> {r.rarity_why}
        </div>
        {r.to_learn && r.learn_sources.length > 0 && (
          <div class="caption">
            <span class="strong">{L("Dove impararla", "Where to learn it")}:</span> {r.learn_sources.join(" · ")}
          </div>
        )}
      </div>
    </Panel>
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
      <div class="caption">{`${Fmt.profession(craft.profession)} · ${L("produce", "makes")} ${Fmt.number(craft.expected_yield, 1)}× ${craft.product_name}`}</div>
      <Panel title={L("Reagenti", "Reagents")} class="cr-inner">
        <div class="col cr-tight">
          {craft.reagents.map((r) => (
            <div class="row cr-kv" key={r.item_id}>
              <span class="num cr-q">{r.quantity}×</span>
              <span class="grow cr-wrap">
                {r.name}
                {r.source === "vendor" && <span class="cr-tag">{L("mercante", "vendor")}</span>}
                {r.make_text && <div class="caption selectable">{r.make_text}</div>}
              </span>
              <Coins copper={r.total_cost} />
            </div>
          ))}
        </div>
        <div class="cr-divider" />
        <div class="row cr-kv strong">
          <span class="grow">{L("Costo totale", "Total cost")}</span>
          {craft.complete ? <Coins copper={craft.cost} /> : <span class="faint">{L("sconosciuto", "unknown")}</span>}
        </div>
      </Panel>
      <Panel title={L("Conti di una creazione", "Craft economics")} class="cr-inner">
        <div class="col cr-tight">
          {row(L("Prezzo di vendita unitario", "Unit sale price"), <Coins copper={craft.sale_unit} />)}
          {craft.usual_unit !== null && row(L("Di solito si vende a", "It usually sells at"), <Coins copper={craft.usual_unit} />)}
          {craft.counted_unit !== null && row(L("Contato qui, a metà tra i due", "Counted here, halfway between the two"), <Coins copper={craft.counted_unit} />)}
          <span title={Fmt.GLOSSARY.deposito()}>{row(L("Deposito perso atteso", "Expected deposit loss"), <Coins copper={craft.expected_deposit_loss} />)}</span>
          {row(L("Incassi all'asta (dopo il taglio della casa d'aste)", "Takings at auction (after the auction house cut)"), <Coins copper={craft.revenue_net} />)}
          {craft.merchant_net !== null && row(L("Dal mercante", "From a merchant"), <Coins copper={craft.merchant_net} />)}
          {craft.disenchant_net !== null && (
            <span title={disenchantTitle(craft.disenchanter, craft.disenchant_observed)}>
              {row(
                craft.disenchant_observed !== null
                  ? Lf("Disincantato (in media, contati i tuoi: {disenchant_observed})", "Disenchanted (on average, yours counted: {disenchant_observed})", { disenchant_observed: craft.disenchant_observed })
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
                {craft.disenchanter ? Lf("· da disincantare ({disenchanter})", "· to disenchant ({disenchanter})", { disenchanter: craft.disenchanter }) : L("· da disincantare", "· to disenchant")}
              </span>
            )}
          </span>
          {craft.complete ? <Money copper={craft.profit} signed /> : <span class="faint">{L("sconosciuto", "unknown")}</span>}
        </div>
        {!craft.complete && <div class="small faint">{L("Un reagente non ha un prezzo in questa casa d'aste né da un mercante: costo e profitto non si possono dire.", "A reagent has no price at this auction house nor from a merchant: the cost and the profit cannot be told.")}</div>}
        {craft.only_today && <div class="small faint">{L("Rende solo al prezzo di oggi.", "It pays only at today's price.")}</div>}
      </Panel>
      {craft.warnings.some((w) => w !== "estimated_prices") && <WarningChips codes={craft.warnings} />}
    </div>
  );
}

// -------------------------------------------------------------- planner

function Planner(p: { characterId: string | null }) {
  const { app, nav } = useStore();
  const [budget, setBudget] = useKept<number | null>("budget", null);
  const [includeBank, setIncludeBank] = useKept("bank", true);
  // Built again when the data, the character, the budget or the stock it may use change.
  // What fails is said in place of the plan: before the first prices are in
  // there is none to make, and that is no failure to open a dialog for.
  const plan = useLoad(() => engine.productionPlan(market(), p.characterId, budget, includeBank), [p.characterId, budget, includeBank], { quiet: true });
  const pl = plan.error === null ? plan.data : undefined;
  const facts = startFacts(useDashboard().data);
  const prices = pricesStep(facts);
  const byItself = !!app && listGoesByItself(facts, p.characterId, app.played_market, app.market);
  // Not the plan the game gets: that one counts all the gold, the bank and
  // the mail.
  const narrowed = !app?.demo && (budget !== null || !includeBank);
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
      {/* The budget and the stock it may use: the plan follows both. */}
      <div class="row wrap cr-planner-bar">
        <BudgetField value={budget} onBudget={setBudget} placeholder={L("Budget (vuoto = tutto l'oro)", "Budget (empty = all gold)")} label={L("Budget", "Budget")} width={230} />
        <span
          title={L(
            "Conta anche ciò che hai in banca, nella posta e gli acquisti in arrivo, come l'esportazione per il gioco.",
            "Also count what is in the bank, in the mail and purchases on their way, as the export to the game does.",
          )}
        >
          <Toggle checked={includeBank} onChange={setIncludeBank} label={L("Usa banca e posta", "Use bank and mail")} />
        </span>
        {plan.loading && pl && <Spinner />}
      </div>
      {pl ? (
        <>
          <TileGrid>
            <MetricTile
              title={L("Puoi spendere", "You can spend")}
              value={<Coins copper={pl.cash_available} />}
              detail={kept > 0 ? Lf("{kept} restano da parte (riserva)", "{kept} kept aside (reserve)", { kept: Fmt.coins(kept) }) : L("niente resta da parte", "nothing kept aside")}
              help={Fmt.GLOSSARY.riserva()}
            />
            <MetricTile title={L("Il piano spende", "The plan spends")} value={pl.cash_needed > 0 ? <Coins copper={pl.cash_needed} /> : <Coins copper={0} />} />
            <MetricTile title={L("Guadagno previsto", "Expected gain")} value={<BandFigure o={pl.outcome} fallback={pl.expected_profit} />} detail={Fmt.ownTag(pl.outcome) ?? undefined} />
          </TileGrid>
          {builtAt && <div class="caption">{Lf("Piano calcolato alle {built_at}.", "Plan built at {built_at}.", { built_at: builtAt })}</div>}
          {pl.crafts.length > 0 && <Cycle plan={pl} />}
          <Panel title={L("Produzione", "Production")}>
            <div class="col cr-lines">
              {pl.crafts.map((c) => (
                <div class={`cr-line cr-craft-line ${focus === c.spell_id ? "cr-focus" : ""}`} key={c.spell_id} data-spell={c.spell_id}>
                  <span class="num cr-qty" style={{ width: "44px" }}>
                    {c.crafts}×
                  </span>
                  <div class="grow cr-craft">
                    <div class="cr-craft-name">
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
                              ? Lf("Lo disincanta {disenchanter}: rende in media più che venderlo. Polveri, essenze e frammenti si vendono all'asta.", "{disenchanter} disenchants it: on average it gives more than selling it. The dust, essences and shards sell at auction.", { disenchanter: c.disenchanter })
                              : L("Disincantato rende in media più che venderlo.", "Disenchanted it gives more than selling it, on average.")
                          }
                        />
                      )}
                      <LimitChip limit={c.limit} />
                      <SellDaysChip days={c.sell_days} text={c.sell_text} />
                      {c.event_note && <EventNote text={c.event_note} inline />}
                    </div>
                    {c.make_text && <div class="caption cr-make selectable">{c.make_text}</div>}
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
                {byItself ? (
                  !narrowed && (
                    <span class="caption">
                      {app?.game_restart_needed
                        ? L("Va nel gioco da sola: chiudi e riapri WoW per caricarla.", "It goes to the game by itself: quit and restart WoW to load it.")
                        : L("Va nel gioco da sola: /reload per caricarla.", "It goes to the game by itself: /reload to load it.")}
                    </span>
                  )
                ) : (
                  <button
                    class="btn small"
                    title={app?.demo ? L("In modalità demo non si scrive nulla nel gioco.", "Demo mode writes nothing to the game.") : undefined}
                    onClick={() => void act(() => call("app.export_addon_data", { character_id: p.characterId }))}
                  >
                    {L("Esporta all'addon", "Export to addon")}
                  </button>
                )}
              </div>
            }
          >
            {narrowed && (
              <div class="caption">{L("Nel gioco va il piano per tutto l'oro, con banca e posta: non questa lista.", "The game gets the plan for all your gold, bank and mail included: not this list.")}</div>
            )}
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
                    {s.convert_text && <div class="caption selectable">{s.convert_text}</div>}
                    {s.event_note && <EventNote text={s.event_note} />}
                  </div>
                  <Coins copper={s.cost} />
                </div>
              ))}
            </div>
            {pl.shopping.length === 0 && <div class="muted">{pl.crafts.length === 0 ? L("Niente da comprare.", "Nothing to buy.") : L("Hai già tutto quello che serve.", "You already have everything.")}</div>}
          </Panel>
          <StockPanel plan={pl} />
        </>
      ) : prices !== "in" ? (
        <EmptyState art="anvil"
          icon={SquareFunction}
          title={prices === "coming" ? L("I prezzi stanno arrivando", "The prices are on their way") : L("Prezzi non scaricati", "Prices not downloaded")}
          message={L("Il piano compare qui appena ci sono i prezzi della tua casa d'aste.", "The plan shows here as soon as your auction house's prices are in.")}
          action={prices === "missing" ? { title: L("Riprova", "Try again"), run: refreshNow } : undefined}
        />
      ) : plan.error !== null ? (
        <EmptyState art="anvil" icon={SquareFunction} title={L("Pianificatore di produzione", "Production planner")} message={plan.error} action={{ title: L("Riprova", "Try again"), run: plan.reload }} />
      ) : (
        <Spinner />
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
          summary={
            vendor > 0
              ? Lf("{buying} all'asta, {vendor} dal mercante · spendi {need}", "{buying} at the auction house, {vendor} from a vendor · spend {need}", { buying, vendor, need })
              : Lf("{buying} all'asta · spendi {need}", "{buying} at the auction house · spend {need}", { buying, need })
          }
        />
        <Step
          n={2}
          title={L("Crea", "Craft")}
          summary={
            (isOne(crafts) ? Lf("{n} creazione: ", "{n} craft: ", { n: crafts }) : Lf("{n} creazioni: ", "{n} crafts: ", { n: crafts })) +
            pl.crafts
              .slice(0, 3)
              .map((c) => `${c.crafts}× ${c.name}`)
              .join(", ")
          }
        />
        <Step
          n={3}
          title={L("Vendi", "Sell")}
          summary={Lf("Guadagno previsto {gain} · prezzo già scritto in gioco", "Expected gain {gain} · price written in game", { gain: Fmt.compactCoins(Fmt.median(pl.outcome, pl.expected_profit), true) })}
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
        // What the advice is worth only in the tooltip: one figure per stack, its takings.
        const worth = Lf("Valore del consiglio: {value}", "What this advice is worth: {value}", { value: Fmt.coins(a.value) });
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
        const path = pathLine(a);
        const title = [stockDetail(a), a.convert_text, path, paid].filter((t) => t).join("\n");
        return (
          <div class="cr-advice" title={title}>
            {stockLine(a, true)}
            {a.convert_text && <div class="caption muted">{a.convert_text}</div>}
            {path && <div class="caption muted">{path}</div>}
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
      // A sale at auction with its band and bar; any other row what a sale
      // would bring, a point in grey (what a merchant pays is in the advice).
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
  } else {
    body = (
      <NoRows of={advice} prices sheet>
        <EmptyState art="satchel"
          icon={Package}
          title={L("Nessuna scorta da valutare", "No stock to assess")}
          message={L(
            "Importa i personaggi con l'addon (borse, banca e posta) e aggiorna il mercato: qui comparirà, per ogni materiale, se conviene usarlo in una creazione, venderlo o tenerlo.",
            "Import your characters with the addon (bags, bank and mail) and refresh the market: for each material you will see whether to craft it, sell it or keep it.",
          )}
          action={gameAction()}
          prominent={false}
        />
      </NoRows>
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
      ? `${o.merchant}${o.merchant_left !== null ? Lf(" · ne aveva {merchant_left}", " · {merchant_left} left", { merchant_left: o.merchant_left }) : ""}`
      : o.source === "trainer"
        ? L("dall'istruttore", "from the trainer")
        : o.source === "favor"
          ? o.favor_merchant
          : Lf("all'asta · {auctions} in vendita", "at auction · {auctions} on sale", { auctions: o.auctions });
  return (
    <div class="col" style={{ gap: "1px", alignItems: "flex-end" }} title={o.sources.join("\n")}>
      {o.source === "favor" ? <span class="num">{Lf("Favor {favor}", "Favor {favor}", { favor: o.favor ?? 0 })}</span> : <Coins copper={o.price} />}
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
  useStore();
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
            <a {...link(() => store.openItem(o.item_id))}>{o.recipe}</a>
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
    { key: "back", title: L("Si ripaga in", "Pays back in"), num: true, sort: byNum((o) => o.days_to_pay_back), render: (o) => (o.crafts_to_pay_back === null ? "—" : `${isOne(o.crafts_to_pay_back) ? Lf("{n} creazione", "{n} craft", { n: o.crafts_to_pay_back }) : Lf("{n} creazioni", "{n} crafts", { n: o.crafts_to_pay_back })}${o.days_to_pay_back !== null ? ` · ${Fmt.days(o.days_to_pay_back)}` : ""}`) },
    {
      key: "who",
      title: L("Chi", "Who"),
      render: (o) => (
        <span class="caption" title={o.later.length ? Lf("Più avanti: {names}", "Later: {names}", { names: o.later.join(", ") }) : undefined}>
          {o.learners.length ? o.learners.join(", ") : o.later.length ? Lf("più avanti: {names}", "later: {names}", { names: o.later.join(", ") }) : o.known_by.join(", ")}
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
        ) : offers.loading && !offers.data ? (
          <EmptyState icon={FlaskConical} title={L("Cerco le ricette in vendita…", "Looking for recipes on sale…")} />
        ) : offers.data && offers.data.length > 0 ? (
          <EmptyState
            art="ledger"
            title={L("Nessuna ricetta si ripaga adesso.", "No recipe pays for itself right now.")}
            action={{ title: L("Mostra tutto", "Show all"), run: () => setAll(true) }}
            prominent={false}
          />
        ) : (
          <NoRows of={offers} prices sheet>
            <div
              class="empty"
              title={L(
                "Qui compaiono le ricette, gli schemi e le formule in vendita in questa casa, o dai mercanti che l'addon ha visto, che un tuo personaggio può usare. Servono il catalogo delle ricette (si scarica da solo) e i tuoi personaggi con le loro professioni (dall'addon o da Battle.net).",
                "Here appear the recipes, patterns and formulas on sale in this house, or at the merchants the addon saw, that a character of yours can use. It needs the recipe catalogue (downloaded by itself) and your characters with their professions (from the addon or Battle.net).",
              )}
            >
              <Illustration art="ledger" />
              <div class="e-title">{L("Nessuna ricetta da comprare", "No recipe to buy")}</div>
              <div class="e-text">{L("Niente in vendita per le professioni dei tuoi personaggi, o le professioni non sono ancora state lette.", "Nothing on sale for your characters' professions, or their professions are not read yet.")}</div>
              <button class="btn" onClick={gameAction().run}>
                {gameAction().title}
              </button>
            </div>
          </NoRows>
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
      return Lf("Dall'istruttore ({learn_skill})", "From the trainer ({learn_skill})", { learn_skill: s.learn_skill });
    case "trainer_estimated":
      return Lf("Dall'istruttore da {learn_skill}, da confermare", "From the trainer from {learn_skill}, to be confirmed", { learn_skill: s.learn_skill });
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
  const n = Math.abs(a.extra_crafts);
  if (a.extra_crafts > 0) parts.push(isOne(n) ? Lf("{n} creazione in più", "{n} more craft", { n }) : Lf("{n} creazioni in più", "{n} more crafts", { n }));
  if (a.extra_crafts < 0) parts.push(isOne(n) ? Lf("{n} creazione in meno", "{n} fewer craft", { n }) : Lf("{n} creazioni in meno", "{n} fewer crafts", { n }));
  const text = parts.join(", ");
  return a.recipe_cost > 0 ? `${text} ${Lf("(ricetta {recipe_cost} compresa)", "(recipe {recipe_cost} included)", { recipe_cost: Fmt.coins(a.recipe_cost) })}` : text;
}

/** Under a step, folded: the other recipes the path weighed for the
 *  stretch with what each would cost more, and those it could not use. */
function PathAlternatives(p: { s: LevelingStepInfo }) {
  const s = p.s;
  const [open, setOpen] = useState(false);
  const count = s.alternatives.length + s.excluded.length;
  return (
    <div class="col" style={{ gap: "2px", paddingLeft: "84px" }} onClick={(e) => e.stopPropagation()}>
      <a class="caption" {...link(() => setOpen(!open), "button")}>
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
          <span class="caption">{Lf("da abilità {from}", "from skill {from}", { from: s.from })}</span>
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
    <div class="list-row click" style={{ flexDirection: "column", alignItems: "stretch", gap: "4px" }} aria-expanded={open} {...link(() => setOpen(!open), "button")}>
      <div class="row">
        <span class="num caption" style={{ width: "74px", textAlign: "left" }}>
          {s.from} → {s.to}
        </span>
        <span class="strong grow">{s.title}</span>
        <Chip text={learnLabel(s)} color={s.learn === "known" ? "var(--profit)" : "var(--gold)"} title={s.learn_where || undefined} />
        <span class="num" style={{ minWidth: "120px" }} title={Lf("Bastano 19 volte su 20: {crafts_95}", "Enough 19 times in 20: {crafts_95}", { crafts_95: s.crafts_95 })}>
          {isOne(s.crafts) ? Lf("{n} creazione", "{n} craft", { n: s.crafts }) : Lf("{n} creazioni", "{n} crafts", { n: s.crafts })}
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
  const n = v.fees_unknown;
  const unread = n > 0 ? (isOne(n) ? Lf(" · istruttore non letto per {n} rango: non compreso", " · trainer not read for {n} rank: not included", { n }) : Lf(" · istruttore non letto per {n} ranghi: non compreso", " · trainer not read for {n} ranks: not included", { n })) : "";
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
  const { nav } = useStore();
  const [pick, setPick] = useKept<string | null>("path", null);
  // A link's profession (Today's "Level a profession", a profession goal),
  // taken from the store once: the next visit opens on the page's own choice.
  const [linked, setLinked] = useKept<string | null>("linked", () => store.nav.pathProfession);
  useEffect(() => {
    const p = nav.pathProfession;
    if (p === null) return;
    setLinked(p);
    setPick(null);
    store.setNav({ pathProfession: null });
  }, [nav.pathProfession]);
  // The profession picked here, else the link's (none when it has no path
  // here: the page says so), else the first.
  const v: LevelingViewInfo | undefined = list.find((x) => pick !== null && x.profession === pick) ?? (linked !== null ? list.find((x) => x.profession === linked) : list[0]);
  // (What failed is said as such, never as a path that is not there.)
  if (!paths.loading && paths.error !== null && paths.data === undefined)
    return (
      <div class="card" style={{ flex: 1, display: "flex" }}>
        <NoRows of={paths} sheet>
          {null}
        </NoRows>
      </div>
    );
  if (!v) {
    const title = paths.loading ? L("Calcolo il percorso…", "Working out the path…") : linked !== null ? Lf("Nessun percorso per {profession}", "No path for {profession}", { profession: Fmt.profession(linked) }) : L("Nessun percorso da mostrare", "No path to show");
    return (
      <div class="card" style={{ flex: 1, display: "flex" }}>
        <EmptyState art="flask"
          icon={FlaskConical}
          title={title}
          message={L(
            "Il percorso compare per ogni professione di un tuo personaggio non ancora al massimo: servono il personaggio (dall'addon o da Battle.net), il catalogo delle ricette e i prezzi di questa casa. In gioco lo stesso percorso è nel pannello accanto alla finestra della professione.",
            "The path appears for every profession of a character of yours not at its top yet: it needs the character (from the addon or Battle.net), the recipe catalogue and this house's prices. In game the same path is in the panel beside the profession window.",
          )}
          link={!paths.loading && linked !== null && list.length > 0 ? { title: L("Mostra gli altri percorsi", "Show the other paths"), run: () => setLinked(null) } : undefined}
        />
      </div>
    );
  }
  return (
    <div class="col" style={{ gap: "var(--gap)" }}>
      {list.length > 1 && <Segmented value={v.profession} options={list.map((x) => ({ value: x.profession, label: `${x.profession_name} ${x.skill}` }))} onChange={setPick} />}
      <TileGrid class="cr-six">
        {/* Six tiles, one row or two of three: the crafts it takes are said with the skill. */}
        <MetricTile
          title={L("Abilità", "Skill")}
          value={`${v.skill} → ${v.to}`}
          detail={`${v.character} · ${v.profession_name}${v.to < v.target ? Lf(" · obiettivo {target}", " · target {target}", { target: v.target }) : ""} · ${isOne(v.crafts) ? Lf("{n} creazione", "{n} craft", { n: v.crafts }) : Lf("{n} creazioni", "{n} crafts", { n: v.crafts })}`}
        />
        <PathHeadline v={v} />
        <MetricTile
          title={L("Da tenere da parte", "To keep aside")}
          value={<Coins copper={v.keep_aside} />}
          detail={
            v.spare_crafts > 0
              ? Lf("per stare tranquilli 19 volte su 20: anche {spare_crafts} creazioni in più; prima di rivendere", "to be safe 19 times in 20: {spare_crafts} more crafts too; before selling back", { spare_crafts: v.spare_crafts })
              : L("materiali, ricette e ranghi, prima di rivendere", "materials, recipes and ranks, before selling back")
          }
        />
        <MetricTile title={L("Ricette e ranghi", "Recipes and ranks")} value={<Coins copper={v.cost_recipes + v.rank_costs + v.rank_fees} />} detail={L("compresi nel costo netto", "included in the net cost")} />
        <MetricTile title={L("Materiali", "Materials")} value={<Coins copper={v.cost_materials} />} />
        <MetricTile title={L("Rivendendo", "Selling back")} value={<Coins copper={v.recovered} />} tint="var(--profit)" />
      </TileGrid>
      {v.stop && (
        <div class="well caution" style={{ fontSize: "0.8125rem" }}>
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
              {
                key: "name",
                title: L("Oggetto", "Item"),
                sort: byText((b) => b.name),
                render: (b) => (
                  <>
                    <a {...link(() => store.openItem(b.item_id, b.name))}>{b.name}</a>
                    {b.convert_text && <div class="caption selectable">{b.convert_text}</div>}
                  </>
                ),
              },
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
