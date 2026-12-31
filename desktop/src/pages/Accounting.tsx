// The ledger: income, expenses and realised profit over a period, every
// entry (from the game's invoices, or added by hand), CSV export. Port of
// the Mac app's AccountingView and AddEntrySheet.

import type { ComponentChildren } from "preact";
import { useEffect, useState } from "preact/hooks";
import { BookOpen, Check, Minus, Plus, Share, Trash } from "lucide-preact";
import { isOne, L, Lc, Lf } from "../i18n";
import * as Fmt from "../format";
import { call } from "../bridge";
import { entryItem, entryNeeds, momentField, momentTyped } from "../forms";
import { act, useKept, useLoad } from "../store";
import { engine, type AwayAuctionInfo, type CraftResultInfo, type DurationRecordInfo, type ItemPick, type LedgerLine, type TrackRecordInfo } from "../generated/engine";
import { Chip, Coins, Confirm, Dialog, EmptyState, HelpTip, ItemField, ItemName, MetricTile, Money, MoneyField, Panel, Select, Table, TileGrid, byNum, byText, type Column } from "../components/ui";
import { useStage } from "../dashboard";
import { gameAction } from "./Connect";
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
    case "service":
      return L("Servizio", "Service");
    default:
      return L("Altro", "Other");
  }
}

function range(days: number): { from: number; to: number } {
  const to = Math.floor(Date.now() / 1000);
  return { from: to - days * 86_400, to };
}

export function AccountingPage() {
  const [days, setDays] = useKept("days", 30);
  const [showAdd, setShowAdd] = useState(false);
  const [done, setDone] = useState<string | null>(null);
  const [deleting, setDeleting] = useState<LedgerLine | null>(null);
  const { stage } = useStage();
  const report = useLoad(() => {
    const r = range(days);
    return engine.profitAndLoss(r.from, r.to);
  }, [days], { account: true });
  const entries = useLoad(() => {
    const r = range(days);
    return engine.ledgerEntries(r.from, r.to);
  }, [days], { account: true });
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
  const none = entries.data !== undefined && rows.length === 0;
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
      {/* Nothing in the period: five zeros and an empty table say less than one sentence. */}
      {r && entries.data && !none && (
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
                  text={Lf(`{units_without_cost} pz senza costo`, `{units_without_cost} units without cost`, { units_without_cost: Fmt.int(r.units_without_cost) })}
                  color="var(--caution)"
                  title={Lf(`{units_without_cost} pezzi venduti senza costo noto`, `{units_without_cost} units sold with no known cost`, { units_without_cost: r.units_without_cost })}
                />
              ) : (
                L("acquisti e creazioni al loro costo", "purchases and crafts at their cost")
              )
            }
          />
        </TileGrid>
      )}
      {/* Without a character there is no result of the player's own to weigh. */}
      {stage !== "connect" && <TrackRecord />}
      <CraftResults days={days} />
      {none ? (
        <div class="card">
          <EmptyState
            icon={BookOpen}
            title={L("Nessun movimento in questo periodo", "No entries in this period")}
            message={L(
              "Vendite e acquisti arrivano dalle fatture nella posta: in gioco apri la cassetta postale con l'addon attivo, poi /reload.",
              "Sales and purchases come from the invoices in your mail: in game open the mailbox with the addon enabled, then /reload.",
            )}
            action={gameAction()}
          />
        </div>
      ) : (
        entries.data && (
          <div class="card ac-ledger">
            <Table rows={rows} columns={columns} rowKey={(e) => e.id} />
          </div>
        )
      )}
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

// ------------------------------------------------------------ the record

/** A count and its word, singular or plural: `1 venduta`, `7 vendute`. */
function counted(n: number, one: string, many: string): ComponentChildren {
  return (
    <>
      <b class="num">{Fmt.int(n)}</b> {isOne(n) ? one : many}
    </>
  );
}

/** One length of auction in a sentence: sold, expired, deposits lost; sold in part, cancelled and on sale when there are any. */
function LengthLine(p: { d: DurationRecordInfo }) {
  const d = p.d;
  const parts: ComponentChildren[] = [counted(d.sold, L("venduta", "sold"), Lc("many", "vendute", "sold"))];
  if (d.partly > 0) parts.push(counted(d.partly, L("venduta in parte", "sold in part"), Lc("many", "vendute in parte", "sold in part")));
  parts.push(counted(d.expired, L("scaduta", "expired"), Lc("many", "scadute", "expired")));
  if (d.cancelled > 0) parts.push(counted(d.cancelled, L("annullata", "cancelled"), Lc("many", "annullate", "cancelled")));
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
      <span class="ac-length-head">{Lf(`Le tue aste da {hours} ore:`, `Your {hours}-hour auctions:`, { hours: d.hours })}</span>{" "}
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

/** The alarm that the ranges are (or were) too narrow: said in amber. */
function alarm(s: string): boolean {
  return s.startsWith("Le nostre fasce") || s.startsWith("Our ranges");
}

/** A chance (0 to 1) in tenths, as every page says chances: `8 su 10`. */
function tenths(v: number): string {
  const n = Math.round(v * 10);
  return Lf(`{n} su 10`, `{n} in 10`, { n });
}

/** The numbers behind the record's sentences: the panel's "?". */
function recordHelp(t: TrackRecordInfo): ComponentChildren {
  const out: ComponentChildren[] = [
    <p key="what">
      {L(
        "L'addon registra ogni asta che metti e come finisce: dalla lista delle tue aste, dalla posta e dai messaggi del gioco; un lotto di creazioni è seguito dal consiglio alle sue aste. Gli ultimi 30 giorni, tutti i personaggi.",
        "The addon records every auction you post and how it ends: from your auctions list, the mail and the game's messages; a batch of crafts is followed from the advice to its auctions. The last 30 days, every character.",
      )}
    </p>,
    <p key="rules">
      {L(
        "Con meno di 10 risultati l'app dice solo quanti sono; da 10 i conti; da 30 mette ciò che ti ha detto accanto a ciò che è successo, con quanto è normale per quel numero di casi.",
        "With fewer than 10 results the app only says how many; from 10, the counts; from 30 it sets what it told you beside what happened, with what is normal for that many cases.",
      )}
    </p>,
  ];
  if (t.batches > 0) {
    out.push(
      <p key="batches">
        {Lf(
          `Lotti chiusi con una fascia: {batches} ({batches_inside} dentro, {batches_below} sotto, {batches_above} sopra; tra {batches_normal_low} e {batches_normal_high} è normale).`,
          `Closed batches with a range: {batches} ({batches_inside} inside, {batches_below} below, {batches_above} above; {batches_normal_low} to {batches_normal_high} is normal).`,
          { batches: Fmt.int(t.batches), batches_inside: Fmt.int(t.batches_inside), batches_below: Fmt.int(t.batches_below), batches_above: Fmt.int(t.batches_above), batches_normal_low: Fmt.int(t.batches_normal_low), batches_normal_high: Fmt.int(t.batches_normal_high) },
        )}
      </p>,
    );
  }
  if (t.profit_ratio !== null && t.profit_low !== null && t.profit_high !== null) {
    out.push(
      <p key="profit">
        {Lf(
          `Profitto realizzato: {profit_ratio} dell'atteso (al 90 % tra {profit_low} e {profit_high}), su {profit_cases} lotti.`,
          `Profit realised: {profit_ratio} of expected (90% between {profit_low} and {profit_high}), over {profit_cases} batches.`,
          { profit_ratio: Fmt.ratio(t.profit_ratio), profit_low: Fmt.ratio(t.profit_low), profit_high: Fmt.ratio(t.profit_high), profit_cases: Fmt.int(t.profit_cases) },
        )}
      </p>,
    );
  }
  // (A score on a handful of lots says nothing: from fifty, as on the Mac.)
  const scored = t.sell_brier !== null && t.sell_cases >= 50;
  if (t.sell_brier !== null && scored) {
    const parts =
      t.sell_reliability !== null && t.sell_resolution !== null && t.sell_uncertainty !== null
        ? Lf(
            ` Affidabilità {sell_reliability} (più bassa è meglio), risoluzione {sell_resolution} (più alta è meglio), incertezza {sell_uncertainty}.`,
            ` Reliability {sell_reliability} (lower is better), resolution {sell_resolution} (higher is better), uncertainty {sell_uncertainty}.`,
            { sell_reliability: Fmt.number(t.sell_reliability, 3), sell_resolution: Fmt.number(t.sell_resolution, 3), sell_uncertainty: Fmt.number(t.sell_uncertainty, 3) },
          )
        : "";
    out.push(
      <p key="brier">
        {Lf(
          `Errore delle probabilità di vendita (punteggio di Brier): {sell_brier} su {sell_cases} lotti; 0 è perfetto, 0,25 è tirare a sorte.`,
          `Error of the chances of selling (Brier score): {sell_brier} over {sell_cases} batches; 0 is perfect, 0.25 is a coin toss.`,
          { sell_brier: Fmt.number(t.sell_brier, 2), sell_cases: Fmt.int(t.sell_cases) },
        ) + parts}
      </p>,
    );
  }
  if (scored && t.sell_table.length > 0) {
    out.push(
      <table key="table" class="ac-reliability">
        <thead>
          <tr>
            <th>{L("Detto", "Said")}</th>
            <th>{L("Avverato", "Came true")}</th>
            <th>{L("Casi", "Cases")}</th>
          </tr>
        </thead>
        <tbody>
          {t.sell_table.map((r, i) => (
            <tr key={i}>
              <td>{r.cases > 0 ? tenths(r.said) : "—"}</td>
              <td>{r.cases > 0 ? tenths(r.came) : "—"}</td>
              <td>{Fmt.int(r.cases)}</td>
            </tr>
          ))}
        </tbody>
      </table>,
    );
  }
  return out;
}

/** A reading of the paper comparison, in words. */
function reading(r: string): string {
  switch (r) {
    case "market":
      return L("Al valore di mercato del giorno dopo, ogni unità venduta", "At the next day's market value, every unit sold");
    case "asked":
      return L("Al prezzo chiesto, ogni unità venduta", "At the asked price, every unit sold");
    default:
      return L("Al prezzo chiesto, non più di un giorno di vendite", "At the asked price, no more than a day's sales");
  }
}

/** One block of the record: its title (with "?"), then its lines. */
function RecordBlock(p: { title: string; help?: ComponentChildren; children: ComponentChildren }) {
  return (
    <div class="ac-record-block">
      <div class="ac-record-title">
        <span>{p.title}</span>
        {p.help && <HelpTip>{p.help}</HelpTip>}
      </div>
      {p.children}
    </div>
  );
}

/** Where an auction seen going in the scans stands against the addon's own record. */
function awayStateName(s: string): string {
  switch (s) {
    case "confirmed":
      return L("confermata", "confirmed");
    case "corrected":
      return L("corretta", "corrected");
    default:
      return L("provvisoria", "provisional");
  }
}

function awayStateColor(s: string): string {
  switch (s) {
    case "confirmed":
      return "var(--profit)";
    case "corrected":
      return "var(--caution)";
    default:
      return "var(--secondary)";
  }
}

/** One of your auctions the hourly scans saw go: the item, quantity × unit price, the engine's line (times in UTC, as it says), its state. */
function AwayLine(p: { a: AwayAuctionInfo }) {
  const a = p.a;
  return (
    <div class="ac-away-line">
      <div class="ac-away-head">
        <ItemName name={a.name} icon={null} size={20} />
        <span class="ac-away-qty">
          {Fmt.int(a.quantity)} × <Coins copper={a.unit_price} />
        </span>
        <span class="grow" />
        <Chip text={awayStateName(a.state)} color={awayStateColor(a.state)} />
      </div>
      <div class="ac-away-text">{a.text}</div>
    </div>
  );
}

/**
 * The record of the player's own results of the last 30 days, in five
 * blocks: what the app may say of them (the engine's sentences, by the
 * rules of how much a count allows) with the tuning on them; the
 * auctions by length; the app's plan against a naive one on paper; the
 * batches still on sale; your auctions the hourly scans saw go in the
 * last 7 days (hidden when there are none).
 */
function TrackRecord() {
  const record = useLoad(() => engine.trackRecord(), [], { quiet: true });
  const away = useLoad(() => engine.awayAuctions(), [], { quiet: true });
  const t = record.data;
  if (!t) return null;
  const sentences = t.sentences.filter((s) => s);
  const lengths = t.level === "few" ? [] : t.by_duration.filter((d) => d.posted > 0);
  const paper = t.paper && t.paper.text ? t.paper : null;
  const gone = away.data ?? [];
  return (
    <Panel title={L("Il registro", "The record")} help={recordHelp(t)} helpLabel={L("I numeri dietro", "The numbers behind")} trailing={<span class="caption">{L("ultimi 30 giorni", "last 30 days")}</span>}>
      <div class="ac-record">
        <div class="ac-record-block">
          {t.closed === 0 && t.batches === 0 ? (
            <div class="caption">{L("I primi risultati arrivano dopo le prime aste chiuse.", "The first results come after your first auctions end.")}</div>
          ) : (
            <ul class="ac-sentences">
              {sentences.map((s, i) => (
                <li key={i} class={alarm(s) ? "ac-alarm" : undefined}>
                  {s}
                </li>
              ))}
            </ul>
          )}
          {t.tuning.length > 0 && t.closed > 0 && (
            <div class="ac-tuning">
              <div class="ac-tuning-title">{L("Taratura sui tuoi risultati", "Tuning on your results")}</div>
              {t.tuning.map((l) => (
                <div key={l.param} class="caption">
                  {l.text}
                </div>
              ))}
            </div>
          )}
        </div>
        {lengths.length > 0 && (
          <RecordBlock title={L("Per durata", "By length")}>
            <div class="ac-lengths">
              {lengths.map((d) => (
                <LengthLine key={d.hours} d={d} />
              ))}
            </div>
          </RecordBlock>
        )}
        {paper && (
          <RecordBlock
            title={L("Sulla carta", "On paper")}
            help={paper.lines.map((l) =>
              Lf(`{reading}: il piano dell'app rende di più in {app_better} giorni su {days}.`, `{reading}: the app's plan makes more on {app_better} days of {days}.`, { reading: reading(l.reading), app_better: Fmt.int(l.app_better), days: Fmt.int(l.days) }),
            )}
          >
            <div class="ac-record-text">{paper.text}</div>
            <div class="caption">{L("Un confronto su prezzi chiesti, non una misura di quanto l'app ti ha fatto guadagnare.", "A comparison on asked prices, not a measure of what the app earned you.")}</div>
          </RecordBlock>
        )}
        {t.open_text && (
          <RecordBlock title={L("Ancora aperti", "Still open")}>
            <div class="ac-record-text">{t.open_text}</div>
          </RecordBlock>
        )}
        {gone.length > 0 && (
          <RecordBlock title={L("Mentre eri via", "While you were away")}>
            <div class="ac-away">
              {gone.map((a) => (
                <AwayLine key={`${a.character}/${a.item_id}/${a.posted_at}/${a.gone_by}`} a={a} />
              ))}
            </div>
          </RecordBlock>
        )}
      </div>
    </Panel>
  );
}

// ------------------------------------------- crafts: expected and realised

/** Each recipe crafted in the period: what the app expected when you made
 *  it, beside what its units brought once sold. */
/**
 * What a unit brought against what was expected: the figure, and an arrow
 * with its words (above or below what was expected), never the colour alone.
 */
function RealisedFigure(p: { realised: number | null; expected: number | null }) {
  const { realised, expected } = p;
  if (realised === null || expected === null || realised === expected) return <Money copper={realised} />;
  const above = realised > expected;
  const words = above ? L("sopra il previsto", "above expected") : L("sotto il previsto", "below expected");
  return (
    <span style={{ color: Fmt.signedColor(realised - expected) }} title={words}>
      <span aria-label={words}>{above ? "▲ " : "▼ "}</span>
      <Money copper={realised} />
    </span>
  );
}

function CraftResults(p: { days: number }) {
  const rows = useLoad(() => {
    const r = range(p.days);
    return engine.craftResults(r.from, r.to);
  }, [p.days], { quiet: true, account: true });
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
    { key: "made", title: L("Creati", "Made"), num: true, sort: byNum((r) => r.units_made), render: (r) => <span title={Lf(`{crafts} creazioni in {batches} lotti`, `{crafts} crafts in {batches} batches`, { crafts: r.crafts, batches: r.batches })}>{r.units_made}</span> },
    { key: "sold", title: L("Venduti", "Sold"), num: true, sort: byNum((r) => r.units_sold), render: (r) => `${r.units_sold} / ${r.units_made}` },
    { key: "exp_unit", title: L("Previsto al pezzo", "Expected a unit"), num: true, sort: byNum((r) => r.expected_net_per_unit), render: (r) => <Money copper={r.expected_net_per_unit} />, help: L("Netto al pezzo che l'app si aspettava quando hai creato.", "Net a unit the app expected when you crafted.") },
    {
      key: "real_unit",
      title: L("Realizzato al pezzo", "Realised a unit"),
      num: true,
      sort: byNum((r) => r.realized_net_per_unit),
      render: (r) => (
        <RealisedFigure realised={r.realized_net_per_unit} expected={r.expected_net_per_unit} />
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
  const [amount, setAmount] = useState<number | null>(null);
  const [saving, setSaving] = useState(false);
  const [picked, setPicked] = useState<ItemPick | null>(null);
  const [found, setFound] = useState<ItemPick[] | null>(null);
  // What the field holds once touched, empty while a date is half typed
  // (drawn again with a date of its own, it would lose the part typed);
  // null: now.
  const [when, setWhen] = useState<string | null>(null);

  const setQty = (q: number) => {
    const v = Math.min(10_000, Math.max(1, Math.round(q)));
    setQuantity(v);
    setQtyText(String(v));
  };

  // What is still missing: said by the button, which waits for it.
  const at = when === null ? null : momentTyped(when);
  const needs = entryNeeds(item, amount, when, Date.now() / 1000);
  const known = entryItem(item, picked, found);
  const save = async () => {
    if (saving || needs || amount === null) return;
    setSaving(true);
    const signed = ["purchase", "vendor_purchase"].includes(kind) ? -amount : amount;
    const saved = await act(() => engine.addLedgerEntry("manual", kind, item.trim(), known.id, quantity, signed, at, note.trim() ? note.trim() : null));
    setSaving(false);
    // (Not saved: the dialog keeps what was typed, under the error's.)
    if (!saved) return;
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
        <div>
          <ItemField
            id="ac-item"
            value={item}
            maxLength={120}
            onChange={(text, i) => {
              setItem(text);
              setPicked(i);
            }}
            onFound={setFound}
          />
          {/* (Another kind of entry is often no item at all.) */}
          <div class="caption" aria-live="polite">
            {kind !== "manual" && known.note}
          </div>
        </div>

        <span class="ac-label">{Lf(`Quantità: {quantity}`, `Quantity: {quantity}`, { quantity })}</span>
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
          <MoneyField value={null} live label={L("Importo (es. 12g 50s)", "Amount (e.g. 12g 50s)")} onChange={setAmount} />
        </div>

        <label class="ac-label" for="ac-when">
          {L("Quando", "When")}
        </label>
        <div>
          <input
            id="ac-when"
            type="datetime-local"
            value={when ?? momentField(Date.now() / 1000)}
            max={momentField(Date.now() / 1000)}
            onInput={(e) => setWhen((e.target as HTMLInputElement).value)}
          />
        </div>

        <label class="ac-label" for="ac-note">
          {L("Nota", "Note")}
        </label>
        <input id="ac-note" type="text" maxLength={500} value={note} onInput={(e) => setNote((e.target as HTMLInputElement).value)} />

        <div class="ac-actions">
          <button type="button" class="btn" onClick={p.onClose}>
            {L("Annulla", "Cancel")}
          </button>
          <button type="submit" class="btn primary" disabled={saving || !!needs} title={needs ?? undefined}>
            {L("Salva", "Save")}
          </button>
        </div>
      </form>
    </Dialog>
  );
}
