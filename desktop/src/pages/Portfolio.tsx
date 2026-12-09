// What the characters own: gold, goods at market and liquidation value,
// positions, their auctions and where they stand, the characters; as the
// Mac app's PortfolioView.swift.

import { Banknote, CircleDollarSign, ClockExclamationPoint, Droplet, Info, Package, Trash } from "lucide-preact";
import { call } from "../bridge";
import { L } from "../i18n";
import * as Fmt from "../format";
import { act, store, useLoad } from "../store";
import { engine, type CharacterSummary, type OwnAuctionInfo, type Position } from "../generated/engine";
import { Chip, Coins, ItemIcon, MetricTile, Panel, Table, TileGrid, type Column } from "../components/ui";
import "./Portfolio.css";

function positionColumns(): Column<Position>[] {
  return [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      render: (p) => (
        <span class="pf-name" title={p.name}>
          {p.name}
        </span>
      ),
    },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 80, render: (p) => String(p.quantity) },
    { key: "where", title: L("Dove", "Where"), render: (p) => <span class="muted">{p.locations.map(Fmt.location).join(", ")}</span> },
    { key: "unit", title: L("Unitario", "Unit"), num: true, render: (p) => <Coins copper={p.unit_market} /> },
    { key: "value", title: L("Valore", "Value"), num: true, render: (p) => <Coins copper={p.market_value} /> },
    { key: "liq", title: L("Liquidazione", "Liquidation"), num: true, render: (p) => <Coins copper={p.liquidation_value} /> },
    { key: "days", title: L("Giorni per vendere", "Days to sell"), num: true, render: (p) => Fmt.number(p.days_to_liquidate) },
  ];
}

function auctionColumns(): Column<OwnAuctionInfo>[] {
  return [
    {
      key: "item",
      title: L("Oggetto", "Item"),
      render: (a) => (
        <button class="pf-item" title={a.name + " — " + L("clic per il dettaglio di mercato", "click for the market detail")} onClick={() => store.openItem(a.item_id)}>
          <ItemIcon icon={a.icon} size={20} />
          <span class="col" style={{ gap: 0, minWidth: 0 }}>
            <span class="pf-name">{a.name}</span>
            <span class="pf-name caption small">{a.character}</span>
          </span>
        </button>
      ),
    },
    {
      key: "state",
      title: L("Stato", "State"),
      render: (a) =>
        a.priced ? (
          <Chip text={Fmt.queueState(a.state)} color={Fmt.queueColor(a.state)} />
        ) : (
          <Chip text={L("senza prezzi", "no prices")} color="var(--secondary)" title={L("Prezzi di questa casa d'aste non scaricati.", "This auction house's prices are not downloaded.")} />
        ),
    },
    { key: "price", title: L("Prezzo", "Price"), num: true, render: (a) => `${a.quantity}× ${Fmt.money(a.unit_price)}` },
    { key: "min", title: L("Minimo mercato", "Market min"), num: true, render: (a) => <Coins copper={a.market_min} /> },
    { key: "ahead", title: L("Davanti a te", "Ahead of you"), num: true, render: (a) => (a.units_ahead !== null ? String(a.units_ahead) : "—") },
    { key: "reach", title: L("Arrivo stimato", "Reached in"), num: true, render: (a) => Fmt.days(a.days_to_reach) },
    {
      key: "chance",
      title: L("Prob. vendita", "Sell chance"),
      num: true,
      render: (a) => <span style={{ color: (a.sell_probability ?? 1) < 0.5 ? "var(--loss)" : undefined }}>{a.sell_probability !== null ? Fmt.ratio(a.sell_probability) : "—"}</span>,
    },
    { key: "repost", title: L("Ripubblica a", "Repost at"), num: true, render: (a) => <Coins copper={a.suggested_price} /> },
    { key: "expires", title: L("Scade", "Expires"), render: (a) => <span class="muted">{a.hours_left !== null ? `${a.hours_left.toFixed(0)} h` : "—"}</span> },
  ];
}

function Auctions(p: { auctions: OwnAuctionInfo[] }) {
  const auctions = p.auctions;
  if (!auctions.length) {
    return (
      <div class="muted">
        {L(
          "Nessuna asta registrata: apri la casa d'aste in gioco con l'addon attivo, poi /reload e importa.",
          "No auctions recorded: open the auction house in game with the addon enabled, then /reload and import.",
        )}
      </div>
    );
  }
  // Auctions in a house whose prices are not downloaded: say which, with the switch.
  const other = auctions.find((a) => !a.priced);
  const m = other ? Fmt.marketFromPath(other.market) : null;
  return (
    <>
      {m && (
        <div class="row well">
          <Info size={16} color="var(--gold)" style={{ flex: "none" }} />
          <span class="grow">
            {L(
              `Alcune aste sono su ${Fmt.market(m)}, di cui l'app non ha i prezzi: stato, coda e prezzo consigliato arrivano quando li scarichi.`,
              `Some auctions are on ${Fmt.market(m)}, whose prices the app does not have: state, queue and suggested price arrive once you download them.`,
            )}
          </span>
          <button class="btn" onClick={() => void act(() => call("app.switch_market", { market: m }))}>
            {L(`Passa a ${Fmt.market(m)}`, `Switch to ${Fmt.market(m)}`)}
          </button>
        </div>
      )}
      <div class="pf-table">
        <Table rows={auctions} columns={auctionColumns()} rowKey={(r) => auctions.indexOf(r)} maxHeight="380px" />
      </div>
      <div class="caption">
        {L(
          'Chi compra prende prima le unità più economiche: "davanti a te" sono quelle che venderanno prima della tua. La probabilità di vendita entro la scadenza usa il ritmo di vendita giornaliero (modello di Poisson). Le aste si aggiornano quando apri la casa d\'aste in gioco.',
          'Buyers take the cheapest units first: "ahead of you" are the units that sell before yours. The chance of selling before expiry uses the daily sales pace (Poisson model). Auctions update when you open the auction house in game.',
        )}
      </div>
    </>
  );
}

function CharacterRow(p: { c: CharacterSummary }) {
  const c = p.c;
  const where = c.market ? Fmt.market(Fmt.marketFromPath(c.market)) : "—";
  return (
    <div class="list-row">
      <div class="col grow" style={{ gap: "2px" }}>
        <div class="row" style={{ gap: "6px" }}>
          <span style={{ fontWeight: 500 }}>{c.name}</span>
          {c.linked && <Chip text="Battle.net" color="var(--pf-blue)" />}
          {c.known_recipes > 0 && <Chip text={L(`${c.known_recipes} ricette`, `${c.known_recipes} recipes`)} color="var(--secondary)" />}
        </div>
        <div class="caption pf-name">{`${L("Livello", "Level")} ${c.level} · ${where} · ${c.professions.join(", ")}`}</div>
        {c.profile_only ? (
          <div class="small caution">
            {L("Solo dal profilo Battle.net: entra in gioco con l'addon per oro, borse e aste.", "From the Battle.net profile only: log in with the addon for gold, bags and auctions.")}
          </div>
        ) : (
          <div class="small muted">{`${L("aggiornato", "updated")} ${Fmt.age(c.updated_at)}`}</div>
        )}
      </div>
      {!c.profile_only && <span class="num">{Fmt.gold(c.money)}</span>}
      <button
        class="btn icon danger"
        title={L("Rimuovi dall'app (non dal gioco)", "Remove from the app (not from the game)")}
        onClick={() =>
          void act(async () => {
            await engine.deleteCharacter(c.id);
            await call("app.reload");
          })
        }
      >
        <Trash size={15} />
      </button>
    </div>
  );
}

export function PortfolioPage() {
  const portfolio = useLoad(() => engine.portfolio(), []);
  const characters = useLoad(() => engine.characters(), []);
  const auctions = useLoad(() => engine.ownAuctions(), []);
  const p = portfolio.data;
  const chars = characters.data ?? [];
  return (
    <div class="page">
      {p && (
        <>
          <div class="pf-tiles">
            <TileGrid>
              <MetricTile title={L("Patrimonio", "Net worth")} value={Fmt.gold(p.gold + p.goods_market_value)} tint="var(--gold)" icon={Banknote} />
              <MetricTile
                title={L("Liquidazione", "Liquidation")}
                value={Fmt.gold(p.gold + p.goods_liquidation_value)}
                detail={L("vendendo in 7 giorni senza crollare il prezzo", "selling over 7 days without crashing the price")}
                icon={Droplet}
              />
              <MetricTile title={L("Oro", "Gold")} value={Fmt.gold(p.gold)} icon={CircleDollarSign} />
              <MetricTile
                title={L("Merci", "Goods")}
                value={Fmt.gold(p.goods_market_value)}
                detail={L(`${p.unvalued_units} unità non valutate`, `${p.unvalued_units} units unvalued`)}
                icon={Package}
              />
            </TileGrid>
          </div>
          {Object.keys(p.by_location).length > 0 && (
            <Panel title={L("Per posizione", "By location")}>
              <div class="row wrap" style={{ gap: "12px 28px" }}>
                {Object.entries(p.by_location)
                  .sort((a, b) => b[1] - a[1])
                  .map(([where, value]) => (
                    <div key={where} class="col" style={{ gap: "1px" }}>
                      <span class="caption">{Fmt.location(where)}</span>
                      <span class="num" style={{ textAlign: "left" }}>
                        {Fmt.gold(value)}
                      </span>
                    </div>
                  ))}
              </div>
            </Panel>
          )}
          {p.stale_sections.length > 0 && (
            <div class="row caption" style={{ gap: "6px", color: "var(--caution)" }}>
              <ClockExclamationPoint size={14} />
              {L("Dati non recenti: ", "Out-of-date data: ") + p.stale_sections.map(Fmt.location).join(", ")}
            </div>
          )}
          <Panel title={L("Posizioni", "Positions")}>
            <div class="pf-table">
              <Table rows={p.positions} columns={positionColumns()} rowKey={(r) => r.item_id} maxHeight="460px" />
            </div>
          </Panel>
        </>
      )}
      <Panel title={L("Le tue aste", "Your auctions")}>
        <Auctions auctions={auctions.data ?? []} />
      </Panel>
      <Panel title={L("Personaggi", "Characters")}>
        {chars.length > 0 ? (
          <div class="col pf-chars" style={{ gap: 0 }}>
            {chars.map((c) => (
              <CharacterRow key={c.id} c={c} />
            ))}
          </div>
        ) : (
          <div class="muted">{L("Collega l'account Battle.net o importa i personaggi da Impostazioni.", "Link your Battle.net account or import characters in Settings.")}</div>
        )}
      </Panel>
      <div class="caption">
        {L(
          "Il valore di liquidazione considera il taglio d'asta e quanto il mercato riesce ad assorbire in una settimana. Oggetti vincolati e varianti senza prezzo non sono conteggiati.",
          "Liquidation value accounts for the auction cut and how much the market can absorb in a week. Bound items and unpriced variants are not counted.",
        )}
      </div>
    </div>
  );
}
