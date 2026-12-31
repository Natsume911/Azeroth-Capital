// The window: sidebar (six sections, Settings, the search), toolbar, the
// section's tabs, banners, the page, the status bar; as the Mac app's
// RootView (App.swift). Where each page sits is in nav.ts.

import { useEffect, useRef, useState } from "preact/hooks";
import { ChevronLeft, Copy, Download, RotateCw, Search, TriangleExclamationPoint } from "lucide-preact";
import { call } from "./bridge";
import { L, Lf } from "./i18n";
import * as Fmt from "./format";
import { act, store, useLoad, useStore, type AppState, type Page } from "./store";
import { DashboardData, useDashboard } from "./dashboard";
import { hasCharacter, tradesIn } from "./start";
import { SECTIONS, SETTINGS_ICON, placeTitle, sectionOf, tabTitle, type Section } from "./nav";
import { engine, type Dashboard, type PlainErrorInfo } from "./generated/engine";
import { Coins, Dialog, Disclosure, Segmented, Spinner, Tabs, link } from "./components/ui";
import { SearchPalette, searchShortcut } from "./components/SearchPalette";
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

/** What each place shows; where it sits (section and tab) is in nav.ts. */
const VIEWS: Record<Page, () => preact.JSX.Element> = {
  today: TodayPage,
  dashboard: DashboardPage,
  market: MarketPage,
  markets: MarketsPage,
  demand: DemandPage,
  crafting: CraftingPage,
  trading: TradingPage,
  vendor: VendorFlipPage,
  character: CharacterPage,
  portfolio: PortfolioPage,
  accounting: AccountingPage,
  maps: MapsPage,
  atlas: AtlasPage,
  services: ServicesPage,
  settings: SettingsPage,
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

/** The text's size: every font size is in rem, so the root's size scales them all. */
function useTextSize(size: string) {
  useEffect(() => {
    document.documentElement.dataset.text = size === "large" ? "large" : "normal";
  }, [size]);
}

function NavItem(p: { title: string; icon: Section["icon"]; active: boolean; onClick: () => void }) {
  const Icon = p.icon;
  return (
    <button class={`nav-item ${p.active ? "active" : ""}`} aria-current={p.active ? "page" : undefined} onClick={p.onClick}>
      <Icon size={16} />
      {p.title}
    </button>
  );
}

function Sidebar(p: { page: Page; dashboard?: Dashboard; onSearch: () => void }) {
  const current = sectionOf(p.page)?.id;
  return (
    <aside class="sidebar">
      <div class="lockup" aria-label="Azeroth Capital">
        <img src="./mark.svg" alt="" />
        <div>
          <div class="word1">AZEROTH</div>
          <div class="word2">CAPITAL</div>
        </div>
      </div>
      <button class="nav-search" onClick={p.onSearch} title={L("Cerca oggetti, ricette, pagine e impostazioni", "Search items, recipes, pages and settings")}>
        <Search size={14} />
        <span class="grow">{L("Cerca…", "Search…")}</span>
        <kbd>{searchShortcut()}</kbd>
      </button>
      <nav class="nav">
        {SECTIONS.map((s) => (
          <NavItem key={s.id} title={s.title()} icon={s.icon} active={current === s.id} onClick={() => store.openSection(s.id)} />
        ))}
        <div class="grow" />
        <NavItem title={tabTitle("settings")} icon={SETTINGS_ICON} active={p.page === "settings"} onClick={() => store.open("settings")} />
      </nav>
      <div class="sidebar-footer">
        {/* Without a character there is no net worth to show, not one of zero. */}
        {p.dashboard && hasCharacter(p.dashboard) && (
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

/** The pages of the section shown, as tabs under the toolbar (none when it has one page). */
function SectionTabs(p: { page: Page }) {
  const s = sectionOf(p.page);
  if (!s || s.tabs.length < 2) return null;
  return <Tabs<Page> class="section-tabs" value={p.page} tabs={s.tabs.map((t) => ({ value: t, label: tabTitle(t) }))} onChange={(t) => store.showTab(t)} />;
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
  const previous = nav.back[nav.back.length - 1]?.page;
  return (
    <header class="toolbar">
      {previous && (
        <button class="btn" onClick={() => store.goBack()} title={L("Torna alla pagina di prima (Alt+←)", "Back to the previous page (Alt+←)")}>
          <ChevronLeft size={15} />
          {Lf("Torna a {place_title}", "Back to {place_title}", { place_title: placeTitle(previous) })}
        </button>
      )}
      <div>
        <div class="title">{sectionOf(p.page)?.title() ?? tabTitle(p.page)}</div>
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
        <div class="strong">{Lf("Disponibile Azeroth Capital {latest} (hai la {current}).", "Azeroth Capital {latest} is available (you have {current}).", { latest: u.latest, current: u.current })}</div>
        <div class="caption">{L("L'aggiornamento tiene i tuoi dati e porta con sé l'addon aggiornato.", "Updating keeps your data and brings the updated addon along.")}</div>
      </div>
      <a {...link(() => void act(() => call("app.open_url", { url: u.page })))}>{L("Novità", "What's new")}</a>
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
  const app = await call<AppState>("app.state");
  store.setApp(app);
  // The demo was opened from the first window: region and faction first.
  if (app.show_onboarding) return;
  if (app.wow_folder && app.addon_status !== "current") await call("app.install_addon").catch(() => undefined);
  store.open("today");
  await call("app.refresh", { force: true });
}

/** In the demo, always in sight and quiet (a trial, not a warning): what it is in one badge, and the way out. */
function DemoBanner() {
  return (
    <div class="banner demo-strip">
      <span class="demo-badge" title={L("Quando vuoi, passa ai prezzi veri e ai tuoi personaggi.", "Whenever you like, move to the real prices and your own characters.")}>
        {L("Mercato demo: oggetti e prezzi inventati", "Demo market: made-up items and prices")}
      </span>
      <div class="grow" />
      <button class="btn small" onClick={() => void act(startWithOwnData)}>
        {L("Usa i miei dati", "Use my data")}
      </button>
    </div>
  );
}

function Banners() {
  const { app } = useStore();
  const { data } = useDashboard();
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
              {Lf("Il personaggio che giochi è su {market}, ma stai guardando {viewed}.", "The character you play is on {market}, but you are viewing {viewed}.", { market: Fmt.market(played), viewed: Fmt.market(app.market) })}
            </div>
            <div class="caption">{L("Prezzi, scorte e liste per il gioco vanno presi dalla sua economia.", "Prices, stock and in-game lists must come from its economy.")}</div>
          </div>
          <button class="btn primary" onClick={() => void act(() => call("app.switch_market", { market: played }))}>
            {Lf("Passa a {market}", "Switch to {market}", { market: Fmt.market(played) })}
          </button>
        </div>
      )}
      {/* Before the first character "Connect the game" says it with the rest. */}
      {app.game_restart_needed && hasCharacter(data) && (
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
          <a {...link(() => void act(() => call("app.open_url", { url: "https://umbralmarket.com/forever" })))}>Data by Umbral Market</a> · {L("volumi: TradeSkillMaster", "volumes: TradeSkillMaster")}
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
      {/* A long line (a failure of the app's own work says itself here) is whole on hover. */}
      <span class="text" title={app?.status || undefined}>
        {app?.status || L("Pronto.", "Ready.")}
      </span>
      <Attribution source={p.dashboard?.source} />
    </footer>
  );
}

/**
 * A failure of the player's own action, in plain words: what happened and
 * what to do; the technical text behind Details, with Copy for a bug
 * report. The app's own work (the timers, the automatic sync) never opens
 * it: it says its failures in the status line. As the Mac app's ErrorSheet.
 */
function ErrorDialog() {
  const { app } = useStore();
  const shown = store.localError ?? app?.error;
  if (!shown) return null;
  // Each failure opens with its Details closed.
  return <ErrorBody key={`${shown.message}|${shown.detail ?? ""}`} e={shown} />;
}

function ErrorBody(p: { e: PlainErrorInfo }) {
  const [open, setOpen] = useState(false);
  const detail = p.e.detail;
  return (
    <Dialog onClose={() => store.clearError()}>
      <h2>{L("Qualcosa non ha funzionato", "Something went wrong")}</h2>
      <div class="selectable" style={{ whiteSpace: "pre-wrap" }}>
        {p.e.message}
      </div>
      {detail && (
        <div class="error-detail">
          <Disclosure inline title={L("Dettagli", "Details")} open={open} onToggle={setOpen} />
          {open && (
            <>
              <pre class="selectable error-detail-text">{detail}</pre>
              <div>
                <button class="btn small" onClick={() => void navigator.clipboard.writeText(detail).then(() => store.notice(L("Copiato.", "Copied.")))}>
                  <Copy size={14} />
                  {L("Copia", "Copy")}
                </button>
              </div>
            </>
          )}
        </div>
      )}
      <div class="row" style={{ justifyContent: "flex-end" }}>
        <button class="btn primary" onClick={() => store.clearError()}>
          OK
        </button>
      </div>
    </Dialog>
  );
}

/**
 * On another house, a character chosen in a page that cannot trade there is
 * let go: its plan would be worked out on prices that are not its own.
 */
function useOwnCharacters(data: Dashboard | undefined) {
  const { app, nav } = useStore();
  const m = app?.market;
  const where = m ? `${m.region}/${m.ruleset}/${m.house}` : "";
  const last = useRef(where);
  useEffect(() => {
    if (!m || !data || last.current === where) return;
    const had = last.current;
    last.current = where;
    if (!had) return;
    const away = (id: string | null) => id !== null && data.characters.some((c) => c.id === id && !tradesIn(c.market, m));
    if (away(nav.craftingCharacter)) store.setNav({ craftingCharacter: null });
    if (away(nav.sheetCharacter)) store.setNav({ sheetCharacter: null });
  }, [where, data]);
  // The demo's characters are not the player's, nor the other way round.
  const demo = app?.demo;
  const was = useRef(demo);
  useEffect(() => {
    if (was.current !== undefined && demo !== undefined && was.current !== demo) store.setNav({ craftingCharacter: null, sheetCharacter: null });
    if (demo !== undefined) was.current = demo;
  }, [demo]);
}

export function App() {
  const { app, nav } = useStore();
  const [searching, setSearching] = useState(false);
  useAppearance(nav.appearance);
  useTextSize(nav.textSize);
  const dashboard = useLoad(() => engine.dashboard(store.app!.market), [], { quiet: true });
  useOwnCharacters(dashboard.data);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.ctrlKey && e.key.toLowerCase() === "r") {
        e.preventDefault();
        void act(() => call("app.refresh", { force: true }));
      }
      // The search, from anywhere (Ctrl+K; ⌘K in a browser on a Mac).
      if ((e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && e.key.toLowerCase() === "k") {
        e.preventDefault();
        if (!store.app?.show_onboarding || store.app.demo) setSearching((open) => !open);
      }
      if (e.altKey && e.key === "ArrowLeft") store.goBack();
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, []);
  // The ages on screen ("5 min. ago") go on while nothing else changes,
  // above all when a download fails; at once when the window is seen again.
  useEffect(() => {
    const tick = () => document.hidden || store.emit();
    const t = setInterval(tick, 30_000);
    document.addEventListener("visibilitychange", tick);
    return () => {
      clearInterval(t);
      document.removeEventListener("visibilitychange", tick);
    };
  }, []);
  // The first page is on screen: this version started fully (an update
  // that never gets here twice in a row is offered the way back).
  const ready = !!app;
  useEffect(() => {
    if (ready) void call("app.started").catch(() => undefined);
  }, [ready]);
  if (!app) {
    return (
      <div class="empty" style={{ height: "100%" }}>
        <Spinner />
      </div>
    );
  }
  const View = VIEWS[nav.page] ?? TodayPage;
  return (
    <DashboardData.Provider value={dashboard}>
      <div class="shell">
        <Sidebar page={nav.page} dashboard={dashboard.data} onSearch={() => setSearching(true)} />
        <div class="main">
          <Toolbar page={nav.page} dashboard={dashboard.data} />
          <SectionTabs page={nav.page} />
          <UpdateBanner />
          <Banners />
          <div class="content">
            <View key={nav.page} />
          </div>
          <StatusBar dashboard={dashboard.data} />
        </div>
        {/* The demo is free to try: the first window waits until it is left. */}
        {app.show_onboarding && !app.demo && <Onboarding />}
        {searching && <SearchPalette onClose={() => setSearching(false)} />}
        <ErrorDialog />
        {store.toast && <div class="toast card">{store.toast}</div>}
      </div>
    </DashboardData.Provider>
  );
}
