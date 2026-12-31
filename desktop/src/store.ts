// The window's state: the app's own (from the engine side, kept fresh by a
// long poll) and where the user is (page, the item open, the character
// shown), as the Mac app's AppModel keeps them.

import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "preact/hooks";
import { ApiError, call } from "./bridge";
import { setLang, systemLanguage } from "./i18n";
import { SECTION_OF, placeNamed, section, type Page, type SectionId } from "./nav";
import { answerFor, keptKey } from "./start";
import type { AppSettings, MarketId, PlainErrorInfo, RefreshResult } from "./generated/engine";

export type { Page } from "./nav";

/** The app layer's state (crates/capital-desktop/src/app.rs, AppState). */
export interface AppState {
  version: number;
  status: string;
  busy: boolean;
  /** The failure the dialog shows, in plain words (only the player's own actions open it). */
  error: PlainErrorInfo | null;
  revision: number;
  demo: boolean;
  market: MarketId;
  played_market: MarketId | null;
  settings: AppSettings | null;
  has_credentials: boolean;
  wow_folder: string | null;
  /** The folder chosen, when it is not there now (its disk unplugged): never said to be a missing addon. */
  folder_away: string | null;
  addon_status: string;
  addon_bundled: boolean;
  game_restart_needed: boolean;
  auto_sync: boolean;
  last_game_sync: number | null;
  /** When fresh prices and the plan were written for the addon and the game has not loaded them yet (null: none waiting, or the notice was hidden). */
  addon_ready_at: number | null;
  linking_battlenet: boolean;
  show_onboarding: boolean;
  last_refresh: RefreshResult | null;
  next_refresh_at: number | null;
  app_version: string;
  platform: string;
  autostart: boolean | null;
  build: string;
  commit: string | null;
  addon_build: string | null;
  update: import("./generated/engine").UpdateInfo | null;
  updating: boolean;
  /** The version this one was updated from and what going back to it does (null: none). */
  rollback: import("./generated/engine").RollbackInfo | null;
}

/** A page a link was followed from, as it was: Back opens it again so. */
export interface Stop {
  page: Page;
  /** Its values ([useKept]) by their keys. */
  kept: Map<string, unknown>;
  /** What of the store it showed. */
  nav: Pick<Nav, "item" | "craftingTab" | "settingsTab">;
  /** How far down each part that scrolls was. */
  scrolls: Scroll[];
}

/** A part that scrolls: the nth of the page with these classes. */
interface Scroll {
  part: string;
  nth: number;
  top: number;
}

export interface Nav {
  /** The place shown: a section's tab, or Settings (nav.ts). */
  page: Page;
  back: Stop[];
  /** The item whose detail is open on the market page. */
  item: number | null;
  /** The search the market page opens with (an item's name from a link, else its id). */
  marketQuery: string | null;
  /** The recipe (spell id) the Production page's plan opens on, from a link (null: none). */
  craftingFocus: number | null;
  /** The character the Production page shows (null: everyone). */
  craftingCharacter: string | null;
  /** Production page tab: path (the first), planner, stock, lab, recipes. */
  craftingTab: string;
  /** The profession Path to 300 opens on, from a link, until the page has taken it (null: the page's own choice). */
  pathProfession: string | null;
  /** The character the Character page shows (null: the one played last). */
  sheetCharacter: string | null;
  characterSlot: number | null;
  appearance: string;
  /** The text's size: `normal` or `large` (the page's root size). */
  textSize: string;
  /** The Settings tab shown (remembered): generale, gioco, strategia, dati, battlenet, notifiche, info. */
  settingsTab: string;
}

/** How much the pages show (the engine's `detail_mode`). */
export type DetailMode = "simple" | "advanced";

type Listener = () => void;

const params = new URLSearchParams(typeof location !== "undefined" ? location.search : "");

/** The tab used last in each section, remembered between launches. */
function savedTabs(): Partial<Record<SectionId, Page>> {
  try {
    const saved = JSON.parse(localStorage.getItem("sectionTabs") ?? "{}") as Record<string, string>;
    const tabs: Partial<Record<SectionId, Page>> = {};
    for (const [id, name] of Object.entries(saved)) {
      const page = placeNamed(name);
      if (page && SECTION_OF[page] === id) tabs[id as SectionId] = page;
    }
    return tabs;
  } catch {
    return {};
  }
}

/** The parts of the page scrolled down. */
function scrollsNow(): Scroll[] {
  const all = typeof document === "undefined" ? [] : [...document.querySelectorAll<HTMLElement>(".content, .content *")];
  return all.filter((x) => x.scrollTop > 0).map((x) => ({ part: x.className, nth: all.filter((y) => y.className === x.className).indexOf(x), top: x.scrollTop }));
}

/** How long Back waits for the rows it goes down to. */
const SCROLL_WAIT_MS = 5_000;

/** Goes back down to where the page was, as its rows arrive; whatever the player does first stops it. */
function scrollBack(scrolls: Scroll[]): () => void {
  let left = scrolls;
  let frame = 0;
  const until = performance.now() + SCROLL_WAIT_MS;
  const step = () => {
    const all = [...document.querySelectorAll<HTMLElement>(".content, .content *")];
    left = left.filter((s) => {
      const x = all.filter((y) => y.className === s.part)[s.nth];
      if (!x || x.scrollHeight - x.clientHeight < s.top) return true;
      x.scrollTop = s.top;
      return false;
    });
    if (left.length > 0 && performance.now() < until) frame = requestAnimationFrame(step);
    else stop();
  };
  const stop = () => {
    cancelAnimationFrame(frame);
    for (const e of ["wheel", "pointerdown", "keydown"]) window.removeEventListener(e, stop);
  };
  for (const e of ["wheel", "pointerdown", "keydown"]) window.addEventListener(e, stop, { passive: true });
  frame = requestAnimationFrame(step);
  return stop;
}

class Store {
  app: AppState | null = null;
  /** The values of the page shown that Back gives back ([useKept]). */
  kept = new Map<string, unknown>();
  nav: Nav = {
    page: placeNamed(params.get("page")) ?? "today",
    back: [],
    item: params.get("item") ? Number(params.get("item")) : null,
    marketQuery: null,
    craftingFocus: null,
    craftingCharacter: null,
    craftingTab: localStorage.getItem("craftingTab") || "path",
    pathProfession: null,
    sheetCharacter: null,
    characterSlot: null,
    appearance: localStorage.getItem("appearance") || "system",
    textSize: localStorage.getItem("textSize") === "large" ? "large" : "normal",
    settingsTab: localStorage.getItem("settingsTab") || "generale",
  };
  /** A failure shown in the error dialog (the window's own calls): plain words, the technical text behind them. */
  localError: PlainErrorInfo | null = null;
  /** A short confirmation shown for a few seconds ("Copied."): store.notice(text). */
  toast: string | null = null;
  private toastTimer: ReturnType<typeof setTimeout> | undefined;
  private listeners = new Set<Listener>();

  subscribe(fn: Listener) {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  emit() {
    this.listeners.forEach((fn) => fn());
  }

  setApp(s: AppState) {
    this.app = s;
    // Until the welcome screen is done the language is the system's: the
    // stored one is only the engine's default then.
    setLang(s.settings?.terms_acknowledged ? s.settings.language : systemLanguage());
    this.emit();
  }

  /** The tab each section shows when chosen in the sidebar: the one used last. */
  private sectionTabs = savedTabs();

  constructor() {
    this.remember(this.nav.page);
  }

  private remember(page: Page) {
    const id = SECTION_OF[page];
    if (!id || this.sectionTabs[id] === page) return;
    this.sectionTabs = { ...this.sectionTabs, [id]: page };
    localStorage.setItem("sectionTabs", JSON.stringify(this.sectionTabs));
  }

  /** Every move ends here: the place shown, and the tab its section remembers. */
  private show(page: Page, back: Stop[], as?: Stop) {
    this.kept = as?.kept ?? new Map();
    this.nav = { ...this.nav, ...as?.nav, page, back };
    this.remember(page);
    this.stopScrolling?.();
    this.stopScrolling = as?.scrolls.length ? scrollBack(as.scrolls) : null;
    this.emit();
  }

  private stopScrolling: (() => void) | null = null;

  /** A place chosen in the sidebar starts afresh. */
  open(page: Page) {
    this.show(page, []);
  }

  /** A section chosen in the sidebar: on the tab used last. */
  openSection(id: SectionId) {
    this.open(this.sectionTab(id));
  }

  sectionTab(id: SectionId): Page {
    return this.sectionTabs[id] ?? section(id).tabs[0];
  }

  /** Another tab of the section shown: Back still returns where a link came from. */
  showTab(page: Page) {
    if (page !== this.nav.page) this.show(page, this.nav.back);
  }

  /** A link to another page, with what it opens on: Back returns here, as it is now. */
  go(page: Page, on: Partial<Nav> = {}) {
    const { item, craftingTab, settingsTab } = this.nav;
    const from: Stop = { page: this.nav.page, kept: this.kept, nav: { item, craftingTab, settingsTab }, scrolls: page === this.nav.page ? [] : scrollsNow() };
    this.setNav(on);
    if (page === from.page) return;
    this.show(page, [...this.nav.back, from].slice(-20));
  }

  goBack() {
    const back = [...this.nav.back];
    const to = back.pop();
    if (!to) return;
    this.show(to.page, back, to);
  }

  setNav(patch: Partial<Nav>) {
    this.nav = { ...this.nav, ...patch };
    if (patch.craftingTab) localStorage.setItem("craftingTab", patch.craftingTab);
    if (patch.appearance) localStorage.setItem("appearance", patch.appearance);
    if (patch.textSize) localStorage.setItem("textSize", patch.textSize);
    if (patch.settingsTab) localStorage.setItem("settingsTab", patch.settingsTab);
    this.emit();
  }

  /** Settings on one of its tabs (`gioco`, `battlenet`, …). */
  openSettings(tab: string) {
    this.go("settings", { settingsTab: tab });
  }

  /** The settings as shown: the app's, with the changes still on their way. */
  settings(): AppSettings | null {
    const s = this.app?.settings;
    return s ? { ...s, ...this.unsaved } : null;
  }

  /**
   * The level of detail every page reads: `simple` (the default, for new
   * and existing installs) or `advanced`. Set in Settings or with the
   * switch at the top of Today; a change shows at once.
   */
  detailMode(): DetailMode {
    return this.settings()?.detail_mode === "advanced" ? "advanced" : "simple";
  }

  /** Whether the pages show the simple level (plain cards, no ranges). */
  simple(): boolean {
    return this.detailMode() === "simple";
  }

  setDetailMode(mode: DetailMode) {
    if (mode !== this.detailMode()) void this.saveSettings({ detail_mode: mode });
  }

  /** Changes made and not yet saved (shown at once, saved in order). */
  private unsaved: Partial<AppSettings> = {};
  private saving: Promise<void> = Promise.resolve();

  /**
   * The one way to change settings: the change is merged onto the app's
   * current settings when its turn comes (never onto a copy taken earlier),
   * so a house chosen in the toolbar, or any other change, is never written
   * back. `refresh`: the market changed, its prices are fetched.
   */
  saveSettings(patch: Partial<AppSettings>, opts: { refresh?: boolean } = {}): Promise<void> {
    this.unsaved = { ...this.unsaved, ...patch };
    this.emit();
    this.saving = this.saving.then(async () => {
      const base = this.app?.settings;
      if (!base) return;
      const change = { ...patch };
      await act(async () => {
        await call("app.save_settings", { settings: { ...base, ...this.unsaved, ...change } });
        this.setApp(await call<AppState>("app.state"));
      });
      // What this save wrote is no longer pending (a later change to the same field stays).
      const left: Partial<AppSettings> = { ...this.unsaved };
      for (const k of Object.keys(change) as (keyof AppSettings)[]) if (left[k] === change[k]) delete left[k];
      this.unsaved = left;
      this.emit();
      if (opts.refresh) void act(() => call("app.refresh", { force: false }));
    });
    return this.saving;
  }

  /**
   * The market page on one item: the table filtered to it, its detail open.
   * The search box shows the item's name when the link knows it (a number
   * means nothing to a player), else its id.
   */
  openItem(id: number, name?: string | null) {
    this.go("market", { item: id, marketQuery: name?.trim() ? name.trim() : String(id) });
  }

  /** Production › Plan on one recipe (a craft line's own page): the row shown and marked. */
  openRecipe(spellId: number) {
    this.go("crafting", { craftingTab: "planner", craftingFocus: spellId });
  }

  openProduction(tab: string) {
    this.go("crafting", { craftingTab: tab });
  }

  /** Professions › Path to 300, on one character's profession when the link names it. */
  openPath(characterId: string | null = null, profession: string | null = null) {
    this.go("crafting", { craftingTab: "path", pathProfession: profession, ...(characterId ? { craftingCharacter: characterId } : {}) });
  }

  /** A failure for the dialog: `message` in plain words, `detail` the technical text behind its Details (null: none). */
  fail(message: string, detail: string | null = null) {
    this.localError = { message, detail };
    this.emit();
  }

  /** A caught failure for the dialog: a call's comes in plain words, its technical text apart. */
  failWith(e: unknown) {
    this.fail(e instanceof Error ? e.message : String(e), e instanceof ApiError ? e.detail : null);
  }

  notice(text: string) {
    this.toast = text;
    this.emit();
    clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => {
      this.toast = null;
      this.emit();
    }, 2600);
  }

  clearError() {
    this.localError = null;
    this.emit();
    if (this.app?.error) void call("app.clear_error").catch(() => undefined);
  }
}

export const store = new Store();

/** Keeps the app state fresh: each answer comes when it changes. */
export async function pollState() {
  let since = 0;
  for (;;) {
    try {
      const s = await call<AppState>(since === 0 ? "app.state" : "app.wait_state", { since, timeout_ms: 25_000 });
      // A state older than the one shown (a save read the newer one first) is
      // skipped; a restarted app, counting from the start again, is taken.
      if (!store.app || s.version > store.app.version || s.version < since) store.setApp(s);
      since = s.version;
    } catch {
      await new Promise((r) => setTimeout(r, 1500));
    }
  }
}

/**
 * Re-renders on every change of the store. It listens from the drawing
 * itself (a layout effect), not from the frame after it: the app's state
 * often arrives in between, and a window that missed it stayed empty.
 */
export function useStore(): { app: AppState | null; nav: Nav } {
  const [, force] = useState(0);
  useLayoutEffect(() => store.subscribe(() => force((n) => n + 1)), []);
  return { app: store.app, nav: store.nav };
}

/**
 * A page's own value that Back gives back as it was (a tab, a budget, a
 * filter): as `useState`, with a key of the page's. A page opened any other
 * way starts from `initial`.
 */
export function useKept<T>(key: string, initial: T | (() => T)): [T, (v: T | ((old: T) => T)) => void] {
  // (The values of this visit: another page's are in place once it is left.)
  const [kept] = useState(() => store.kept);
  const [value, set] = useState<T>(() => (kept.has(key) ? (kept.get(key) as T) : initial instanceof Function ? initial() : initial));
  kept.set(key, value);
  return [value, set];
}

export interface Loaded<T> {
  data: T | undefined;
  error: string | null;
  loading: boolean;
  reload: () => void;
}

/** The last answers of the loads with a `keep`, for a page opened again; none outlives something the player did. */
const answers = new Map<string, unknown>();
const KEPT_MAX = 60;

/**
 * Data a page shows: loaded again when the app's data change (revision),
 * when the market changes, or when `deps` change. The last answer stays on
 * screen while the next one loads, unless it is another house's (`account`:
 * it is the same in every house); with `keep` (the call and what it is
 * asked for) also when the page is left and opened again on the same data,
 * so a plan that takes seconds to work out does not start from an empty page
 * every time.
 */
export function useLoad<T>(fn: () => Promise<T>, deps: unknown[], opts: { quiet?: boolean; keep?: string; account?: boolean } = {}): Loaded<T> {
  const app = store.app;
  const keep = opts.keep && app ? keptKey(app, opts.keep) : null;
  const [answer, setAnswer] = useState<{ value: T; where: string } | undefined>(undefined);
  // How the last load ended, and for which house.
  const [ended, setEnded] = useState<{ error: string | null; where: string } | null>(null);
  const [asking, setAsking] = useState(true);
  const [tick, setTick] = useState(0);
  const seq = useRef(0);
  const marketKey = app ? `${app.market.region}/${app.market.ruleset}/${app.market.house}` : "";
  const where = `${app?.demo}|${opts.account ? "" : marketKey}`;
  useEffect(() => {
    if (!app) return;
    const mine = ++seq.current;
    setAsking(true);
    fn()
      .then((v) => {
        if (mine !== seq.current) return;
        setAnswer({ value: v, where });
        setEnded({ error: null, where });
        if (keep) {
          if (answers.size >= KEPT_MAX) answers.clear();
          answers.set(keep, v);
        }
      })
      .catch((e: Error) => {
        if (mine !== seq.current) return;
        setEnded({ error: e.message, where });
        if (!opts.quiet) store.failWith(e);
      })
      .finally(() => {
        if (mine === seq.current) setAsking(false);
      });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [app?.revision, marketKey, app?.demo, tick, ...deps]);
  const data = answerFor(where, answer, keep ? (answers.get(keep) as T | undefined) : undefined);
  const error = ended?.where === where ? ended.error : null;
  // (A house just chosen is loading from its first drawing.)
  const loading = asking || ended?.where !== where;
  return useMemo(() => ({ data, error, loading, reload: () => setTick((n) => n + 1) }), [data, error, loading]);
}

/** Runs an action, showing its error in the dialog; true when it worked. */
export async function act(fn: () => Promise<unknown>): Promise<boolean> {
  try {
    await fn();
    answers.clear();
    return true;
  } catch (e) {
    store.failWith(e);
    return false;
  }
}

export function market(): MarketId {
  return store.app?.market ?? { region: "eu", ruleset: "normal", house: "alliance" };
}
