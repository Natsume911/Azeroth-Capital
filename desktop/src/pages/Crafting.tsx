// The Production page, as the Mac app's CraftingView (Views/CraftingView.swift):
// the plan first (what to buy, craft and sell), then what to do with what you
// own, every recipe last.

import type { ComponentChildren } from "preact";
import { useMemo, useState } from "preact/hooks";
import { BadgeCheck, CircleExclamationPoint, ClipboardList, Clock, FlagTriangleRight, FlaskConical, Package, SquareFunction, X } from "lucide-preact";
import { call } from "../bridge";
import { L } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad, useStore } from "../store";
import { engine, type Craft, type LevelingStepInfo, type LevelingViewInfo, type Plan, type RecipeOfferInfo, type StockAdviceInfo } from "../generated/engine";
import { byNum, byText, Chip, Coins, EmptyState, ItemIcon, MetricTile, Money, MoneyField, Panel, Segmented, Select, Spinner, Table, TileGrid, Toggle, WarningChips, type Column } from "../components/ui";
import "./Crafting.css";

/** Swift's `String.capitalized`: every word with a capital first letter. */
function capitalized(s: string): string {
  return s.toLowerCase().replace(/(^|[^\p{L}\p{N}])(\p{L})/gu, (_, a: string, b: string) => a + b.toUpperCase());
}

export function CraftingPage() {
  const { nav } = useStore();
  const tab = ["lab", "stock", "recipes", "path"].includes(nav.craftingTab) ? nav.craftingTab : "planner";
  const characterId = nav.craftingCharacter;
  return (
    <div class={`page cr-page ${tab === "planner" ? "" : "fill"}`}>
      <div class="row wrap cr-head">
        {/* The plan first: what to buy, craft and sell; then what to do
            with what you own; every recipe last. */}
        <Segmented
          value={tab}
          options={[
            { value: "planner", label: L("Piano", "Plan") },
            { value: "stock", label: L("Le tue scorte", "Your stock") },
            { value: "lab", label: L("Tutte le ricette", "All recipes") },
            { value: "path", label: L("Percorso a 300", "Path to 300") },
            { value: "recipes", label: L("Ricette da comprare", "Recipes to buy") },
          ]}
          onChange={(v) => store.setNav({ craftingTab: v })}
        />
        <div class="grow" />
        <CharacterPicker value={characterId} onChange={(id) => store.setNav({ craftingCharacter: id })} />
      </div>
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
    { key: "cost", title: L("Costo", "Cost"), num: true, sort: byNum((c) => (c.complete ? c.cost : null)), render: (c) => (c.complete ? Fmt.money(c.cost) : "—") },
    { key: "revenue", title: L("Ricavo netto", "Net revenue"), num: true, sort: byNum((c) => c.revenue_net), render: (c) => <Coins copper={c.revenue_net} /> },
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
                title={L("Nessun craft da mostrare", "No crafts to show")}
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
  const row = (label: string, value: string) => (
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
      <Panel title={L("Economia del craft", "Craft economics")} class="cr-inner">
        <div class="col cr-tight">
          {row(L("Prezzo di vendita unitario", "Unit sale price"), Fmt.money(craft.sale_unit))}
          {row(L("Deposito perso atteso", "Expected deposit loss"), Fmt.money(craft.expected_deposit_loss))}
          {row(L("Ricavo netto (dopo il taglio)", "Net revenue (after cut)"), Fmt.money(craft.revenue_net))}
          {row(L("Probabilità di vendita", "Sell-through"), Fmt.ratio(craft.sell_through))}
          {row(L("Venduti al giorno", "Sold per day"), Fmt.number(craft.sold_per_day))}
        </div>
        <div class="cr-divider" />
        <div class="row cr-kv strong">
          <span class="grow">{L("Profitto per craft", "Profit per craft")}</span>
          <Money copper={craft.profit} signed />
        </div>
      </Panel>
      {craft.warnings.some((w) => w !== "estimated_prices") && <WarningChips codes={craft.warnings} />}
    </div>
  );
}

// -------------------------------------------------------------- planner

function Planner(p: { characterId: string | null }) {
  const { app } = useStore();
  const [budget, setBudget] = useState<number | null>(null);
  const [includeBank, setIncludeBank] = useState(true);
  // Built again when the data or the character change, or on "Build plan".
  const plan = useLoad(() => engine.productionPlan(market(), p.characterId, budget, includeBank), [p.characterId]);
  const pl = plan.data;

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
        <div class="grow" />
        {plan.loading && <Spinner />}
        <button class="btn primary" onClick={() => plan.reload()}>
          {L("Calcola piano", "Build plan")}
        </button>
      </div>
      {pl ? (
        <>
          <TileGrid>
            <MetricTile title={L("Disponibile", "Available")} value={Fmt.gold(pl.cash_available)} detail={L("dopo la riserva", "after reserve")} />
            <MetricTile title={L("Da spendere", "To spend")} value={Fmt.gold(pl.cash_needed)} />
            <MetricTile title={L("Profitto atteso", "Expected profit")} value={Fmt.gold(pl.expected_profit)} tint={Fmt.signedColor(pl.expected_profit)} />
          </TileGrid>
          {pl.crafts.length > 0 && <Cycle plan={pl} />}
          <Panel title={L("Produzione", "Production")}>
            <div class="col cr-lines">
              {pl.crafts.map((c) => (
                <div class="cr-line" key={c.spell_id}>
                  <span class="num cr-qty" style={{ width: "44px" }}>
                    {c.crafts}×
                  </span>
                  <div class="grow">
                    <div>{c.name}</div>
                    {c.event_note && <EventNote text={c.event_note} />}
                  </div>
                  <span class="caption">{L("spesa ", "spend ") + Fmt.money(c.cash)}</span>
                  <Money copper={c.expected_profit} signed />
                </div>
              ))}
            </div>
            {pl.crafts.length === 0 && <div class="muted">{L("Niente da produrre con questi vincoli.", "Nothing to craft with these constraints.")}</div>}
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
                    <div>
                      {s.name}
                      {s.from_vendor && <span class="cr-tag">{L("mercante", "vendor")}</span>}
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
          {pl.notes.length > 0 && (
            <div class="col cr-notes">
              {pl.notes.map((n, i) => (
                <div class="caption" key={i}>
                  {"· " + n}
                </div>
              ))}
            </div>
          )}
          <div class="caption">
            {L(
              "Il piano condivide budget e scorte tra le ricette, riduce il prezzo atteso man mano che aumenti l'offerta e non supera la tua quota del volume giornaliero. Compra e vendi sempre manualmente in gioco.",
              "The plan shares budget and stock between recipes, lowers the expected price as you add supply and never exceeds your share of daily volume. Always buy and sell manually in game.",
            )}
          </div>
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

function EventNote(p: { text: string }) {
  return (
    <div class="row cr-event">
      <FlagTriangleRight size={12} />
      <span>{p.text}</span>
    </div>
  );
}

/** The plan as three steps, and where each happens in the game. */
function Cycle(p: { plan: Plan }) {
  const pl = p.plan;
  const buying = pl.shopping.filter((s) => !s.from_vendor).length;
  const vendor = pl.shopping.filter((s) => s.from_vendor).length;
  const crafts = pl.crafts.reduce((n, c) => n + c.crafts, 0);
  const need = Fmt.money(pl.cash_needed);
  return (
    <Panel title={L("Il giro: compra, crea, vendi", "The cycle: buy, craft, sell")}>
      <div class="col cr-steps">
        <Step
          n={1}
          title={L("Compra i reagenti", "Buy the reagents")}
          summary={L(
            `${buying} all'asta` + (vendor > 0 ? `, ${vendor} dal mercante` : "") + ` · ${need}`,
            `${buying} at the auction house` + (vendor > 0 ? `, ${vendor} from a vendor` : "") + ` · ${need}`,
          )}
          how={L(
            'In gioco: con Auctionator, scheda Shopping, lista "Azeroth Capital · Spesa" (quantità e prezzo massimo già impostati); senza, il nostro pannello all\'asta, scheda Compra. I reagenti da mercante li compri col pannello accanto al mercante.',
            'In game: with Auctionator, Shopping tab, list "Azeroth Capital · Shopping" (quantity and price ceiling set); without it, our auction panel, Buy tab. Vendor reagents come from the panel beside the merchant.',
          )}
        />
        <Step
          n={2}
          title={L("Crea", "Craft")}
          summary={
            L(`${crafts} craft: `, `${crafts} crafts: `) +
            pl.crafts
              .slice(0, 3)
              .map((c) => `${c.crafts}× ${c.name}`)
              .join(", ")
          }
          how={L(
            'Gli acquisti arrivano per posta: raccoglili (pulsante Raccogli tutto accanto alla posta). Poi apri la professione: accanto compare "da creare" con questi craft, un clic per lotto.',
            'Purchases arrive by mail: collect them (Collect all, beside the mailbox). Then open the profession: "to craft" appears beside it with these crafts, one click per batch.',
          )}
        />
        <Step
          n={3}
          title={L("Vendi", "Sell")}
          summary={L(`Profitto atteso ${Fmt.money(pl.expected_profit)}`, `Expected profit ${Fmt.money(pl.expected_profit)}`)}
          how={L(
            "Metti all'asta i prodotti: con Auctionator, scheda Vendi; senza, il nostro pannello, scheda Vendi. Il tooltip dell'oggetto mostra il prezzo consigliato e il minimo sotto cui non scendere.",
            "List the products: with Auctionator, Selling tab; without it, our panel, Sell tab. The item's tooltip shows the suggested price and the floor not to go below.",
          )}
        />
      </div>
    </Panel>
  );
}

function Step(p: { n: number; title: string; summary: string; how: string }) {
  return (
    <div class="cr-step">
      <span class="cr-step-n num">{p.n}</span>
      <div class="col cr-step-text">
        <div class="cr-step-head">
          <span class="cr-step-title">{p.title}</span>
          <span class="caption">{p.summary}</span>
        </div>
        <div class="caption">{p.how}</div>
      </div>
    </div>
  );
}

/** What the plan takes from what the character owns, and how fresh that
    inventory is: a bank seen days ago may no longer hold those reagents. */
function StockPanel(p: { plan: Plan }) {
  const pl = p.plan;
  return (
    <Panel title={L("Dalle tue scorte", "From your stock")}>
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
      <div class="caption">
        {L(
          "Borse, banca e posta si aggiornano quando l'addon le vede: apri banca e posta in gioco, poi /reload.",
          "Bags, bank and mail update when the addon sees them: open the bank and the mailbox in game, then /reload.",
        )}
      </div>
    </Panel>
  );
}

// ---------------------------------------------------------------- stock

/** Every material the characters own, with its best use. */
function StockAdvice() {
  const advice = useLoad(() => engine.stockAdvice(market()), []);
  const rows = advice.data ?? [];
  const columns: Column<StockAdviceInfo>[] = [
    {
      key: "name",
      title: L("Materiale", "Material"),
      sort: byText((a) => a.name),
      render: (a) => {
        const holders = a.holders.map((h) => `${h.character} · ${Fmt.location(h.location)} ${h.quantity}`).join(", ");
        return (
          <div class="cr-material">
            <div class="cr-ellipsis" title={a.name}>
              {a.name}
            </div>
            <div class="cr-ellipsis cr-holders" title={holders}>
              {holders}
            </div>
          </div>
        );
      },
    },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 64, sort: byNum((a) => a.quantity), render: (a) => a.quantity },
    {
      key: "action",
      title: L("Consiglio", "Advice"),
      width: 90,
      sort: byText((a) => Fmt.stockAction(a.action)),
      render: (a) => <Chip text={Fmt.stockAction(a.action)} color={Fmt.stockColor(a.action)} />,
    },
    {
      // The advice takes the room left, on up to four lines.
      key: "detail",
      title: L("Cosa fare", "What to do"),
      render: (a) => {
        const text = stockDetail(a);
        return (
          <div class="cr-advice" title={text}>
            {text}
          </div>
        );
      },
    },
    { key: "value", title: L("Valore", "Value"), num: true, sort: byNum((a) => a.value), render: (a) => <Coins copper={a.value} /> },
    {
      key: "sell",
      title: L("Venduto subito", "Sold as is"),
      num: true,
      sort: byNum((a) => a.sell_net),
      render: (a) => (
        <span class="muted">
          <Coins copper={a.sell_net} />
        </span>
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
          "Importa i personaggi con l'addon (borse, banca e posta) e aggiorna il mercato: qui comparirà, per ogni materiale, se conviene craftarlo, venderlo o tenerlo.",
          "Import your characters with the addon (bags, bank and mail) and refresh the market: for each material you will see whether to craft it, sell it or keep it.",
        )}
      />
    );
  }
  return (
    <div class="cr-stock">
      {body}
      <div class="caption cr-footnote">
        {L(
          "Somma le scorte di tutti i personaggi di questa casa d'aste. Un craft è consigliato solo se rende almeno 50 argento e il 3% più che vendere i materiali, entro due giorni di vendite (un'asta lunga) e i cooldown. I craft condividono i reagenti: per un piano completo usa la scheda Piano.",
          "Adds up the stock of every character of this auction house. A craft is advised only when it beats selling the materials by at least 50 silver and 3%, within two days of sales (one long auction) and cooldowns. Crafts share reagents: for a complete plan use the Plan tab.",
        )}
      </div>
    </div>
  );
}

function stockDetail(a: StockAdviceInfo): string {
  switch (a.action) {
    case "craft": {
      const c = a.craft;
      if (!c) return "";
      const sold = Fmt.number(c.product_sold_per_day);
      const gain = Fmt.money(c.total_gain);
      let s = L(
        `Crea ${c.crafts}× ${c.recipe} con ${c.crafter}: +${gain} rispetto a vendere. Il mercato ne compra circa ${sold} al giorno: di più non conviene.`,
        `Craft ${c.crafts}× ${c.recipe} with ${c.crafter}: +${gain} over selling. The market buys about ${sold} a day: more does not pay.`,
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

/** Recipes as investments: every recipe item on sale here that a character
 *  of the account could learn, with what it costs and in how long it pays
 *  for itself. The same rule as the addon's tooltip on a recipe item. */
function RecipesToBuy() {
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
    { key: "price", title: L("Prezzo", "Price"), num: true, sort: byNum((o) => o.price), render: (o) => <Coins copper={o.price} />, help: L("L'asta più economica della ricetta.", "The recipe's cheapest auction.") },
    { key: "profit", title: L("Profitto a craft", "Profit a craft"), num: true, sort: byNum((o) => o.profit), render: (o) => (o.profit === null ? "—" : <Money copper={o.profit} signed />) },
    { key: "sold", title: L("Venduti/giorno", "Sold/day"), num: true, sort: byNum((o) => o.sold_per_day), render: (o) => Fmt.number(o.sold_per_day) },
    { key: "back", title: L("Si ripaga in", "Pays back in"), num: true, sort: byNum((o) => o.days_to_pay_back), render: (o) => (o.crafts_to_pay_back === null ? "—" : `${o.crafts_to_pay_back} ${L("craft", "crafts")}${o.days_to_pay_back !== null ? ` · ${Fmt.days(o.days_to_pay_back)}` : ""}`) },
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
        <span title={o.reason}>
          <Chip text={verdictLabel(o.verdict)} color={VERDICT_COLOR[o.verdict]} />
        </span>
      ),
    },
  ];
  return (
    <div class="col" style={{ gap: "var(--gap)", minHeight: 0, flex: 1 }}>
      <div class="row">
        <div class="caption grow">
          {L(
            "Le ricette in vendita qui che un tuo personaggio può imparare: quanto costano, quanto rende un craft ai prezzi di oggi e in quanto tempo si ripagano vendendo la tua parte delle vendite del prodotto (un decimo). Passa il mouse sul giudizio per il perché.",
            "The recipes on sale here that a character of yours can learn: what they cost, what one craft earns at today's prices, and how soon they pay for themselves selling your share of the product's sales (a tenth). Hover the verdict for the reason.",
          )}
        </div>
        <Toggle checked={all} onChange={setAll} label={L("Anche quelle che non convengono", "Also those not worth it")} />
      </div>
      <div class="card" style={{ flex: 1, minHeight: 0, display: "flex" }}>
        {rows.length ? (
          <Table rows={rows} columns={columns} rowKey={(o) => o.item_id} />
        ) : (
          <EmptyState
            icon={FlaskConical}
            title={offers.loading ? L("Cerco le ricette in vendita…", "Looking for recipes on sale…") : L("Nessuna ricetta da comprare ora", "No recipe to buy right now")}
            message={L(
              "Qui compaiono le ricette, gli schemi e le formule in vendita in questa casa che un tuo personaggio può usare. Servono il catalogo delle ricette (si scarica da solo) e i tuoi personaggi con le loro professioni (dall'addon o da Battle.net).",
              "Here appear the recipes, patterns and formulas on sale in this house that a character of yours can use. It needs the recipe catalogue (downloaded by itself) and your characters with their professions (from the addon or Battle.net).",
            )}
          />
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
      return L(`Dall'istruttore, stima (${s.learn_skill})`, `From the trainer, estimated (${s.learn_skill})`);
    case "vendor":
      return L("Dal mercante", "From a merchant");
    case "auction":
      return L("All'asta", "At auction");
    default:
      return s.learn;
  }
}

function PathStep(p: { s: LevelingStepInfo }) {
  const s = p.s;
  const [open, setOpen] = useState(false);
  if (s.kind === "rank") {
    return (
      <div class="well col" style={{ gap: "4px", borderLeft: "3px solid var(--gold)" }}>
        <div class="row">
          <span class="strong gold">{s.title}</span>
          <span class="caption">{L(`da abilità ${s.from}`, `from skill ${s.from}`)}</span>
          <div class="grow" />
          {s.extra_cost > 0 && <Coins copper={s.extra_cost} />}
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
        <Chip text={learnLabel(s)} color={s.learn === "known" ? "var(--profit)" : "var(--gold)"} />
        <span class="num" style={{ width: "120px" }} title={L(`Bastano 19 volte su 20: ${s.crafts_95}`, `Enough 19 times in 20: ${s.crafts_95}`)}>
          {s.crafts} {L("craft", "crafts")}
        </span>
        <span style={{ width: "120px", textAlign: "right" }} title={L("Netto della tappa: ricavi meno costi", "The step's net: revenue less costs")}>
          <Money copper={s.net} signed />
        </span>
      </div>
      <div class="caption" style={{ paddingLeft: "84px" }}>
        {s.reagents.map((r) => `${r.quantity}× ${r.name}`).join(" · ")}
        {s.made > 0 && ` — ${L("ne fai", "makes")} ${s.made}: ${s.to_auction} ${L("all'asta", "to auction")}, ${s.to_vendor} ${L("al mercante", "to the merchant")}`}
      </div>
      {open && (
        <div class="col" style={{ gap: "2px", paddingLeft: "84px" }}>
          {s.lines.map((l, i) => (
            <div key={i} class="caption" style={{ color: "var(--text)" }}>
              {l}
            </div>
          ))}
        </div>
      )}
    </div>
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
        <MetricTile title={L("Costo netto", "Net cost")} value={Fmt.gold(-v.net)} detail={L("materiali e ricette, meno ciò che rivendi", "materials and recipes, less what you sell back")} tint={v.net < 0 ? "var(--loss)" : "var(--profit)"} />
        <MetricTile title={L("Materiali", "Materials")} value={Fmt.gold(v.cost_materials)} detail={v.rank_costs > 0 ? L(`più ${Fmt.gold(v.rank_costs)} per i gradi`, `plus ${Fmt.gold(v.rank_costs)} for the ranks`) : undefined} />
        <MetricTile title={L("Ricette", "Recipes")} value={Fmt.gold(v.cost_recipes)} />
        <MetricTile title={L("Rivendendo", "Selling back")} value={Fmt.gold(v.recovered)} tint="var(--profit)" />
        <MetricTile title={L("Craft", "Crafts")} value={String(v.crafts)} detail={v.spare_crafts > 0 ? L(`+${v.spare_crafts} per stare tranquilli (19 su 20)`, `+${v.spare_crafts} to be safe (19 in 20)`) : undefined} />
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
              { key: "name", title: L("Oggetto", "Item"), sort: byText((b) => b.name), render: (b) => <a onClick={() => store.openItem(b.item_id)}>{b.name}</a> },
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
