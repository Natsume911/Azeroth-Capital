// What the characters own: gold, goods at market and liquidation value,
// positions, their auctions and where they stand, the characters; as the
// Mac app's PortfolioView.swift.

import { useState } from "preact/hooks";
import { Banknote, CircleDollarSign, ClockExclamationPoint, Droplet, Info, Package } from "lucide-preact";
import { call } from "../bridge";
import { L, Lf, isOne } from "../i18n";
import * as Fmt from "../format";
import { act, store, useLoad, useStore, type Loaded } from "../store";
import { engine, type CharacterSummary, type OwnAuctionInfo, type Position } from "../generated/engine";
import { byNum, byText, Chip, Coins, Confirm, EmptyLine, ItemIcon, MetricTile, Panel, RowMenu, Table, TileGrid, type Column } from "../components/ui";
import { NoRows } from "../components/NoRows";
import { useDashboard } from "../dashboard";
import { hasCharacter } from "../start";
import { ConnectCard, gameAction } from "./Connect";
import "./Portfolio.css";

/** Where a position is held: `Borse, Banca`. */
const heldIn = (p: Position) => p.locations.map(Fmt.location).join(", ");

function positionColumns(): Column<Position>[] {
  return [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((p) => p.name),
      render: (p) => (
        <span class="pf-name" title={p.name}>
          {p.name}
        </span>
      ),
    },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 80, sort: byNum((p) => p.quantity), render: (p) => Fmt.int(p.quantity) },
    { key: "where", title: L("Dove", "Where"), sort: byText(heldIn), render: (p) => <span class="muted">{heldIn(p)}</span> },
    { key: "unit", title: L("Unitario", "Unit"), num: true, sort: byNum((p) => p.unit_market), render: (p) => <Coins copper={p.unit_market} /> },
    { key: "value", title: L("Valore di mercato", "Market value"), num: true, sort: byNum((p) => p.market_value), render: (p) => <Coins copper={p.market_value} /> },
    { key: "liq", title: L("Se vendi tutto in 7 giorni", "If you sell it all in 7 days"), num: true, sort: byNum((p) => p.liquidation_value), render: (p) => <Coins copper={p.liquidation_value} />, help: L("Quanto incassi, dopo il taglio della casa d'aste, vendendo quello che il mercato assorbe in una settimana.", "What you take in, after the auction house cut, selling what the market absorbs in a week.") },
    { key: "days", title: L("Giorni per vendere", "Days to sell"), num: true, sort: byNum((p) => p.days_to_liquidate), render: (p) => (p.days_to_liquidate !== null && p.days_to_liquidate < 1 ? L("meno di 1", "under 1") : Fmt.number(p.days_to_liquidate)) },
  ];
}

/** An auction's state as its chip says it. */
const stateName = (a: OwnAuctionInfo) => (a.priced ? Fmt.queueState(a.state) : L("senza prezzi", "no prices"));

function auctionColumns(): Column<OwnAuctionInfo>[] {
  return [
    {
      key: "item",
      title: L("Oggetto", "Item"),
      sort: byText((a) => a.name),
      render: (a) => (
        <button class="pf-item" title={a.name + " — " + L("clic per il dettaglio di mercato", "click for the market detail")} onClick={() => store.openItem(a.item_id, a.name)}>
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
      sort: byText(stateName),
      render: (a) =>
        a.priced ? (
          <Chip text={stateName(a)} color={Fmt.queueColor(a.state)} title={a.state === "tied" ? L("A pari prezzo vende prima l'asta messa per ultima: chi si è aggiunto dopo di te passa davanti.", "At the same price the last auction listed sells first: whoever joined after you goes before you.") : undefined} />
        ) : (
          <Chip text={stateName(a)} color="var(--secondary)" title={L("Prezzi di questa casa d'aste non scaricati.", "This auction house's prices are not downloaded.")} />
        ),
    },
    {
      key: "price",
      title: L("Prezzo", "Price"),
      num: true,
      sort: byNum((a) => a.unit_price),
      render: (a) => (
        <>
          {a.quantity}× <Coins copper={a.unit_price} />
        </>
      ),
    },
    { key: "min", title: L("Minimo mercato", "Market min"), num: true, sort: byNum((a) => a.market_min), render: (a) => <Coins copper={a.market_min} /> },
    {
      key: "ahead",
      title: L("Davanti a te", "Ahead of you"),
      num: true,
      sort: byNum((a) => a.units_ahead),
      help: L("Unità più economiche della tua: chi compra le prende prima.", "Units cheaper than yours: buyers take them first."),
      render: (a) => (a.units_ahead !== null ? Fmt.int(a.units_ahead) : "—"),
    },
    {
      key: "reach",
      title: L("Arrivo stimato", "Reached in"),
      num: true,
      sort: byNum((a) => a.days_to_reach),
      help: L("Quando, al ritmo di vendita, toccherà alla tua asta.", "When, at the sales pace, your auction's turn comes."),
      render: (a) => Fmt.days(a.days_to_reach),
    },
    {
      key: "chance",
      title: L("Prob. vendita", "Sell chance"),
      num: true,
      sort: byNum((a) => a.sell_probability),
      help: L("Probabilità di vendere prima della scadenza (dalle vendite del giorno e dalle ore in cui un'asta così resta la più economica).", "Chance of selling before expiry (from the day's sales and the hours such an auction stays the cheapest)."),
      render: (a) => <span style={{ color: (a.sell_probability ?? 1) < 0.5 ? "var(--loss)" : undefined }}>{a.sell_probability !== null ? Fmt.ratio(a.sell_probability) : "—"}</span>,
    },
    { key: "repost", title: L("Ripubblica a", "Repost at"), num: true, sort: byNum((a) => a.suggested_price), render: (a) => (a.wait ? <span class="muted" title={a.wait}>{L("Aspetta", "Wait")}</span> : <Coins copper={a.suggested_price} />) },
    { key: "expires", title: L("Scade", "Expires"), sort: byNum((a) => a.hours_left), render: (a) => <span class="muted">{a.hours_left !== null ? `${Fmt.number(a.hours_left, 0)} h` : "—"}</span> },
  ];
}

function Auctions(p: { auctions: Loaded<OwnAuctionInfo[]> }) {
  const auctions = p.auctions.data ?? [];
  if (!auctions.length) {
    return (
      <NoRows of={p.auctions}>
        <EmptyLine
          text={L("Nessuna asta registrata: apri la casa d'aste in gioco con l'addon attivo, poi /reload.", "No auctions recorded: open the auction house in game with the addon enabled, then /reload.")}
          action={gameAction()}
        />
      </NoRows>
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
            {Lf("Alcune aste sono su {market}, di cui l'app non ha i prezzi: stato, coda e prezzo consigliato arrivano quando li scarichi.", "Some auctions are on {market}, whose prices the app does not have: state, queue and suggested price arrive once you download them.", { market: Fmt.market(m) })}
          </span>
          <button class="btn" onClick={() => void act(() => call("app.switch_market", { market: m }))}>
            {Lf("Passa a {market}", "Switch to {market}", { market: Fmt.market(m) })}
          </button>
        </div>
      )}
      <div class="pf-table">
        <Table rows={auctions} columns={auctionColumns()} rowKey={(r) => auctions.indexOf(r)} maxHeight="380px" />
      </div>
    </>
  );
}

function CharacterRow(p: { c: CharacterSummary }) {
  const c = p.c;
  const [confirm, setConfirm] = useState(false);
  const where = c.market ? Fmt.market(Fmt.marketFromPath(c.market)) : "—";
  return (
    <div class="list-row">
      <div class="col grow" style={{ gap: "2px" }}>
        <div class="row" style={{ gap: "6px" }}>
          <span style={{ fontWeight: 500 }}>{c.name}</span>
          {c.linked && <Chip text="Battle.net" color="var(--pf-blue)" />}
          {c.known_recipes > 0 && <Chip text={Lf("{known_recipes} ricette", "{known_recipes} recipes", { known_recipes: c.known_recipes })} color="var(--secondary)" />}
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
      {!c.profile_only && <Coins copper={c.money} />}
      <RowMenu items={[{ label: L("Rimuovi dall'app…", "Remove from the app…"), danger: true, run: () => setConfirm(true) }]} />
      {confirm && (
        <Confirm
          title={Lf("Rimuovere {name} dall'app?", "Remove {name} from the app?", { name: c.name })}
          body={L("Il personaggio resta nel gioco; i suoi dati tornano al prossimo /reload.", "The character stays in the game; its data comes back at the next /reload.")}
          confirm={L("Rimuovi", "Remove")}
          onClose={() => setConfirm(false)}
          onConfirm={() =>
            void act(async () => {
              await engine.deleteCharacter(c.id);
              await call("app.reload");
            })
          }
        />
      )}
    </div>
  );
}

/** Before the first character there is nothing owned to show: the card that connects the game, not tiles of zero. */
export function PortfolioPage() {
  const { app } = useStore();
  const { data } = useDashboard();
  const characters = useLoad(() => engine.characters(), [], { account: true });
  // The characters answer before the dashboard: no zeros while it is awaited.
  if (!characters.data)
    return (
      <div class="page fill">
        <NoRows of={characters} sheet failed={L("Questa pagina non si è caricata.", "This page did not load.")}>
          {null}
        </NoRows>
      </div>
    );
  if (app?.demo || hasCharacter({ characters: characters.data })) return <Holdings />;
  return (
    <div class="page">
      <ConnectCard data={data} />
    </div>
  );
}

function Holdings() {
  const portfolio = useLoad(() => engine.portfolio(), []);
  const characters = useLoad(() => engine.characters(), [], { account: true });
  const auctions = useLoad(() => engine.ownAuctions(), []);
  const p = portfolio.data;
  const chars = characters.data ?? [];
  return (
    <div class="page">
      {p && (
        <>
          <div class="pf-tiles">
            <TileGrid>
              <MetricTile
                title={L("Patrimonio", "Net worth")}
                value={<Coins copper={p.gold + p.goods_market_value} />}
                detail={L("oro in tasca ", "gold on hand ") + Fmt.coins(p.gold)}
                tint="var(--gold)"
                icon={Banknote}
              />
              <MetricTile
                title={L("Se vendi tutto in 7 giorni", "If you sell it all in 7 days")}
                value={<Coins copper={p.gold + p.goods_liquidation_value} />}
                detail={L("oro in tasca più gli incassi, dopo il taglio, senza far crollare il prezzo", "gold on hand plus the takings, after the cut, without crashing the price")}
                icon={Droplet}
                help={L(
                  "L'oro in tasca più quanto incassi vendendo tutto in 7 giorni: conta il taglio della casa d'aste e quanto il mercato riesce ad assorbire in una settimana. Oggetti vincolati e varianti senza prezzo non sono conteggiati.",
                  "Your gold on hand plus what you would take by selling everything in 7 days: it counts the auction house cut and how much the market can absorb in a week. Bound items and unpriced variants are not counted.",
                )}
              />
              <MetricTile title={L("Oro", "Gold")} value={<Coins copper={p.gold} />} icon={CircleDollarSign} />
              <MetricTile
                title={L("Merci", "Goods")}
                value={<Coins copper={p.goods_market_value} />}
                detail={
                  <>
                    {Object.entries(p.by_location)
                      .sort((a, b) => b[1] - a[1])
                      .map(([where, value], i) => (
                        <span key={where}>
                          {i > 0 ? " · " : ""}
                          {Fmt.location(where)} <Coins copper={value} />
                        </span>
                      ))}
                    {p.unvalued_units > 0 && <div>{isOne(p.unvalued_units) ? Lf("{n} unità senza prezzo", "{n} unit without a price", { n: p.unvalued_units }) : Lf("{n} unità senza prezzo", "{n} units without a price", { n: p.unvalued_units })}</div>}
                  </>
                }
                icon={Package}
              />
            </TileGrid>
          </div>
          {p.stale_sections.length > 0 && (
            <div class="row caption" style={{ gap: "6px", color: "var(--caution)" }} title={p.stale_sections.join("\n")}>
              <ClockExclamationPoint size={14} style={{ flex: "none" }} />
              {Lf("Dati non recenti di {names}: entra in gioco con il personaggio e scrivi /reload.", "Out-of-date data of {names}: log in with the character and type /reload.", { names: Fmt.staleNames(p.stale_sections) })}
            </div>
          )}
          <Panel title={L("Posizioni", "Positions")}>
            <div class="pf-table">
              <Table rows={p.positions} columns={positionColumns()} rowKey={(r) => r.item_id} maxHeight="460px" />
            </div>
          </Panel>
        </>
      )}
      <Panel
        title={L("Le tue aste", "Your auctions")}
        help={L(
          'Chi compra prende prima le unità più economiche: "davanti a te" sono quelle che venderanno prima della tua. La probabilità di vendita entro la scadenza viene dalle vendite del giorno e dalle ore in cui un\'asta così resta la più economica. Le aste si aggiornano quando apri la casa d\'aste in gioco.',
          'Buyers take the cheapest units first: "ahead of you" are the units that sell before yours. The chance of selling before expiry comes from the day\'s sales and the hours such an auction stays the cheapest. Auctions update when you open the auction house in game.',
        )}
      >
        <Auctions auctions={auctions} />
      </Panel>
      <Panel title={L("Personaggi", "Characters")}>
        {chars.length > 0 ? (
          <div class="col pf-chars" style={{ gap: 0 }}>
            {chars.map((c) => (
              <CharacterRow key={c.id} c={c} />
            ))}
          </div>
        ) : (
          <NoRows of={characters}>
            <EmptyLine
              text={L("Collega l'account Battle.net o importa i personaggi dal gioco.", "Link your Battle.net account or import characters from the game.")}
              action={{ title: L("Impostazioni", "Settings"), run: () => store.openSettings("battlenet") }}
            />
          </NoRows>
        )}
      </Panel>
    </div>
  );
}
