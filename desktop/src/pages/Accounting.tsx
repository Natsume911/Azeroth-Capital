// The ledger: income, expenses and realised profit over a period, every
// entry (from the game's invoices, or added by hand), CSV export. Port of
// the Mac app's AccountingView and AddEntrySheet.

import type { ComponentChildren } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import { Check, Minus, Plus, Share, Trash } from "lucide-preact";
import { L } from "../i18n";
import * as Fmt from "../format";
import { call } from "../bridge";
import { act, useLoad } from "../store";
import { engine, type CraftResultInfo, type DurationRecordInfo, type LedgerLine } from "../generated/engine";
import { Chip, Coins, Confirm, Dialog, HelpTip, MetricTile, Money, MoneyField, Panel, Select, Table, TileGrid, byNum, byText, type Column } from "../components/ui";
import "./Accounting.css";

function kindName(k: string): string {
  switch (k) {
    case "sale":
      return L("Vendita", "Sale");
    case "purchase":
      return L("Acquisto", "Purchase");
    case "deposit_lost":
      return L("Deposito perso", "Deposit lost");
    case "vendor_purchase":
      return L("Acquisto mercante", "Vendor purchase");
    case "vendor_sale":
      return L("Vendita mercante", "Vendor sale");
    case "crafted":
      return L("Creato", "Crafted");
    default:
      return L("Altro", "Other");
  }
}

function range(days: number): { from: number; to: number } {
  const to = Math.floor(Date.now() / 1000);
  return { from: to - days * 86_400, to };
}

export function AccountingPage() {
  const [days, setDays] = useState(30);
  const [showAdd, setShowAdd] = useState(false);
  const [done, setDone] = useState<string | null>(null);
  const [deleting, setDeleting] = useState<LedgerLine | null>(null);
  const report = useLoad(() => {
    const r = range(days);
    return engine.profitAndLoss(r.from, r.to);
  }, [days]);
  const entries = useLoad(() => {
    const r = range(days);
    return engine.ledgerEntries(r.from, r.to);
  }, [days]);
  const reload = () => {
    report.reload();
    entries.reload();
  };

  useEffect(() => {
    if (!done) return;
    const t = setTimeout(() => setDone(null), 5000);
    return () => clearTimeout(t);
  }, [done]);

  const exportCsv = async () => {
    const r = range(days);
    let saved = false;
    await act(async () => {
      const text = await engine.ledgerCsv(r.from, r.to);
      saved = await call<boolean>("app.save_text", { name: L("contabilita.csv", "ledger.csv"), text });
    });
    if (saved) setDone(L("Contabilità esportata.", "Ledger exported."));
  };

  const remove = async (e: LedgerLine) => {
    await act(() => engine.deleteLedgerEntry(e.id));
    reload();
  };

  const r = report.data;
  const rows = entries.data ?? [];
  // No other player's name is kept (the invoices' buyers and sellers are
  // forgotten): the ledger has no counterparty column.
  const columns: Column<LedgerLine>[] = [
    { key: "at", title: L("Data", "Date"), sort: byNum((e) => e.at), render: (e) => <span class="ac-nowrap">{Fmt.date(e.at)}</span> },
    { key: "kind", title: L("Tipo", "Type"), sort: byText((e) => kindName(e.kind)), render: (e) => <span class="ac-nowrap">{kindName(e.kind)}</span> },
    {
      key: "item",
      title: L("Oggetto", "Item"),
      sort: byText((e) => e.item_name),
      render: (e) => (
        <span class="ac-item" title={e.item_name}>
          {e.item_name}
        </span>
      ),
    },
    { key: "qty", title: L("Qtà", "Qty"), num: true, width: 60, sort: byNum((e) => e.quantity), render: (e) => e.quantity },
    { key: "amount", title: L("Importo", "Amount"), num: true, sort: byNum((e) => e.amount), render: (e) => <Money copper={e.amount} signed /> },
    { key: "fee", title: L("Taglio", "Cut"), num: true, sort: byNum((e) => e.fee), render: (e) => (e.fee > 0 ? <Coins copper={e.fee} /> : "") },
  ];
  columns.push({
    key: "delete",
    title: "",
    width: 34,
    render: (e) => (
      <button
        class="btn icon ac-delete"
        title={L("Elimina…", "Delete…")}
        aria-label={L("Elimina…", "Delete…")}
        onClick={(ev) => {
          ev.stopPropagation();
          setDeleting(e);
        }}
      >
        <Trash size={14} />
      </button>
    ),
  });

  return (
    <div class="page ac-page">
      <div class="ac-bar">
        <span class="ac-period">
          <label class="ac-period">
            <span class="muted">{L("Periodo", "Period")}</span>
            <Select
              value={days}
              onChange={setDays}
              width={150}
              options={[
                { value: 7, label: L("7 giorni", "7 days") },
                { value: 30, label: L("30 giorni", "30 days") },
                { value: 90, label: L("90 giorni", "90 days") },
                { value: 365, label: L("1 anno", "1 year") },
              ]}
            />
          </label>
          <HelpTip>
            {L(
              "Le vendite e gli acquisti all'asta arrivano dalle fatture nella posta in gioco (apri la cassetta postale con l'addon attivo). Il profitto per oggetto usa il costo FIFO degli acquisti registrati; un oggetto creato costa i reagenti che ha consumato (l'addon conta le creazioni dalla versione 0.6). Ciò che hai raccolto da te non ha costo.",
              "Auction sales and purchases come from the invoices in your in-game mailbox (open the mailbox with the addon enabled). Per-item profit uses the FIFO cost of recorded purchases; a crafted item costs the reagents it used up (the addon counts crafts from version 0.6). What you gathered yourself has no cost.",
            )}
          </HelpTip>
        </span>
        <div class="grow" />
        {done && (
          <span class="ac-done">
            <Check size={14} />
            {done}
          </span>
        )}
        <button class="btn" onClick={() => void exportCsv()}>
          <Share size={15} />
          {L("Esporta CSV", "Export CSV")}
        </button>
        <button class="btn" onClick={() => setShowAdd(true)}>
          <Plus size={15} />
          {L("Registra movimento", "Add entry")}
        </button>
      </div>
      {r && (
        <TileGrid>
          <MetricTile title={L("Entrate", "Income")} value={<Coins copper={r.income} />} tint="var(--profit)" />
          <MetricTile title={L("Uscite", "Expenses")} value={<Coins copper={r.expenses} />} tint="var(--loss)" />
          <MetricTile title={L("Flusso netto", "Net flow")} value={<Money copper={r.net_cash_flow} signed />} />
          <MetricTile title={L("Tagli d'asta pagati", "Auction cuts paid")} value={<Coins copper={r.fees_paid} />} />
          <MetricTile
            title={L("Profitto realizzato", "Realised profit")}
            value={<Money copper={r.realized_profit} signed />}
            help={L(
              "Costo FIFO: ogni pezzo venduto costa quanto i primi acquisti registrati ancora non venduti; un oggetto creato costa i reagenti che ha consumato.",
              "FIFO cost: each unit sold costs what the earliest recorded purchases not yet sold cost; a crafted item costs the reagents it used up.",
            )}
            detail={
              r.units_without_cost > 0 ? (
                <Chip
                  text={L(`${Fmt.int(r.units_without_cost)} pz senza costo`, `${Fmt.int(r.units_without_cost)} units without cost`)}
                  color="var(--caution)"
                  title={L(`${r.units_without_cost} pezzi venduti senza costo noto`, `${r.units_without_cost} units sold with no known cost`)}
                />
              ) : (
                L("acquisti e creazioni al loro costo", "purchases and crafts at their cost")
              )
            }
          />
        </TileGrid>
      )}
      <TrackRecord />
      <CraftResults days={days} />
      <div class="card ac-ledger">
        <Table rows={rows} columns={columns} rowKey={(e) => e.id} />
      </div>
      {showAdd && <AddEntry onClose={() => setShowAdd(false)} onSave={reload} />}
      {deleting && (
        <Confirm
          title={L("Eliminare questo movimento?", "Delete this entry?")}
          body={`${Fmt.date(deleting.at)} · ${kindName(deleting.kind)} · ${deleting.quantity}× ${deleting.item_name} · ${Fmt.signedCoins(deleting.amount)}`}
          confirm={L("Elimina", "Delete")}
          onClose={() => setDeleting(null)}
          onConfirm={() => void remove(deleting)}
        />
      )}
    </div>
  );
}

// ------------------------------------------------- your own auctions

/** Closed cases from which the share of the advised price is said. */
const PRICE_FROM = 30;
/** Closed lots from which the score of the chances of selling is given (behind "?"). */
const BRIER_FROM = 50;

/** A count and its word, singular or plural: `1 venduta`, `7 vendute`. */
function counted(n: number, one: string, many: string): ComponentChildren {
  return (
    <>
      <b class="num">{Fmt.int(n)}</b> {n === 1 ? one : many}
    </>
  );
}

/** One length of auction in a sentence: sold, expired, deposits lost; sold in part, cancelled and on sale when there are any. */
function LengthLine(p: { d: DurationRecordInfo }) {
  const d = p.d;
  const parts: ComponentChildren[] = [counted(d.sold, L("venduta", "sold"), L("vendute", "sold"))];
  if (d.partly > 0) parts.push(counted(d.partly, L("venduta in parte", "sold in part"), L("vendute in parte", "sold in part")));
  parts.push(counted(d.expired, L("scaduta", "expired"), L("scadute", "expired")));
  if (d.cancelled > 0) parts.push(counted(d.cancelled, L("annullata", "cancelled"), L("annullate", "cancelled")));
  if (d.open > 0) parts.push(counted(d.open, L("in vendita", "on sale"), L("in vendita", "on sale")));
  parts.push(
    d.deposits_lost > 0 ? (
      <>
        <Coins copper={d.deposits_lost} /> {L("di depositi persi", "of deposits lost")}
      </>
    ) : (
      L("nessun deposito perso", "no deposit lost")
    ),
  );
  return (
    <div class="ac-length">
      <span class="ac-length-head">{L(`Le tue aste da ${d.hours} ore:`, `Your ${d.hours}-hour auctions:`)}</span>{" "}
      {parts.map((x, i) => (
        <span key={i}>
          {i > 0 ? ", " : ""}
          {x}
        </span>
      ))}
      .
    </div>
  );
}

/**
 * The player's own auctions of the last 30 days, as the addon recorded
 * them: under 10 ended, only how many; from 10, the counts by length; from
 * 30, what the app said beside what happened, and what is normal for that
 * many.
 */
function TrackRecord() {
  const record = useLoad(() => engine.trackRecord(), [], { quiet: true });
  const t = record.data;
  if (!t) return null;
  const sentences = t.level === "sentences";
  const help: string[] = [
    L(
      "L'addon registra ogni asta che metti e come finisce: dalla lista delle tue aste, dalla posta e dai messaggi del gioco. Gli ultimi 30 giorni, tutti i personaggi.",
      "The addon records every auction you post and how it ends: from your auctions list, the mail and the game's messages. The last 30 days, every character.",
    ),
    L(
      "Con meno di 10 aste chiuse l'app dice solo quante sono; da 10 i conti per durata; da 30 mette ciò che ti ha detto accanto a ciò che è successo, con quanto è normale per quel numero di casi.",
      "With fewer than 10 auctions ended the app only says how many; from 10, the counts by length; from 30 it sets what it told you beside what happened, with what is normal for that many cases.",
    ),
  ];
  if (sentences && t.said_within_day > 0) {
    help.push(
      L(
        "«Normale»: se la frase fosse giusta 8 volte su 10, il conto cadrebbe in questo intervallo 9 volte su 10.",
        "“Normal”: if the words were right 8 times in 10, the count would fall in this range 9 times in 10.",
      ),
    );
  }
  if (t.sell_brier !== null && t.sell_cases >= BRIER_FROM) {
    help.push(
      L(
        `Errore delle probabilità di vendita (punteggio di Brier): ${Fmt.number(t.sell_brier, 2)} su ${Fmt.int(t.sell_cases)} lotti; 0 è perfetto, 0,25 è tirare a sorte.`,
        `Error of the chances of selling (Brier score): ${Fmt.number(t.sell_brier, 2)} over ${Fmt.int(t.sell_cases)} batches; 0 is perfect, 0.25 is a coin toss.`,
      ),
    );
  }
  const lengths = t.by_duration.filter((d) => d.posted > 0);
  return (
    <Panel title={L("Le tue aste", "Your auctions")} help={help} trailing={<span class="caption">{L("ultimi 30 giorni", "last 30 days")}</span>}>
      {t.level === "few" ? (
        <div class="col" style={{ gap: "2px" }}>
          <div class="ac-record-main">{L(`Ancora pochi risultati: ${Fmt.int(t.closed)}`, `Still few results: ${Fmt.int(t.closed)}`)}</div>
          <div class="caption">{L("I primi risultati arrivano dopo le prime aste chiuse.", "The first results come after your first auctions end.")}</div>
        </div>
      ) : (
        <div class="col" style={{ gap: "8px" }}>
          {sentences && t.said_within_day > 0 && (
            <div class="ac-record-main">
              {L(
                `Quando ti abbiamo detto “vende in giornata” è successo ${Fmt.int(t.came_true)} volte su ${Fmt.int(t.said_within_day)} (tra ${Fmt.int(t.normal_low)} e ${Fmt.int(t.normal_high)} è normale).`,
                `When we said “sells within the day” it did ${Fmt.int(t.came_true)} times out of ${Fmt.int(t.said_within_day)} (${Fmt.int(t.normal_low)} to ${Fmt.int(t.normal_high)} is normal).`,
              )}
            </div>
          )}
          {sentences && t.price_realised !== null && t.price_cases >= PRICE_FROM && (
            <div class="ac-record-main">
              {L(
                `Hai incassato in mediana il ${Fmt.ratio(t.price_realised)} del prezzo che avevamo previsto.`,
                `You were paid, at the median, ${Fmt.ratio(t.price_realised)} of the price we expected.`,
              )}
            </div>
          )}
          {lengths.length > 0 && (
            <div class="ac-lengths">
              {lengths.map((d) => (
                <LengthLine key={d.hours} d={d} />
              ))}
            </div>
          )}
          {t.advice_open > 0 && (
            <div class="caption">
              {t.advice_open === 1
                ? L("1 lotto è ancora in vendita: non è contato.", "1 batch is still on sale: not counted.")
                : L(`${Fmt.int(t.advice_open)} lotti sono ancora in vendita: non sono contati.`, `${Fmt.int(t.advice_open)} batches are still on sale: not counted.`)}
            </div>
          )}
        </div>
      )}
    </Panel>
  );
}

// ------------------------------------------- crafts: expected and realised

/** Each recipe crafted in the period: what the app expected when you made
 *  it, beside what its units brought once sold. */
function CraftResults(p: { days: number }) {
  const rows = useLoad(() => {
    const r = range(p.days);
    return engine.craftResults(r.from, r.to);
  }, [p.days], { quiet: true });
  const list = rows.data ?? [];
  if (!list.length) return null;
  const gap = (r: CraftResultInfo) => (r.expected_profit_of_sold === null ? null : r.realized - r.expected_profit_of_sold);
  const columns: Column<CraftResultInfo>[] = [
    {
      key: "recipe",
      title: L("Ricetta", "Recipe"),
      sort: byText((r) => r.recipe),
      render: (r) => (
        <div>
          <div>{r.recipe}</div>
          <div class="caption">{r.product_name}</div>
        </div>
      ),
    },
    { key: "made", title: L("Creati", "Made"), num: true, sort: byNum((r) => r.units_made), render: (r) => <span title={L(`${r.crafts} creazioni in ${r.batches} lotti`, `${r.crafts} crafts in ${r.batches} batches`)}>{r.units_made}</span> },
    { key: "sold", title: L("Venduti", "Sold"), num: true, sort: byNum((r) => r.units_sold), render: (r) => `${r.units_sold} / ${r.units_made}` },
    { key: "exp_unit", title: L("Previsto al pezzo", "Expected a unit"), num: true, sort: byNum((r) => r.expected_net_per_unit), render: (r) => <Money copper={r.expected_net_per_unit} />, help: L("Netto al pezzo che l'app si aspettava quando hai creato.", "Net a unit the app expected when you crafted.") },
    {
      key: "real_unit",
      title: L("Realizzato al pezzo", "Realised a unit"),
      num: true,
      sort: byNum((r) => r.realized_net_per_unit),
      render: (r) => (
        <span style={{ color: r.realized_net_per_unit !== null && r.expected_net_per_unit !== null ? Fmt.signedColor(r.realized_net_per_unit - r.expected_net_per_unit) : undefined }}>
          <Money copper={r.realized_net_per_unit} />
        </span>
      ),
    },
    { key: "exp", title: L("Profitto previsto", "Expected profit"), num: true, sort: byNum((r) => r.expected_profit_of_sold), render: (r) => (r.expected_profit_of_sold === null ? "—" : <Money copper={r.expected_profit_of_sold} signed />), help: L("Sui pezzi venduti.", "On the units sold.") },
    { key: "real", title: L("Profitto realizzato", "Realised profit"), num: true, sort: byNum((r) => r.realized), render: (r) => <Money copper={r.realized} signed /> },
    { key: "gap", title: L("Differenza", "Difference"), num: true, sort: byNum(gap), render: (r) => (gap(r) === null ? "—" : <Money copper={gap(r)} signed />) },
  ];
  const own = list.some((r) => r.own_reagent_units > 0);
  return (
    <Panel
      title={L("Creazioni: previsto e realizzato", "Crafts: expected and realised")}
      help={[
        L(
          "Previsto: ciò che l'app si aspettava quando hai creato, ai prezzi di quel momento. Realizzato: quanto hanno reso i pezzi venduti, al netto del taglio, meno i reagenti comprati per loro (FIFO). I pezzi non ancora venduti restano fuori finché non si vendono.",
          "Expected: what the app expected when you crafted, at that moment's prices. Realised: what the units sold brought, net of the cut, less the reagents bought for them (FIFO). Units not sold yet stay out until they sell.",
        ),
        ...(own
          ? [
              L(
                "I reagenti raccolti da te non hanno costo: il profitto realizzato può superare il previsto, che li conta al prezzo di mercato.",
                "Reagents you gathered yourself have no cost: the realised profit can beat the expected one, which counts them at market price.",
              ),
            ]
          : []),
      ]}
    >
      <Table rows={list} columns={columns} rowKey={(r) => r.spell_id} initialSort={{ key: "real", desc: true }} />
    </Panel>
  );
}

// -------------------------------------------------------------- add entry

function AddEntry(p: { onClose: () => void; onSave: () => void }) {
  const [kind, setKind] = useState("sale");
  const [item, setItem] = useState("");
  const [quantity, setQuantity] = useState(1);
  const [qtyText, setQtyText] = useState("1");
  const [note, setNote] = useState("");
  // The amount as the field last committed it (Enter or leaving the field),
  // read at once by Save.
  const amount = useRef<number | null>(null);
  const [saving, setSaving] = useState(false);
  const itemRef = useRef<HTMLInputElement>(null);
  useEffect(() => itemRef.current?.focus(), []);

  const setQty = (q: number) => {
    const v = Math.min(10_000, Math.max(1, Math.round(q)));
    setQuantity(v);
    setQtyText(String(v));
  };

  const save = async () => {
    const a = amount.current;
    if (saving || a === null || a <= 0 || !item.trim()) return;
    setSaving(true);
    const signed = ["purchase", "vendor_purchase"].includes(kind) ? -a : a;
    await act(() => engine.addLedgerEntry("manual", kind, item.trim(), null, quantity, signed, note.trim() ? note.trim() : null));
    p.onSave();
    p.onClose();
  };

  return (
    <Dialog onClose={p.onClose}>
      <h2>{L("Registra movimento", "Add entry")}</h2>
      <form
        class="ac-form"
        onSubmit={(e) => {
          e.preventDefault();
          void save();
        }}
      >
        <label class="ac-label" for="ac-kind">
          {L("Tipo", "Type")}
        </label>
        <div>
          <select id="ac-kind" value={kind} onChange={(e) => setKind((e.target as HTMLSelectElement).value)} style={{ width: "220px" }}>
            <option value="sale">{L("Vendita", "Sale")}</option>
            <option value="purchase">{L("Acquisto", "Purchase")}</option>
            <option value="vendor_purchase">{L("Acquisto mercante", "Vendor purchase")}</option>
            <option value="vendor_sale">{L("Vendita mercante", "Vendor sale")}</option>
            <option value="manual">{L("Altro", "Other")}</option>
          </select>
        </div>

        <label class="ac-label" for="ac-item">
          {L("Oggetto", "Item")}
        </label>
        <input id="ac-item" ref={itemRef} type="text" value={item} onInput={(e) => setItem((e.target as HTMLInputElement).value)} />

        <span class="ac-label">{L(`Quantità: ${quantity}`, `Quantity: ${quantity}`)}</span>
        <div class="ac-stepper">
          <button type="button" class="btn" disabled={quantity <= 1} onClick={() => setQty(quantity - 1)} aria-label="−1">
            <Minus size={14} />
          </button>
          <input
            type="text"
            inputMode="numeric"
            value={qtyText}
            onInput={(e) => {
              const t = (e.target as HTMLInputElement).value;
              setQtyText(t);
              if (/^\d+$/.test(t.trim()) && Number(t) >= 1) setQuantity(Math.min(10_000, Number(t)));
            }}
            onBlur={() => setQty(quantity)}
            onKeyDown={(e) => {
              if (e.key === "ArrowUp") (e.preventDefault(), setQty(quantity + 1));
              if (e.key === "ArrowDown") (e.preventDefault(), setQty(quantity - 1));
            }}
          />
          <button type="button" class="btn" disabled={quantity >= 10_000} onClick={() => setQty(quantity + 1)} aria-label="+1">
            <Plus size={14} />
          </button>
        </div>

        <span class="ac-label">{L("Importo (es. 12g 50s)", "Amount (e.g. 12g 50s)")}</span>
        <div>
          <MoneyField
            value={null}
            onChange={(v) => {
              amount.current = v;
            }}
          />
        </div>

        <label class="ac-label" for="ac-note">
          {L("Nota", "Note")}
        </label>
        <input id="ac-note" type="text" value={note} onInput={(e) => setNote((e.target as HTMLInputElement).value)} />

        <div class="ac-actions">
          <button type="button" class="btn" onClick={p.onClose}>
            {L("Annulla", "Cancel")}
          </button>
          <button type="submit" class="btn primary" disabled={saving}>
            {L("Salva", "Save")}
          </button>
        </div>
      </form>
    </Dialog>
  );
}
