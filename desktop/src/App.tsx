// The window: sidebar, toolbar, banners, the page, the status bar; as the
// Mac app's RootView (App.swift).

import { useEffect } from "preact/hooks";
import type { LucideIcon } from "lucide-preact";
import { ArrowLeftRight, ChartColumn, ChartLine, ChevronLeft, Download, Earth, FlaskConical, Gauge, ListChecks, Map as MapIcon, Package, Repeat, RotateCw, ScrollText, Settings, SquareUser, Store as StoreIcon, TriangleExclamationPoint, WandSparkles } from "lucide-preact";
import { call } from "./bridge";
import { L } from "./i18n";
import * as Fmt from "./format";
import { act, store, useLoad, useStore, type Page } from "./store";
import { engine, type Dashboard } from "./generated/engine";
import { Coins, Dialog, Segmented, Spinner } from "./components/ui";
import { TodayPage } from "./pages/Today";
import { DashboardPage } from "./pages/Dashboard";
import { MarketPage } from "./pages/Market";
import { MarketsPage } from "./pages/Markets";
import { DemandPage } from "./pages/Demand";
import { CraftingPage } from "./pages/Crafting";
import { TradingPage } from "./pages/Trading";
import { VendorFlipPage } from "./pages/VendorFlip";
import { CharacterPage } from "./pages/Character";
import { PortfolioPage } from "./pages/Portfolio";
import { AccountingPage } from "./pages/Accounting";
import { MapsPage } from "./pages/Maps";
import { AtlasPage } from "./pages/Atlas";
import { ServicesPage } from "./pages/Services";
import { SettingsPage } from "./pages/Settings";
import { Onboarding } from "./pages/Onboarding";

export const PAGES: Record<Page, { title: () => string; icon: LucideIcon; view: () => preact.JSX.Element }> = {
  today: { title: () => L("Oggi", "Today"), icon: ListChecks, view: TodayPage },
  dashboard: { title: () => L("Panoramica", "Overview"), icon: Gauge, view: DashboardPage },
  market: { title: () => L("Mercato", "Market"), icon: ChartLine, view: MarketPage },
  markets: { title: () => L("Tra mercati", "Cross-market"), icon: ArrowLeftRight, view: MarketsPage },
  demand: { title: () => L("Domanda", "Demand"), icon: ChartColumn, view: DemandPage },
  crafting: { title: () => L("Produzione", "Production"), icon: FlaskConical, view: CraftingPage },
  trading: { title: () => L("Occasioni", "Bargains"), icon: Repeat, view: TradingPage },
  vendor: { title: () => L("Arbitraggio NPC", "Vendor flipping"), icon: StoreIcon, view: VendorFlipPage },
  character: { title: () => L("Personaggio", "Character"), icon: SquareUser, view: CharacterPage },
  portfolio: { title: () => L("Patrimonio", "Portfolio"), icon: Package, view: PortfolioPage },
  accounting: { title: () => L("Contabilità", "Accounting"), icon: ScrollText, view: AccountingPage },
  maps: { title: () => L("Mappe", "Maps"), icon: MapIcon, view: MapsPage },
  atlas: { title: () => L("Atlante", "Atlas"), icon: Earth, view: AtlasPage },
  services: { title: () => L("Servizi", "Services"), icon: WandSparkles, view: ServicesPage },
  settings: { title: () => L("Impostazioni", "Settings"), icon: Settings, view: SettingsPage },
};

function useAppearance(appearance: string) {
  useEffect(() => {
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const apply = () => {
      const dark = appearance === "dark" || (appearance === "system" && media.matches);
      document.documentElement.dataset.theme = dark ? "dark" : "light";
    };
    apply();
    media.addEventListener("change", apply);
    return () => media.removeEventListener("change", apply);
  }, [appearance]);
}

function NavItem(p: { page: Page; active: boolean }) {
  const def = PAGES[p.page];
  const Icon = def.icon;
  return (
    <button class={`nav-item ${p.active ? "active" : ""}`} onClick={() => store.open(p.page)}>
      <Icon size={16} />
      {def.title()}
    </button>
  );
}

function Sidebar(p: { page: Page; dashboard?: Dashboard }) {
  // What a player uses every session first (the bargains and the vendor
  // flips before the trades between houses); analysis below.
  const main: Page[] = ["today", "crafting", "market", "trading", "vendor", "markets", "character"];
  const more: Page[] = ["dashboard", "demand", "portfolio", "accounting", "maps", "atlas", "services"];
  return (
    <aside class="sidebar">
      <div class="lockup" aria-label="Azeroth Capital">
        <img src="./mark.svg" alt="" />
        <div>
          <div class="word1">AZEROTH</div>
          <div class="word2">CAPITAL</div>
        </div>
      </div>
      <nav class="nav">
        {main.map((pg) => (
          <NavItem key={pg} page={pg} active={p.page === pg} />
        ))}
        <div class="nav-section">{L("Altro", "More")}</div>
        {more.map((pg) => (
          <NavItem key={pg} page={pg} active={p.page === pg} />
        ))}
        <div style={{ height: "10px" }} />
        <NavItem page="settings" active={p.page === "settings"} />
      </nav>
      <div class="sidebar-footer">
        {p.dashboard && (
          <>
            <div class="label">{L("Patrimonio", "Net worth")}</div>
            <div class="worth">
              <Coins copper={p.dashboard.gold + p.dashboard.goods_market_value} />
            </div>
            {/* Net worth counts goods at market value: the gold beside it is what the characters carry. */}
            <div class="faint small" title={L("L'oro dei tuoi personaggi, senza le merci.", "Your characters' gold, without the goods.")}>
              {L("oro in tasca ", "gold on hand ") + Fmt.coins(p.dashboard.gold)}
            </div>
          </>
        )}
        <div class="faint small">v{store.app?.app_version}</div>
      </div>
    </aside>
  );
}

function MarketPicker() {
  const { app } = useStore();
  const settings = store.settings();
  if (!app || !settings) return null;
  return (
    <Segmented
      title={L("Casa d'aste", "Auction house")}
      value={settings.house}
      options={[
        { value: "alliance", label: L("Alleanza", "Alliance") },
        { value: "horde", label: L("Orda", "Horde") },
        { value: "neutral", label: "Blackwater" },
      ]}
      onChange={(house) => {
        if (settings.house !== house) void store.saveSettings({ house }, { refresh: true });
      }}
    />
  );
}

function Toolbar(p: { page: Page; dashboard?: Dashboard }) {
  const { app, nav } = useStore();
  const previous = nav.back[nav.back.length - 1];
  return (
    <header class="toolbar">
      {previous && (
        <button class="btn" onClick={() => store.goBack()} title={L("Torna alla pagina di prima (Alt+←)", "Back to the previous page (Alt+←)")}>
          <ChevronLeft size={15} />
          {L(`Torna a ${PAGES[previous].title()}`, `Back to ${PAGES[previous].title()}`)}
        </button>
      )}
      <div>
        <div class="title">{PAGES[p.page].title()}</div>
        <div class="subtitle">{Fmt.market(app?.market)}</div>
      </div>
      <div class="spacer" />
      {app?.demo && (
        <span class="chip" style={{ color: "var(--caution)", letterSpacing: "1px" }} title={L("Mercato fittizio: nessun dato reale.", "Fictional market: no real data.")}>
          DEMO
        </span>
      )}
      <MarketPicker />
      {/* In the demo the chip and the status bar already say where prices come from. */}
      {!app?.demo && p.dashboard?.snapshot_at && (
        <div class="source-age">
          <div class="strong">{Fmt.source(p.dashboard.source)}</div>
          <div class="muted">{Fmt.age(p.dashboard.snapshot_at)}</div>
        </div>
      )}
      <button class="btn" disabled={app?.busy} onClick={() => void act(() => call("app.refresh", { force: true }))} title={L("Scarica i prezzi più recenti (Ctrl+R)", "Download the latest prices (Ctrl+R)")}>
        {app?.busy ? <Spinner /> : <RotateCw size={15} />}
        {L("Aggiorna", "Refresh")}
      </button>
    </header>
  );
}

function UpdateBanner() {
  const { app } = useStore();
  const u = app?.update;
  if (!u?.newer) return null;
  return (
    <div class="banner" style={{ background: "color-mix(in srgb, var(--gold) 12%, transparent)" }}>
      <Download size={18} color="var(--gold)" />
      <div class="grow">
        <div class="strong">{L(`Disponibile Azeroth Capital ${u.latest} (hai la ${u.current}).`, `Azeroth Capital ${u.latest} is available (you have ${u.current}).`)}</div>
        <div class="caption">{L("L'aggiornamento tiene i tuoi dati e porta con sé l'addon aggiornato.", "Updating keeps your data and brings the updated addon along.")}</div>
      </div>
      <a onClick={() => void call("app.open_url", { url: u.page })}>{L("Novità", "What's new")}</a>
      <button class="btn primary" disabled={app?.updating} onClick={() => void act(() => call("app.install_update"))}>
        {app?.updating ? <Spinner /> : null}
        {L("Aggiorna ora", "Update now")}
      </button>
    </div>
  );
}

/** Leaves the demo for the player's own data: the real database, the addon installed when the game is found, fresh prices. */
async function startWithOwnData() {
  await call("app.set_demo", { on: false });
  const app = store.app;
  if (app?.wow_folder && app.addon_status !== "current") await call("app.install_addon").catch(() => undefined);
  store.open("today");
  await call("app.refresh", { force: true });
}

/** In the demo, always in sight: what it is, and the way out. */
function DemoBanner() {
  return (
    <div class="banner" style={{ background: "color-mix(in srgb, var(--caution) 10%, transparent)" }}>
      <TriangleExclamationPoint size={18} color="var(--caution)" />
      <div class="grow">
        <div class="strong">{L("Stai guardando la demo: mercato e personaggi inventati.", "You are looking at the demo: an invented market and characters.")}</div>
        <div class="caption">{L("Quando vuoi, passa ai prezzi veri e ai tuoi personaggi.", "Whenever you like, move to the real prices and your own characters.")}</div>
      </div>
      <button class="btn primary" onClick={() => void act(startWithOwnData)}>
        {L("Inizia con i tuoi dati", "Start with your own data")}
      </button>
    </div>
  );
}

function Banners() {
  const { app } = useStore();
  if (!app) return null;
  if (app.demo) return <DemoBanner />;
  const played = app.played_market;
  const otherEconomy = played && (played.region !== app.market.region || played.ruleset !== app.market.ruleset);
  return (
    <>
      {otherEconomy && played && (
        <div class="banner">
          <TriangleExclamationPoint size={18} />
          <div class="grow">
            <div class="strong">
              {L(`Il personaggio che giochi è su ${Fmt.market(played)}, ma stai guardando ${Fmt.market(app.market)}.`, `The character you play is on ${Fmt.market(played)}, but you are viewing ${Fmt.market(app.market)}.`)}
            </div>
            <div class="caption">{L("Prezzi, scorte e liste per il gioco vanno presi dalla sua economia.", "Prices, stock and in-game lists must come from its economy.")}</div>
          </div>
          <button class="btn primary" onClick={() => void act(() => call("app.switch_market", { market: played }))}>
            {L(`Passa a ${Fmt.market(played)}`, `Switch to ${Fmt.market(played)}`)}
          </button>
        </div>
      )}
      {app.game_restart_needed && (
        <div class="banner">
          <RotateCw size={18} />
          <div class="grow">
            <div class="strong">{L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW.")}</div>
            <div class="caption">
              {L(
                "Il gioco legge l'elenco dei file solo all'avvio, /reload non basta. L'avviso sparisce al primo salvataggio dopo il riavvio.",
                "The game reads its file list only when it starts, /reload is not enough. This goes away at the first save after the restart.",
              )}
            </div>
          </div>
          <button class="btn" onClick={() => void act(() => call("app.dismiss_restart"))}>
            {L("Fatto", "Done")}
          </button>
        </div>
      )}
    </>
  );
}

function Attribution(p: { source?: string | null }) {
  switch (p.source) {
    case "umbral":
      return (
        <span>
          <a onClick={() => void call("app.open_url", { url: "https://umbralmarket.com/forever" })}>Data by Umbral Market</a> · {L("volumi: TradeSkillMaster", "volumes: TradeSkillMaster")}
        </span>
      );
    case "blizzard":
      return <span>{L("Dati: Blizzard Entertainment (API). Non affiliato né approvato da Blizzard.", "Data: Blizzard Entertainment (API). Not affiliated with or endorsed by Blizzard.")}</span>;
    case "demo":
      return <span class="caution">{L("DEMO — dati sintetici", "DEMO — synthetic data")}</span>;
    default:
      return null;
  }
}

function StatusBar(p: { dashboard?: Dashboard }) {
  const { app } = useStore();
  return (
    <footer class="statusbar">
      {app?.busy && <Spinner />}
      <span class="text">{app?.status || L("Pronto.", "Ready.")}</span>
      <Attribution source={p.dashboard?.source} />
    </footer>
  );
}

function ErrorDialog() {
  const { app } = useStore();
  const message = store.localError ?? app?.error;
  if (!message) return null;
  return (
    <Dialog onClose={() => store.clearError()}>
      <h2>{L("Attenzione", "Attention")}</h2>
      <div class="selectable" style={{ whiteSpace: "pre-wrap" }}>
        {message}
      </div>
      <div class="row" style={{ justifyContent: "flex-end" }}>
        <button class="btn primary" onClick={() => store.clearError()}>
          OK
        </button>
      </div>
    </Dialog>
  );
}

export function App() {
  const { app, nav } = useStore();
  useAppearance(nav.appearance);
  const dashboard = useLoad(() => engine.dashboard(store.app!.market), [], { quiet: true });
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.ctrlKey && e.key.toLowerCase() === "r") {
        e.preventDefault();
        void act(() => call("app.refresh", { force: true }));
      }
      if (e.altKey && e.key === "ArrowLeft") store.goBack();
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, []);
  if (!app) {
    return (
      <div class="empty" style={{ height: "100%" }}>
        <Spinner />
      </div>
    );
  }
  const View = PAGES[nav.page]?.view ?? TodayPage;
  return (
    <div class="shell">
      <Sidebar page={nav.page} dashboard={dashboard.data} />
      <div class="main">
        <Toolbar page={nav.page} dashboard={dashboard.data} />
        <UpdateBanner />
        <Banners />
        <div class="content">
          <View key={nav.page} />
        </div>
        <StatusBar dashboard={dashboard.data} />
      </div>
      {app.show_onboarding && <Onboarding />}
      <ErrorDialog />
      {store.toast && <div class="toast card">{store.toast}</div>}
    </div>
  );
}
