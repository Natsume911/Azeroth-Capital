// The search (Ctrl+K, or the field in the sidebar): sections, tabs and
// settings by name and by the words a player uses (search.ts), the items
// of the market through the engine's own item search (the Market page's,
// asked once typing pauses), and recipes from the production data, loaded
// once. Arrows choose, Enter opens, Esc closes. As the Mac app's
// SearchPalette.swift.

import "./SearchPalette.css";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "preact/hooks";
import { CornerDownLeft, FlaskConical, Search } from "lucide-preact";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, store } from "../store";
import { SECTIONS, SETTINGS_ICON, section, tabTitle } from "../nav";
import { destinationSection, findDestinations, fold, startingPoints, type Destination } from "../search";
import { engine, type Craft, type MarketRow } from "../generated/engine";
import { Coins, ItemIcon, ItemName, openDialogs, Spinner } from "./ui";

/** The key that opens the search, as this keyboard says it. */
export function searchShortcut(): string {
  return typeof navigator !== "undefined" && /Mac/i.test(navigator.platform) ? "⌘K" : "Ctrl K";
}

type Result = { kind: "destination"; d: Destination } | { kind: "item"; row: MarketRow } | { kind: "recipe"; craft: Craft };

/** The recipes of the production data, asked once per change of the data or the market. */
let recipeCache: { key: string; crafts: Promise<Craft[]> } | null = null;

function allRecipes(): Promise<Craft[]> {
  const app = store.app;
  const m = market();
  const key = `${app?.revision}|${app?.demo}|${m.region}/${m.ruleset}/${m.house}`;
  if (recipeCache?.key !== key) {
    recipeCache = {
      key,
      crafts: engine
        .crafting(m, null)
        .then((v) => v.crafts)
        .catch(() => []),
    };
  }
  return recipeCache.crafts;
}

/** Recipes whose name, or the item they make, has every word typed. */
function matchRecipes(crafts: Craft[], query: string, limit: number): Craft[] {
  const q = fold(query);
  const words = q.split(" ").filter(Boolean);
  if (q.length < 2) return [];
  const seen = new Set<number>();
  const found: { c: Craft; rank: number }[] = [];
  for (const c of crafts) {
    if (seen.has(c.spell_id)) continue;
    const name = fold(c.name);
    const hay = (name + " " + fold(c.product_name)).split(" ");
    if (!words.every((w) => hay.some((x) => x.startsWith(w)))) continue;
    seen.add(c.spell_id);
    found.push({ c, rank: (name.startsWith(q) ? 0 : 2) + (c.known ? 0 : 1) });
  }
  found.sort((a, b) => a.rank - b.rank || a.c.name.length - b.c.name.length || a.c.name.localeCompare(b.c.name));
  return found.slice(0, limit).map((x) => x.c);
}

function DestinationIcon(p: { d: Destination }) {
  const id = destinationSection(p.d);
  const Icon = id ? section(id).icon : p.d.key === "section:settings" || p.d.kind === "settings" ? SETTINGS_ICON : SECTIONS[0].icon;
  return (
    <span class="sp-icon">
      <Icon size={16} />
    </span>
  );
}

const pricesPlace = () => `${section("market").title()} › ${tabTitle("market")}`;

function ResultRow(p: { r: Result; on: boolean; onHover: () => void; onOpen: () => void; rowRef: (el: HTMLButtonElement | null) => void }) {
  const r = p.r;
  let body;
  if (r.kind === "destination") {
    body = (
      <>
        <DestinationIcon d={r.d} />
        <span class="sp-name">{L(r.d.name[0], r.d.name[1])}</span>
        <span class="sp-where">{r.d.where()}</span>
      </>
    );
  } else if (r.kind === "item") {
    body = (
      <>
        <span class="sp-icon">
          <ItemIcon icon={r.row.icon} quality={r.row.quality} size={20} />
        </span>
        <span class="sp-name">
          <ItemName name={r.row.name} quality={r.row.quality} />
        </span>
        <span class="sp-price num">
          <Coins copper={r.row.min_buyout} />
        </span>
        <span class="sp-where">{pricesPlace()}</span>
      </>
    );
  } else {
    body = (
      <>
        <span class="sp-icon">
          <FlaskConical size={16} />
        </span>
        <span class="sp-name">
          {r.craft.name}
          <span class="caption">{` · ${Fmt.profession(r.craft.profession)}${r.craft.known ? L(" · nota", " · known") : ""}`}</span>
        </span>
        <span class="sp-where" title={L("Si apre l'oggetto che crea, con la ricetta e i suoi materiali.", "Opens the item it makes, with the recipe and its materials.")}>
          {pricesPlace()}
        </span>
      </>
    );
  }
  return (
    <button type="button" tabIndex={-1} ref={p.rowRef} class={`sp-row ${p.on ? "on" : ""}`} role="option" aria-selected={p.on} onMouseMove={p.onHover} onClick={p.onOpen}>
      {body}
      {p.on && <CornerDownLeft size={14} class="sp-enter" aria-hidden="true" />}
    </button>
  );
}

export function SearchPalette(p: { onClose: () => void }) {
  const [query, setQuery] = useState("");
  const [index, setIndex] = useState(0);
  const [items, setItems] = useState<MarketRow[]>([]);
  const [itemsLoading, setItemsLoading] = useState(false);
  const [crafts, setCrafts] = useState<Craft[] | null>(null);
  const input = useRef<HTMLInputElement>(null);
  const rows = useRef<(HTMLButtonElement | null)[]>([]);
  const q = fold(query);

  useEffect(() => input.current?.focus(), []);

  // Items: the engine's search, once typing pauses; the answer to an older query is dropped.
  useEffect(() => {
    const text = query.trim();
    if (fold(text).length < 2) {
      setItems([]);
      setItemsLoading(false);
      return;
    }
    let live = true;
    const t = setTimeout(() => {
      setItemsLoading(true);
      engine
        .marketTable(market(), text, "turnover", 8, "", false)
        .then((table) => live && setItems(table.rows))
        .catch(() => live && setItems([]))
        .finally(() => live && setItemsLoading(false));
    }, 220);
    return () => {
      live = false;
      clearTimeout(t);
    };
  }, [query]);

  // Recipes: the production data, once, when there is something to look for.
  useEffect(() => {
    if (q.length < 2 || crafts !== null) return;
    let live = true;
    void allRecipes().then((list) => live && setCrafts(list));
    return () => {
      live = false;
    };
  }, [q.length >= 2]);

  const groups = useMemo(() => {
    if (!q) return [{ title: L("Vai a", "Go to"), results: startingPoints().map((d): Result => ({ kind: "destination", d })) }];
    return [
      { title: L("Sezioni e pagine", "Sections and pages"), results: findDestinations(query, ["section", "page"], 6).map((d): Result => ({ kind: "destination", d })) },
      { title: L("Impostazioni", "Settings"), results: findDestinations(query, ["settings"], 4).map((d): Result => ({ kind: "destination", d })) },
      { title: L("Oggetti", "Items"), results: items.map((row): Result => ({ kind: "item", row })) },
      { title: L("Ricette", "Recipes"), results: matchRecipes(crafts ?? [], query, 6).map((craft): Result => ({ kind: "recipe", craft })) },
    ].filter((g) => g.results.length > 0);
  }, [q, items, crafts]);
  const flat = groups.flatMap((g) => g.results);

  // A new query starts from the first result; new results never leave the choice past the end.
  useEffect(() => setIndex(0), [q]);
  useEffect(() => {
    if (index >= flat.length && flat.length > 0) setIndex(flat.length - 1);
  }, [flat.length]);
  useEffect(() => rows.current[index]?.scrollIntoView({ block: "nearest" }), [index]);

  const open = (r: Result | undefined) => {
    if (!r) return;
    p.onClose();
    if (r.kind === "destination") r.d.open();
    else if (r.kind === "item") store.openItem(r.row.item_id, r.row.name);
    else store.openItem(r.craft.product_id, r.craft.product_name);
  };

  // In front of a form left open behind it: Escape is for the search alone.
  useLayoutEffect(() => {
    openDialogs.push("search");
    return () => void openDialogs.splice(openDialogs.indexOf("search"), 1);
  }, []);

  // The keys, wherever the focus is while the search is open.
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        e.stopImmediatePropagation();
        p.onClose();
      } else if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        e.preventDefault();
        const n = flat.length;
        if (n > 0) setIndex((i) => (e.key === "ArrowDown" ? (i + 1) % n : (i - 1 + n) % n));
      } else if (e.key === "Enter" && !e.isComposing) {
        e.preventDefault();
        open(flat[index]);
      }
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  });

  const waiting = q.length >= 2 && (itemsLoading || crafts === null);
  let at = 0;
  return (
    <div class="overlay sp-overlay" onMouseDown={(e) => e.target === e.currentTarget && p.onClose()}>
      <div class="card sp-palette" role="dialog" aria-modal="true" aria-label={L("Cerca", "Search")}>
        <div class="sp-field">
          <Search size={16} />
          <input
            ref={input}
            type="text"
            value={query}
            placeholder={L("Cerca oggetti, ricette, pagine, impostazioni…", "Search items, recipes, pages, settings…")}
            aria-label={L("Cerca", "Search")}
            aria-controls="sp-results"
            spellcheck={false}
            onInput={(e) => setQuery((e.target as HTMLInputElement).value)}
          />
          {waiting && <Spinner />}
        </div>
        <div class="sp-results" id="sp-results" role="listbox">
          {groups.map((g) => (
            <div key={g.title} class="sp-group">
              <div class="sp-group-title">{g.title}</div>
              {g.results.map((r) => {
                const i = at++;
                return <ResultRow key={i} r={r} on={i === index} onHover={() => setIndex(i)} onOpen={() => open(r)} rowRef={(el) => (rows.current[i] = el)} />;
              })}
            </div>
          ))}
          {q && flat.length === 0 && !waiting && <div class="sp-empty">{Lf("Niente per «{query}».", "Nothing for “{query}”.", { query: query.trim() })}</div>}
        </div>
        <div class="sp-hints caption">
          <span>
            <kbd>↑</kbd> <kbd>↓</kbd> {L("per scegliere", "to choose")}
          </span>
          <span>
            <kbd>{L("Invio", "Enter")}</kbd> {L("per aprire", "to open")}
          </span>
          <span>
            <kbd>Esc</kbd> {L("per chiudere", "to close")}
          </span>
        </div>
      </div>
    </div>
  );
}
