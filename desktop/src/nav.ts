// Where things are: six sections in the sidebar, each holding its pages as
// tabs, and Settings apart. A page id (the pages of earlier versions keep
// theirs: `trading`, `markets`, `dashboard`…) names a place: the table
// below says which section holds it, and the page is the tab opened there.
// Every link, the search, `?page=` and the toolbar's Back go through it, so
// no id leads to a page that is gone. As the Mac app's Navigation.swift.

import type { LucideIcon } from "lucide-preact";
import { ArrowLeftRight, ChartLine, Compass, FlaskConical, Landmark, ListChecks, Settings } from "lucide-preact";
import { L } from "./i18n";

export type Page =
  | "today"
  | "dashboard"
  | "market"
  | "markets"
  | "demand"
  | "crafting"
  | "trading"
  | "vendor"
  | "character"
  | "portfolio"
  | "accounting"
  | "maps"
  | "atlas"
  | "services"
  | "settings";

export type SectionId = "today" | "market" | "professions" | "trade" | "explore" | "wealth";

/**
 * Every page id and the section that holds it (Settings: none, it stands
 * apart), in the order of the tabs. The one table every way of moving reads:
 * a link, the search, `?page=`, Back.
 */
export const SECTION_OF: Record<Page, SectionId | null> = {
  today: "today",
  market: "market",
  markets: "market",
  demand: "market",
  crafting: "professions",
  trading: "trade",
  vendor: "trade",
  services: "trade",
  atlas: "explore",
  maps: "explore",
  dashboard: "wealth",
  portfolio: "wealth",
  accounting: "wealth",
  character: "wealth",
  settings: null,
};

export interface Section {
  id: SectionId;
  title: () => string;
  icon: LucideIcon;
  /** Its pages, as tabs in this order; the first is shown the first time. */
  tabs: Page[];
}

const tabsOf = (id: SectionId) => (Object.keys(SECTION_OF) as Page[]).filter((p) => SECTION_OF[p] === id);

/** The sidebar, top to bottom. */
export const SECTIONS: Section[] = [
  { id: "today", title: () => L("Oggi", "Today"), icon: ListChecks, tabs: tabsOf("today") },
  { id: "market", title: () => L("Mercato", "Market"), icon: ChartLine, tabs: tabsOf("market") },
  { id: "professions", title: () => L("Professioni", "Professions"), icon: FlaskConical, tabs: tabsOf("professions") },
  { id: "trade", title: () => L("Commercio", "Trade"), icon: ArrowLeftRight, tabs: tabsOf("trade") },
  { id: "explore", title: () => L("Esplorazione", "Explore"), icon: Compass, tabs: tabsOf("explore") },
  { id: "wealth", title: () => L("Patrimonio", "Wealth"), icon: Landmark, tabs: tabsOf("wealth") },
];

export const SETTINGS_ICON = Settings;

export function section(id: SectionId): Section {
  return SECTIONS.find((s) => s.id === id) ?? SECTIONS[0];
}

/** The section a page is in (null: Settings). */
export function sectionOf(page: Page): Section | null {
  const id = SECTION_OF[page];
  return id ? section(id) : null;
}

/** A page's name as its tab says it. */
export function tabTitle(page: Page): string {
  switch (page) {
    case "today":
      return L("Oggi", "Today");
    case "market":
      return L("Prezzi", "Prices");
    case "markets":
      return L("Tra mercati", "Cross-market");
    case "demand":
      return L("Domanda", "Demand");
    case "crafting":
      return L("Produzione", "Production");
    case "trading":
      return L("Occasioni", "Bargains");
    case "vendor":
      return L("Sotto il prezzo del mercante", "Under merchant price");
    case "services":
      return L("Servizi", "Services");
    case "atlas":
      return L("Atlante", "Atlas");
    case "maps":
      return L("Mappe", "Maps");
    case "dashboard":
      return L("Panoramica", "Overview");
    case "portfolio":
      return L("Portafoglio", "Portfolio");
    case "accounting":
      return L("Contabilità", "Accounting");
    case "character":
      return L("Personaggio", "Character");
    case "settings":
      return L("Impostazioni", "Settings");
  }
}

/** What the window calls a place: its tab where the section has tabs, else the section. */
export function placeTitle(page: Page): string {
  const s = sectionOf(page);
  if (!s) return tabTitle(page);
  return s.tabs.length > 1 ? tabTitle(page) : s.title();
}

/** The place a name gives (`?page=`, the screenshots' `--page`): a page id, or a section's id for its first tab. */
export function placeNamed(name: string | null | undefined): Page | null {
  if (!name) return null;
  if (Object.prototype.hasOwnProperty.call(SECTION_OF, name)) return name as Page;
  const s = SECTIONS.find((x) => x.id === name);
  return s ? s.tabs[0] : null;
}
