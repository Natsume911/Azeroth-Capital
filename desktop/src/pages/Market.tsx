// The market: every item of the auction house in a table (search, category,
// liquid only, the top 500 by an order, sortable columns) and the chosen
// item's detail beside it, as the Mac app's MarketView.swift.

import { useEffect, useMemo, useState } from "preact/hooks";
import { Search, Star } from "lucide-preact";
import { L, Lc, Lf, lang } from "../i18n";
import * as Fmt from "../format";
import { market, store, useKept, useLoad, useStore } from "../store";
import { engine, type MarketRow } from "../generated/engine";
import { byNum, byText, Chip, Coins, EmptyState, ItemIcon, ItemName, Select, Sparkline, Spinner, Table, Toggle, type Column } from "../components/ui";
import { MarketDetail } from "./MarketDetail";
import "./Market.css";

/** Sort keys for the column headers (missing values last). */
const soldKey = (r: MarketRow) => r.sold_per_day ?? -1;
const changeKey = (r: MarketRow) => r.change_24h ?? 0;
const supplyKey = (r: MarketRow) => r.liquidity.days_of_supply ?? Number.MAX_VALUE;
/** The week's move of the sparkline, first to last point. */
const weekKey = (r: MarketRow) => {
  const first = r.sparkline[0];
  const last = r.sparkline[r.sparkline.length - 1];
  return first !== undefined && last !== undefined && first > 0 ? last / first - 1 : 0;
};

function columns(): Column<MarketRow>[] {
  return [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((r) => r.name),
      render: (r) => (
        <div class="row mv-item" title={r.name}>
          <ItemIcon icon={r.icon} quality={r.quality} size={20} />
          {r.watched && <Star size={11} fill="var(--gold)" color="var(--gold)" style={{ flex: "none" }} />}
          <ItemName name={r.name} quality={r.quality} />
        </div>
      ),
    },
    { key: "min", title: L("Minimo", "Min"), num: true, width: 94, sort: byNum((r) => r.min_buyout), render: (r) => <Coins copper={r.min_buyout} /> },
    { key: "market", title: L("Mercato", "Market"), num: true, width: 94, sort: byNum((r) => r.market_value), render: (r) => <Coins copper={r.market_value} /> },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 72, sort: byNum((r) => r.quantity), render: (r) => Fmt.int(r.quantity) },
    { key: "sold", title: L("Venduti/gg", "Sold/day"), num: true, width: 76, sort: byNum(soldKey), help: L("Venduti al giorno", "Sold per day"), render: (r) => Fmt.sales(r.sold_per_day) },
    {
      key: "change",
      title: "24 h",
      num: true,
      width: 76,
      sort: byNum(changeKey),
      render: (r) => <span style={{ color: Fmt.signedColor(r.change_24h) }}>{Fmt.percent(r.change_24h)}</span>,
    },
    {
      key: "liquidity",
      title: L("Liquidità", "Liquidity"),
      width: 112,
      sort: byNum(supplyKey),
      help: L("Tempo per vendere tutto: quanto durerebbe quello in vendita al ritmo di vendita di oggi.", "Time to sell it all: how long what is on sale lasts at today's pace of sales."),
      render: (r) => (
        <span
          class="row"
          style={{ gap: "5px" }}
          title={L("Tempo per vendere tutto: quanto durerebbe quello in vendita al ritmo di vendita di oggi. ", "Time to sell it all: how long what is on sale lasts at today's pace of sales. ") + Fmt.GLOSSARY.liquidita()}
        >
          <Chip text={Fmt.liquidity(r.liquidity.grade)} color={Fmt.liquidityColor(r.liquidity.grade)} />
          <span class="caption num">{Fmt.days(r.liquidity.days_of_supply)}</span>
        </span>
      ),
    },
    { key: "week", title: L("7 gg", "7 d"), width: 84, sort: byNum(weekKey), render: (r) => <Sparkline values={r.sparkline} width={62} height={18} /> },
  ];
}

export function MarketPage() {
  const { nav } = useStore();
  // An item opened from another page: the table searches for it.
  const [query, setQuery] = useKept("query", () => store.nav.marketQuery ?? "");
  const [searched, setSearched] = useState(query);
  const [sort, setSort] = useKept("sort", "turnover");
  const [category, setCategory] = useKept("category", "");
  const [liquidOnly, setLiquidOnly] = useKept("liquid", false);

  useEffect(() => {
    const q = nav.marketQuery;
    if (q === null) return;
    setQuery(q);
    setSearched(q);
    setCategory("");
    setLiquidOnly(false);
    store.setNav({ marketQuery: null });
  }, [nav.marketQuery]);

  // Typing waits for a pause before searching.
  useEffect(() => {
    if (!query) {
      setSearched("");
      return;
    }
    const t = setTimeout(() => setSearched(query), 250);
    return () => clearTimeout(t);
  }, [query]);

  const table = useLoad(() => engine.marketTable(market(), searched, sort, 500, category, liquidOnly), [searched, sort, category, liquidOnly]);
  const t = table.data;
  const selected = nav.item;
  // The same columns while the language is: only the rows that change are drawn again.
  const shown = useMemo(() => columns(), [lang()]);

  return (
    <div class="page fill mv-page">
      <div class="row wrap mv-toolbar">
        <div class="mv-search">
          <Search size={14} />
          <input type="text" value={query} placeholder={L("Cerca per nome o ID", "Search by name or ID")} onInput={(e) => setQuery((e.target as HTMLInputElement).value)} />
        </div>
        {query && (
          <button class="btn link" title={L("Togli la ricerca e torna a tutto il mercato", "Clear the search and show the whole market")} onClick={() => setQuery("")}>
            {L("Mostra tutto", "Show all")}
          </button>
        )}
        <div class="grow" />
        <Select
          value={category}
          width={170}
          title={L("Categoria", "Category")}
          onChange={setCategory}
          options={[{ value: "", label: L("Tutte le categorie", "All categories") }, ...(t?.categories ?? []).map((c) => ({ value: c, label: Fmt.category(c) }))]}
        />
        <span title={L("Solo oggetti venduti almeno una volta al giorno.", "Only items sold at least once a day.")}>
          <Toggle checked={liquidOnly} onChange={setLiquidOnly} label={L("Solo liquidi", "Liquid only")} />
        </span>
        {/* Which 500 rows load; the column headers then sort what is shown. */}
        {t && t.total_items > 500 && (
          <label class="row" style={{ gap: "8px" }} title={L("Le prime 500 righe, in quest'ordine; le intestazioni delle colonne ordinano quelle mostrate.", "The top 500 rows, in this order; the column headers sort those shown.")}>
            <span class="muted">{L("Primi 500 per", "Top 500 by")}</span>
            <Select
              value={sort}
              width={160}
              onChange={setSort}
              options={[
                { value: "turnover", label: L("Oro scambiato", "Turnover") },
                { value: "velocity", label: L("Venduti al giorno", "Sold per day") },
                { value: "quantity", label: L("Quantità", "Quantity") },
                { value: "change", label: Lc("price", "Variazione", "Change") },
                { value: "price", label: L("Prezzo", "Price") },
                { value: "name", label: L("Nome", "Name") },
              ]}
            />
          </label>
        )}
      </div>
      <div class={`mv-body ${selected !== null ? "mv-open" : ""}`}>
        <div class="card mv-table">
          {t && t.rows.length > 0 ? (
            <>
              <Table rows={t.rows} columns={shown} rowKey={(r) => r.item_id} selected={selected} onRow={(r) => store.setNav({ item: r.item_id })} />
              <div class="row caption mv-footer">
                <span class="grow">{Lf("{rows} di {total_items} oggetti", "{rows} of {total_items} items", { rows: Fmt.int(t.rows.length), total_items: Fmt.int(t.total_items) })}</span>
                {table.loading && <Spinner />}
                <span>{Fmt.date(t.taken_at)}</span>
              </div>
            </>
          ) : t ? (
            <EmptyState art="lens" icon={Search} title={L("Nessun prezzo", "No prices")} message={L("Aggiorna il mercato o cambia ricerca.", "Refresh the market or change the search.")} />
          ) : (
            <div class="empty">{table.loading && <Spinner />}</div>
          )}
        </div>
        {selected !== null && (
          <aside class="card mv-detail">
            <MarketDetail key={selected} itemId={selected} onClose={() => store.setNav({ item: null })} />
          </aside>
        )}
      </div>
    </div>
  );
}
