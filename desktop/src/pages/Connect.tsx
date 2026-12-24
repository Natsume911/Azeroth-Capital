// Before the first character: one card that connects the game, with one
// button and where each step stands, and what the prices alone already say
// (the most traded items, today's big moves). Shown by Today and by the
// Overview in place of the figures that need a character. The rules (when,
// which button) are in start.ts. The Mac app's Views/ConnectView.swift is
// the same, but for the offer to start with Windows.

import "./Dashboard.css";
import "./Connect.css";
import { useRef, useState } from "preact/hooks";
import type { ComponentChildren } from "preact";
import { Circle, CircleCheck } from "lucide-preact";
import { call } from "../bridge";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad, useStore, type AppState } from "../store";
import { engine, type Dashboard, type MarketRow } from "../generated/engine";
import { Coins, HelpTip, ItemName, Panel, Spinner, Toggle } from "../components/ui";
import { bigMoves, connectStep, pricesStep } from "../start";
import { startFacts } from "../dashboard";
import { GoldLink, refreshNow } from "./DashboardParts";

/**
 * The card's one button: the game looked for where it is usually installed,
 * asked for only when it is not there, then the addon put in it. What the
 * game already saved is read at once.
 */
export async function connectGame(): Promise<void> {
  let app = store.app;
  if (!app) return;
  if (!app.wow_folder) {
    // (A folder chosen that is not there now is asked for again: the game
    // found elsewhere may be another copy.)
    const found = app.folder_away ? null : await call<string | null>("app.detect_game_folder");
    if (found === null && !(await call<boolean>("app.choose_game_folder"))) return;
    app = await call<AppState>("app.state");
    store.setApp(app);
  }
  if (app.addon_status !== "current") await call("app.install_addon");
}

/**
 * What an empty page offers: before the addon is in the game, "Connect the
 * game" (on Today); after, the game's latest save read again.
 */
export function gameAction(): { title: string; run: () => void } {
  const app = store.app;
  if (app && !app.demo && connectStep(startFacts(undefined)) === "connect") return { title: L("Collega il gioco", "Connect the game"), run: () => store.go("today") };
  return { title: L("Importa dal gioco", "Import from the game"), run: () => void act(() => call("app.import_game")) };
}

type State = "done" | "now" | "later";

/** One step of the card: done, under way (turning) or still to come, with what it means now. */
function Progress(p: { state: State; busy?: boolean; title: string; detail?: ComponentChildren; children?: ComponentChildren }) {
  return (
    <li class={`cn-step ${p.state}`}>
      <span class={`dx-mark ${p.state === "done" ? "done" : ""}`} aria-hidden="true">
        {p.state === "done" ? <CircleCheck size={17} /> : p.busy ? <Spinner /> : <Circle size={17} />}
      </span>
      <div class="grow">
        <div class={p.state === "now" ? "dx-medium" : ""}>{p.title}</div>
        {p.detail && <div class="caption">{p.detail}</div>}
      </div>
      {p.children}
    </li>
  );
}

/** "Connect the game": what it gives, one button, where each step stands. */
export function ConnectCard(p: { data: Dashboard | undefined }) {
  const { app } = useStore();
  const [working, setWorking] = useState(false);
  // (Turned on here, the switch stays on screen until the card goes.)
  const offerStart = useRef(app?.autostart === false).current;
  if (!app) return null;
  const facts = startFacts(p.data);
  const step = connectStep(facts);
  const prices = pricesStep(facts);
  const run = async (fn: () => Promise<unknown>) => {
    setWorking(true);
    await act(fn);
    setWorking(false);
  };
  return (
    <Panel class="cn-card" title={L("Collega il gioco", "Connect the game")}>
      <div class="cn-top">
        <div class="grow">
          <div class="cn-lead">{L("Cosa fare oggi, con il tuo personaggio", "What to do today, with your character")}</div>
          <div class="dx-callout">
            {L(
              "L'addon legge oro, borse, banca, ricette e aste dei tuoi personaggi: da lì l'app sa cosa ti conviene comprare, creare e vendere. In gioco ogni acquisto e ogni asta resta un tuo clic.",
              "The addon reads your characters' gold, bags, bank, recipes and auctions: from them the app knows what pays for you to buy, craft and sell. In game every purchase and every auction stays your own click.",
            )}
          </div>
        </div>
        {step === "connect" && (
          <button class="btn primary cn-button" disabled={working} onClick={() => void run(connectGame)}>
            {working && <Spinner />}
            {L("Collega", "Connect")}
          </button>
        )}
        {step === "read" && (
          <button class="btn primary cn-button" disabled={working} onClick={() => void run(() => call("app.import_game"))}>
            {working && <Spinner />}
            {L("Leggi il gioco", "Read the game")}
          </button>
        )}
      </div>
      <ol class="cn-steps">
        <Progress
          state={prices === "in" ? "done" : "now"}
          busy={prices === "coming"}
          title={prices === "in" ? Lf("{n} prezzi della tua casa d'aste, {age}", "{n} prices of your auction house, {age}", { n: Fmt.int(p.data?.quote_count), age: Fmt.age(p.data?.snapshot_at) }) : prices === "coming" ? L("I prezzi stanno arrivando", "The prices are on their way") : L("Prezzi non scaricati", "Prices not downloaded")}
          detail={prices === "coming" ? L("La prima volta ci vuole qualche secondo.", "The first time it takes a few seconds.") : undefined}
        >
          {prices === "missing" && (
            <button class="btn small" onClick={refreshNow}>
              {L("Riprova", "Try again")}
            </button>
          )}
        </Progress>
        <Progress
          state={step === "connect" ? "now" : "done"}
          title={step === "connect" ? L("L'addon nel gioco", "The addon in the game") : L("L'addon è nel gioco", "The addon is in the game")}
          detail={
            step !== "connect"
              ? undefined
              : app.wow_folder
                ? L("Il gioco è stato trovato: «Collega» ci mette l'addon.", "The game was found: “Connect” puts the addon in it.")
                : app.folder_away
                ? L("La cartella del gioco non c'è più: collega il suo disco, o «Collega» te la chiede di nuovo.", "The game's folder is gone: connect its disk, or “Connect” asks you for it again.")
                : L("«Collega» cerca il gioco e ci mette l'addon; se non lo trova, ti chiede la cartella _forever_.", "“Connect” looks for the game and puts the addon in it; if it does not find it, it asks you for the _forever_ folder.")
          }
        />
        <Progress
          state={step === "connect" ? "later" : "now"}
          busy={step === "wait"}
          title={L("Il tuo personaggio", "Your character")}
          detail={
            step === "connect" ? undefined : (
              <>
                {L("Apri WoW (se è già aperto, chiudilo e riaprilo), entra con un personaggio e scrivi /reload.", "Open WoW (if it is already open, close it and open it again), log in with a character and type /reload.")}{" "}
                {step === "wait" ? L("Questa pagina si aggiorna da sola.", "This page updates by itself.") : L("Poi premi «Leggi il gioco».", "Then press “Read the game”.")}{" "}
                <HelpTip label={L("Se non succede niente", "If nothing happens")}>
                  {[
                    L("Nella schermata dei personaggi, AddOns: Azeroth Capital dev'essere attivo.", "On the character screen, AddOns: Azeroth Capital must be on."),
                    L("Il gioco salva su disco solo con /reload o quando esci: l'app legge lì.", "The game saves to disk only at /reload or when you log out: that is what the app reads."),
                    L("Apri anche banca, posta e professioni, poi /reload: il piano conta tutto quello che hai.", "Open the bank, the mailbox and your professions too, then /reload: the plan counts everything you have."),
                  ]}
                </HelpTip>
              </>
            )
          }
        />
      </ol>
      {offerStart && step !== "connect" && (
        <div class="cn-start" title={L("Parte ridotta nell'area di notifica.", "Starts minimised in the notification area.")}>
          <Toggle
            label={L("Tieni aggiornati i prezzi da quando si accende il PC", "Keep prices fresh when the PC starts")}
            checked={!!app.autostart}
            onChange={(on) => void act(() => call("app.set_autostart", { on }))}
          />
        </div>
      )}
    </Panel>
  );
}

/** The items among which the day's big moves are looked for: those the most gold changes hands for. */
export const MOVES_AMONG = 200;

/** Which moves are listed and which are not (`bigMoves`). */
export const movesHelp = () =>
  L(
    "I prezzi cambiati di più in 24 ore, fra i 200 oggetti per cui passa più oro su questa casa d'aste. Con meno di 20 aste in vendita, o oltre +200% e −90%, il prezzo lo fa una sola inserzione: quelli non ci sono.",
    "The prices that changed the most in 24 hours, among the 200 items the most gold changes hands for on this auction house. With fewer than 20 auctions on sale, or beyond +200% and −90%, a single listing makes the price: those are left out.",
  );

/** What the prices alone say: the items the most gold changes hands for in a day, and the big moves among the first 200 of them; each opens on Market. */
export function PricesAlone(p: { data: Dashboard | undefined }) {
  const ready = (p.data?.quote_count ?? 0) > 0;
  const table = useLoad(async () => (ready ? await engine.marketTable(market(), "", "turnover", MOVES_AMONG, "", true) : null), [ready], { quiet: true, keep: "most_traded" });
  if (!ready || (!table.data && !table.loading)) return null;
  if (!table.data) return <Spinner />;
  const rows = table.data.rows.slice(0, 6);
  const moves = bigMoves(table.data.rows, 3);
  if (rows.length === 0) return null;
  return (
    <div class="dx-pair">
      <Panel
        title={L("I più scambiati", "The most traded")}
        help={L(
          "Gli oggetti per cui passa più oro in un giorno su questa casa d'aste: prezzo per unità vendute al giorno.",
          "The items the most gold changes hands for in a day on this auction house: price times units sold a day.",
        )}
        trailing={<GoldLink onClick={() => store.go("market")}>{L("Apri Mercato", "Open Market")}</GoldLink>}
      >
        <div class="cn-rows">
          {rows.map((r) => (
            <PriceRow key={r.item_id} r={r} side={<span class="caption">{Fmt.salesLine(r.sold_per_day)}</span>} />
          ))}
        </div>
      </Panel>
      {moves.length > 0 && (
        <Panel
          title={L("I grandi movimenti di oggi", "Today's big moves")}
          help={movesHelp()}
        >
          <div class="cn-rows">
            {moves.map((r) => (
              <PriceRow key={r.item_id} r={r} side={<span style={{ color: Fmt.signedColor(r.change_24h) }}>{Fmt.percent(r.change_24h, true, 0)}</span>} />
            ))}
          </div>
        </Panel>
      )}
    </div>
  );
}

function PriceRow(p: { r: MarketRow; side: ComponentChildren }) {
  const r = p.r;
  return (
    <button type="button" class="cn-row" onClick={() => store.openItem(r.item_id, r.name)}>
      <ItemName name={r.name} quality={r.quality} icon={r.icon} size={20} />
      <span class="num">
        <Coins copper={r.market_value} />
      </span>
      <span class="num cn-side">{p.side}</span>
    </button>
  );
}
