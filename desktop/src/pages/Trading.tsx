// Bargains: auctions to resell to a vendor or at auction, what a Merchant's
// Favor point is worth, and the way to trades between houses; as the Mac
// app's TradingView.swift.

import { useRef, useState } from "preact/hooks";
import type { ComponentChildren } from "preact";
import { ArrowLeftRight, Badge, ShoppingCart, Tag, TriangleExclamationPoint } from "lucide-preact";
import { L } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad } from "../store";
import { engine, type FavorValueInfo, type Flip, type VendorFlipInfo } from "../generated/engine";
import { Coins, EmptyState, Money, MoneyField, Segmented, Table, type Column } from "../components/ui";
import "./Trading.css";

type Tab = "vendor" | "flips" | "favor" | "arbitrage";

/** What each tab is for, in one sentence. */
function explain(tab: Tab): string {
  switch (tab) {
    case "vendor":
      return L(
        "Aste più economiche di quanto paga un mercante: comprale e vendile a un mercante qualsiasi. Guadagno sicuro, senza commissioni.",
        "Auctions cheaper than what a vendor pays: buy them and sell them to any vendor. A sure profit, with no cut.",
      );
    case "flips":
      return L(
        "Oggetti che si vendono spesso, oggi molto sotto il loro prezzo normale: comprali e rimettili all'asta al prezzo indicato (commissione e deposito già contati).",
        "Items that sell often, today well below their usual price: buy them and post them again at the price shown (cut and deposit already counted).",
      );
    case "favor":
      return L("Quanto oro vale un punto di Merchant's Favor per ogni ricompensa che puoi rivendere.", "How much gold a Merchant's Favor point is worth through each reward you can sell.");
    default:
      return L(
        "Comprare in una casa d'aste e vendere in un'altra: Alleanza, Orda e Blackwater a confronto per il tuo personaggio.",
        "Buying at one auction house and selling at another: Alliance, Horde and Blackwater compared for your character.",
      );
  }
}

const name = (text: string) => (
  <span class="tr-name" title={text}>
    {text}
  </span>
);

function flipColumns(): Column<Flip>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), render: (f) => name(f.name) },
    { key: "buy", title: L("Compra a", "Buy at"), num: true, render: (f) => <Coins copper={f.buy_unit} /> },
    {
      key: "qty",
      title: L("Quantità", "Qty"),
      num: true,
      width: 80,
      render: (f) => (
        <span
          title={
            f.quantity_estimated
              ? L(
                  `Dal riepilogo dei prezzi è certa solo l'asta al prezzo minimo: in gioco il prezzo massimo ne compra fino a ${f.max_quantity}.`,
                  `The price summary vouches only for the listing at the lowest price: in game the price ceiling buys up to ${f.max_quantity}.`,
                )
              : L("Unità contate sulle inserzioni sotto il prezzo massimo.", "Units counted on the listings under the price ceiling.")
          }
        >
          {f.quantity_estimated ? `≥ ${f.quantity}` : String(f.quantity)}
        </span>
      ),
    },
    { key: "usual", title: L("Prezzo normale", "Usual price"), num: true, render: (f) => <Coins copper={f.reference_price} /> },
    { key: "discount", title: L("Sconto", "Discount"), num: true, width: 84, render: (f) => Fmt.ratio(f.discount) },
    { key: "sell", title: L("Rivendi a", "Resell at"), num: true, render: (f) => <Coins copper={f.sell_unit} /> },
    { key: "profit", title: L("Profitto", "Profit"), num: true, render: (f) => <Money copper={f.total_profit} signed /> },
    { key: "roi", title: L("Resa", "Return"), num: true, width: 74, render: (f) => Fmt.ratio(f.roi) },
    { key: "sold", title: L("Venduti/g", "Sold/day"), num: true, width: 84, render: (f) => Fmt.number(f.sold_per_day) },
  ];
}

function vendorColumns(): Column<VendorFlipInfo>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), render: (f) => name(f.name) },
    { key: "vendor", title: L("Il mercante paga", "Vendor pays"), num: true, render: (f) => <Coins copper={f.vendor_sell} /> },
    { key: "max", title: L("Compra fino a", "Buy up to"), num: true, render: (f) => <Coins copper={f.max_unit} /> },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 80, render: (f) => String(f.quantity) },
    { key: "cost", title: L("Costo", "Cost"), num: true, render: (f) => <Coins copper={f.cost} /> },
    { key: "profit", title: L("Profitto", "Profit"), num: true, render: (f) => <Money copper={f.profit} signed /> },
  ];
}

function favorColumns(): Column<FavorValueInfo>[] {
  return [
    { key: "name", title: L("Ricompensa", "Reward"), render: (v) => name(v.stack > 1 ? `${v.name} ×${v.stack}` : v.name) },
    { key: "favor", title: "Favor", num: true, width: 80, render: (v) => String(v.favor) },
    { key: "sale", title: L("Si vende per (netto)", "Sells for (net)"), num: true, render: (v) => <Coins copper={v.sale_value} /> },
    {
      key: "gpf",
      title: L("Oro per Favor", "Gold per Favor"),
      num: true,
      render: (v) => (
        <span class="gold">
          <Coins copper={v.gold_per_favor} />
        </span>
      ),
    },
    { key: "sold", title: L("Venduti/g", "Sold/day"), num: true, width: 84, render: (v) => Fmt.number(v.sold_per_day) },
    { key: "from", title: L("Da", "From"), render: (v) => <span class="muted tr-name">{v.merchant}</span> },
  ];
}

/** A tab's content in a card, with its note pinned at the bottom. */
function Sheet(p: { children: ComponentChildren; note: string }) {
  return (
    <div class="card tr-sheet">
      <div class="tr-sheet-body">{p.children}</div>
      <div class="tr-note">{p.note}</div>
    </div>
  );
}

export function TradingPage() {
  // The sure profit first (a vendor always pays), then resale.
  const [tab, setTab] = useState<Tab>("vendor");
  const budget = useRef<number | null>(null);
  const [applied, setApplied] = useState<number | null>(null);
  const loaded = useLoad(() => engine.trading(market(), applied), [applied]);
  const data = loaded.data;

  const compute = () => {
    if (budget.current === applied) loaded.reload();
    else setApplied(budget.current);
  };

  let content: ComponentChildren;
  switch (tab) {
    case "flips":
      content = (
        <Sheet
          note={L(
            "In gioco ogni acquisto è un tuo clic, entro il prezzo massimo: le occasioni sono già in Auctionator (lista Azeroth Capital · Occasioni) e nella scheda Compra del pannello d'asta.",
            "In game every purchase is your click, within the price ceiling: bargains are already in Auctionator (Azeroth Capital · Bargains list) and in the Buy tab of the auction panel.",
          )}
        >
          {data && data.flips.length > 0 ? (
            <Table rows={data.flips} columns={flipColumns()} rowKey={(r) => data.flips.indexOf(r)} />
          ) : (
            <EmptyState
              icon={Tag}
              title={L("Nessuna occasione", "No bargains")}
              message={L("Nessun oggetto che si vende spesso è oggi abbastanza sotto il suo prezzo normale.", "No item that sells often is far enough below its usual price today.")}
            />
          )}
        </Sheet>
      );
      break;
    case "vendor":
      content = (
        <Sheet
          note={L(
            "Sono anche in gioco, con il prezzo massimo già impostato: nella lista Azeroth Capital · Occasioni di Auctionator, o nella scheda Compra del nostro pannello d'asta.",
            "They are in the game too, with the price ceiling already set: in Auctionator's Azeroth Capital · Bargains list, or in the Buy tab of our auction panel.",
          )}
        >
          {data && data.vendor_flips.length > 0 ? (
            <Table rows={data.vendor_flips} columns={vendorColumns()} rowKey={(r) => data.vendor_flips.indexOf(r)} />
          ) : (
            <EmptyState
              icon={ShoppingCart}
              title={L("Niente sotto il prezzo del mercante", "Nothing below vendor price")}
              message={L(
                "Qui compaiono gli oggetti all'asta a meno di quanto li paga un mercante: comprali e vendili subito, senza taglio d'asta. I prezzi del mercante arrivano dall'addon (oggetti visti nelle borse) e dall'API Blizzard.",
                "Items listed for less than a vendor pays appear here: buy them and sell them straight away, with no auction cut. Vendor prices come from the addon (items seen in your bags) and the Blizzard API.",
              )}
            />
          )}
        </Sheet>
      );
      break;
    case "favor":
      content = (
        <Sheet
          note={L(
            "Solo ricompense vendibili all'asta; il valore è al netto del taglio. Le ricompense vincolate (ricette, certificazioni) valgono per il loro uso, non in oro.",
            "Only rewards that can be sold at auction; values are net of the cut. Bound rewards (recipes, certifications) are worth their use, not gold.",
          )}
        >
          {data && data.favor_values.length > 0 ? (
            <Table rows={data.favor_values} columns={favorColumns()} rowKey={(r) => data.favor_values.indexOf(r)} />
          ) : (
            <EmptyState
              icon={Badge}
              title={L("Valore del Favor sconosciuto", "Favor value unknown")}
              message={L(
                "Apri in gioco il quartiermastro dell'Azeroth Commerce Authority o della Durotar Supply and Logistics con l'addon attivo: l'app legge le ricompense e calcola quanto oro vale ogni punto di Merchant's Favor.",
                "Open the Azeroth Commerce Authority or Durotar Supply and Logistics quartermaster in game with the addon enabled: the app reads the rewards and works out how much gold each Merchant's Favor point is worth.",
              )}
            />
          )}
        </Sheet>
      );
      break;
    default:
      // Trades between the houses have their own page, which counts who can
      // reach which house, every cost and the time to sell.
      content = (
        <div class="card tr-sheet">
          <EmptyState
            icon={ArrowLeftRight}
            title={L("Gli scambi tra le case hanno una pagina loro", "Trades between houses have their own page")}
            message={L(
              "Tra mercati confronta Alleanza, Orda e Blackwater per il tuo personaggio: cosa puoi fare davvero, con taglio, depositi, passaggio e tempi di vendita.",
              "Cross-market compares Alliance, Horde and Blackwater for your character: what you can really do, with the cut, the deposits, the hand-off and the time to sell.",
            )}
            action={{ title: L("Apri Tra mercati", "Open Cross-market"), run: () => store.go("markets") }}
          />
        </div>
      );
  }

  return (
    <div class="page fill tr-page">
      <div class="row wrap tr-bar">
        <Segmented<Tab>
          value={tab}
          onChange={setTab}
          options={[
            { value: "vendor", label: L("Al mercante", "To a vendor") },
            { value: "flips", label: L("All'asta", "At auction") },
            { value: "favor", label: "Favor" },
            { value: "arbitrage", label: L("Tra le case", "Between houses") },
          ]}
        />
        <div class="grow" />
        <MoneyField value={null} placeholder={L("Budget", "Budget")} onChange={(v) => (budget.current = v)} />
        <button class="btn" onClick={compute}>
          {L("Calcola", "Compute")}
        </button>
      </div>
      <div class="tr-explain">{explain(tab)}</div>
      {data && !data.history_backed && (
        <div class="row caution small tr-warning">
          <TriangleExclamationPoint size={14} style={{ flex: "none" }} />
          <span>
            {L(
              "Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile. Lascia l'app aggiornare per qualche giorno.",
              "Little local history yet: the reference is the current median, less reliable. Let the app refresh for a few days.",
            )}
          </span>
        </div>
      )}
      {content}
    </div>
  );
}
