// Farming maps: the gathering nodes recorded in game, the shortest loop
// between them for each zone, on the zone's real map, and the way to take
// that loop into the game (the addon's route with TomTom, or `/way`).
// As the Mac app's MapsView.
//
// The zone's real map is drawn from the game installed on this PC (the
// World of Warcraft folder holding the game's `_forever_` folder, only
// read): no Blizzard map art is shipped with the app or downloaded. Until
// the game folder is chosen, the page says how to see it, above the map.

import { useEffect, useRef, useState } from "preact/hooks";
import { CircleEllipsis, Hourglass, Leaf, Map as MapIcon, Send, TriangleExclamationPoint } from "lucide-preact";
import { call } from "../bridge";
import { L, Lc, Lf } from "../i18n";
import { act, store, useKept, useLoad, useStore, type Loaded } from "../store";
import { NoRows } from "../components/NoRows";
import { engine, type MapPointRecord, type Route } from "../generated/engine";
import { EmptyLine, EmptyState, HelpTip, Panel, Segmented, Select } from "../components/ui";
import { MAP_RATIO, MapBanner, NodeBadge, cachedMap, chooseGameFolder, gameFolderText, gameMap, useSize, type MapPicture } from "./MapsCommon";

interface MapState {
  picture: MapPicture | null;
  note: string | null;
  loading: boolean;
}

export function MapsPage() {
  const { app } = useStore();
  const hasGameRoot = !!app?.wow_folder;
  const zones = useLoad(() => engine.zones(), [], { account: true });
  const all = { title: L("Mostra tutto", "Show all"), run: () => setKind(null) };
  const [zone, setZone] = useKept<string | null>("zone", null);
  const [kind, setKind] = useKept<string | null>("kind", null);
  /** On the loop (default) or the whole zone. */
  const [wholeZone, setWholeZone] = useKept("whole", false);
  /** The node picked in the list, shown larger on the map. */
  const [selected, setSelected] = useState<number | null>(null);
  /** An image of the user's own, under the loop when the game's map is not there. */
  const [background, setBackground] = useState<MapPicture | null>(null);
  const [map, setMap] = useState<MapState>({ picture: null, note: null, loading: false });

  // The first zone, whenever the list arrives (and the one shown is gone).
  useEffect(() => {
    const list = zones.data;
    if (!list) return;
    if (zone === null || !list.includes(zone)) setZone(list[0] ?? null);
  }, [zones.data]);

  const route = useLoad<Route | null>(() => (zone ? engine.route(zone, kind) : Promise.resolve(null)), [zone, kind]);
  const r = zone && route.data && route.data.zone === zone ? route.data : null;
  const points = r?.points ?? [];

  useEffect(() => setSelected(null), [zone, kind]);

  // The zone's real map, from the game installed on this PC.
  const mapId = r?.map_id ?? null;
  useEffect(() => {
    if (!hasGameRoot || mapId === null) {
      setMap({ picture: null, note: null, loading: false });
      return;
    }
    const have = cachedMap(mapId);
    if (have) {
      setMap({ picture: have, note: null, loading: false });
      return;
    }
    let live = true;
    setMap({ picture: null, note: null, loading: true });
    void gameMap(mapId).then((found) => live && setMap({ ...found, loading: false }));
    return () => {
      live = false;
    };
  }, [mapId, hasGameRoot, app?.revision]);

  const mapImage = map.picture ?? background;

  return (
    <div class="maps-page">
      <div class="maps-main">
        <Toolbar zones={zones.data ?? []} zone={zone} setZone={setZone} kind={kind} setKind={setKind} setBackground={setBackground} />
        {!mapImage && <Banner zone={zone} hasGameRoot={hasGameRoot} loading={map.loading} note={map.note} />}
        <div class="card maps-card">
          <MapCanvas points={points} picture={mapImage} wholeZone={wholeZone} selected={selected} pick={setSelected} />
          {points.length > 0 && (
            <div class="maps-zoom">
              <Segmented
                value={wholeZone ? "zone" : "loop"}
                options={[
                  { value: "loop", label: L("Sul percorso", "On the loop") },
                  { value: "zone", label: L("Zona intera", "Whole zone") },
                ]}
                onChange={(v) => setWholeZone(v === "zone")}
              />
            </div>
          )}
          {points.length === 0 && zone !== null && !route.loading && (
            <div class="maps-none">
              {route.error !== null ? (
                <NoRows of={route} failed={L("Il percorso non si è caricato.", "The loop did not load.")}>
                  {null}
                </NoRows>
              ) : kind !== null ? (
                <EmptyLine text={noneOfKind(kind)} action={all} />
              ) : (
                <div>{L("Nessun nodo in questa zona per ora: raccogli con l'addon attivo e si segnano da soli.", "No nodes in this zone yet: gather with the addon on and they are noted by themselves.")}</div>
              )}
            </div>
          )}
        </div>
      </div>
      <SidePanel route={r} load={route} kind={kind} all={all} selected={selected} setSelected={setSelected} />
    </div>
  );
}

// ------------------------------------------------------------------ toolbar

/** One line: the zone and what to show as two menus, and the rest in a third. */
function Toolbar(p: {
  zones: string[];
  zone: string | null;
  setZone: (z: string | null) => void;
  kind: string | null;
  setKind: (k: string | null) => void;
  setBackground: (b: MapPicture | null) => void;
}) {
  return (
    <div class="maps-toolbar">
      <div class="zone-pick">
        <MapIcon size={17} style={{ color: "var(--gold)", flex: "none" }} aria-hidden="true" />
        <Select
          value={p.zone ?? ""}
          title={L("Zona", "Zone")}
          options={[{ value: "", label: L("Scegli una zona", "Choose a zone") }, ...p.zones.map((z) => ({ value: z, label: z }))]}
          onChange={(v) => p.setZone(v === "" ? null : v)}
        />
      </div>
      <label>
        {L("Mostra", "Show")}
        <Select
          value={p.kind ?? ""}
          options={[
            { value: "", label: L("Tutto", "All") },
            { value: "herb", label: L("Erbe", "Herbs") },
            { value: "ore", label: L("Minerali", "Ore") },
            { value: "fish", label: L("Pesca", "Fishing") },
            { value: "manual", label: L("Segnati", "Marked") },
          ]}
          onChange={(v) => p.setKind(v === "" ? null : v)}
        />
      </label>
      <div class="grow" />
      <MoreMenu setBackground={p.setBackground} />
    </div>
  );
}

function readFile(file: File, as: "url" | "text"): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result ?? ""));
    reader.onerror = () => reject(reader.error ?? new Error("read failed"));
    if (as === "url") reader.readAsDataURL(file);
    else reader.readAsText(file);
  });
}

/** The game folder, a background image of one's own, points to import. */
function MoreMenu(p: { setBackground: (b: MapPicture | null) => void }) {
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const imageInput = useRef<HTMLInputElement>(null);
  const pointsInput = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (!open) return;
    const outside = (e: MouseEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) setOpen(false);
    };
    const key = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    window.addEventListener("mousedown", outside);
    window.addEventListener("keydown", key);
    return () => {
      window.removeEventListener("mousedown", outside);
      window.removeEventListener("keydown", key);
    };
  }, [open]);

  const pick = (input: HTMLInputElement | null) => {
    setOpen(false);
    if (!input) return;
    input.value = "";
    input.click();
  };

  const chooseBackground = async (file: File | undefined) => {
    if (!file) return;
    const src = await readFile(file, "url").catch(() => null);
    if (!src || !src.startsWith("data:image/")) return;
    const img = new Image();
    img.onload = () => p.setBackground({ src, width: img.naturalWidth, height: img.naturalHeight });
    img.src = src;
  };

  const importPoints = async (file: File | undefined) => {
    if (!file || file.size >= 4_000_000) return;
    const json = await readFile(file, "text").catch(() => null);
    if (json === null) return;
    void act(async () => {
      const n = await engine.importMapPointsJson(json);
      store.notice(Lf(`Importati {n} punti.`, `Imported {n} points.`, { n }));
      await call("app.reload");
    });
  };

  return (
    <div class="maps-more" ref={box}>
      <button class="btn icon" title={L("Altro", "More")} aria-label={L("Altro", "More")} aria-haspopup="menu" aria-expanded={open} onClick={() => setOpen(!open)}>
        <CircleEllipsis size={19} />
      </button>
      {open && (
        <div class="card maps-more-menu" role="menu">
          <button role="menuitem" onClick={() => (setOpen(false), chooseGameFolder())}>
            {L("Cartella _forever_ del gioco…", "The game's _forever_ folder…")}
          </button>
          <button role="menuitem" onClick={() => pick(imageInput.current)}>
            {L("Immagine di sfondo…", "Background image…")}
          </button>
          <hr />
          <button role="menuitem" onClick={() => pick(pointsInput.current)}>
            {L("Importa punti…", "Import points…")}
          </button>
        </div>
      )}
      <input ref={imageInput} type="file" accept="image/png,image/jpeg,image/webp,image/bmp,image/gif" hidden onChange={(e) => void chooseBackground((e.target as HTMLInputElement).files?.[0])} />
      <input ref={pointsInput} type="file" accept=".json,application/json" hidden onChange={(e) => void importPoints((e.target as HTMLInputElement).files?.[0])} />
    </div>
  );
}

// ------------------------------------------------------------------- banner

/** In place of the real map: how to see it, or why it is not there. */
function Banner(p: { zone: string | null; hasGameRoot: boolean; loading: boolean; note: string | null }) {
  const place = p.zone ?? L("questa zona", "this zone");
  if (p.loading) {
    return (
      <MapBanner
        icon={Hourglass}
        title={Lf(`Disegno la mappa di {place}…`, `Drawing the map of {place}…`, { place })}
        text={L("La prima volta ci vuole qualche secondo: poi resta pronta.", "The first time takes a few seconds: then it stays ready.")}
      />
    );
  }
  if (!p.hasGameRoot) {
    return (
      <MapBanner
        icon={MapIcon}
        title={Lf(`Vedi la mappa vera di {place}`, `See the real map of {place}`, { place })}
        text={gameFolderText()}
        actions={[{ title: L("Scegli la cartella…", "Choose the folder…"), run: chooseGameFolder }]}
      />
    );
  }
  return (
    <MapBanner
      icon={TriangleExclamationPoint}
      tint="var(--caution)"
      title={Lf(`La mappa di {place} non si può disegnare`, `The map of {place} cannot be drawn`, { place })}
      text={p.note ?? L("Sincronizza dopo essere entrato in gioco con l'addon aggiornato.", "Sync after logging in with the updated addon.")}
      actions={[{ title: L("Scegli di nuovo…", "Choose again…"), run: chooseGameFolder }]}
    />
  );
}

// --------------------------------------------------------------- side panel

/** "5 Peacebloom · 5 Silverleaf": what the loop gathers. */
function summary(points: MapPointRecord[]): string {
  const counts: [string, number][] = [];
  for (const p of points) {
    const found = counts.find((c) => c[0] === p.name);
    if (found) found[1] += 1;
    else counts.push([p.name, 1]);
  }
  return counts
    .sort((a, b) => b[1] - a[1])
    .map(([name, n]) => `${n} ${name}`)
    .join(" · ");
}

async function copy(text: string) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    const area = document.createElement("textarea");
    area.value = text;
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    document.execCommand("copy");
    area.remove();
  }
  store.notice(L("Punti copiati: incollali nella chat di gioco, con TomTom.", "Points copied: paste them in the game chat, with TomTom."));
}

/** Writes the addon's data (the loops included); the game folder first, if it is not known. */
function sendToAddon() {
  void act(async () => {
    const app = store.app;
    if (app && !app.demo && !app.wow_folder) {
      const chosen = await call<boolean>("app.choose_game_folder");
      if (!chosen) return;
    }
    await call("app.export_addon_data", { character_id: null });
  });
}

/** The zone may have nodes, none of the kind shown. */
function noneOfKind(kind: string): string {
  switch (kind) {
    case "herb":
      return L("Nessun'erba fra i nodi segnati in questa zona.", "No herbs among the nodes noted in this zone.");
    case "ore":
      return L("Nessun minerale fra i nodi segnati in questa zona.", "No ore among the nodes noted in this zone.");
    case "fish":
      return L("Nessun banco di pesca fra i nodi segnati in questa zona.", "No fishing pools among the nodes noted in this zone.");
    default:
      return L("Nessun punto segnato a mano in questa zona.", "No points marked by hand in this zone.");
  }
}

function SidePanel(p: { route: Route | null; load: Loaded<Route | null>; kind: string | null; all: { title: string; run: () => void }; selected: number | null; setSelected: (i: number | null) => void }) {
  const { app } = useStore();
  const r = p.route;
  // A new zone's loop on its way, or one that did not load (the map says
  // so): nothing rather than "no nodes".
  if (!r && (p.load.loading || p.load.error !== null)) return <aside class="maps-side" />;
  if (p.kind !== null && (!r || r.points.length === 0)) {
    return (
      <aside class="maps-side">
        <EmptyState art="atlas" icon={Leaf} title={L("Nessun nodo di questo tipo", "No nodes of this kind")} message={noneOfKind(p.kind)} action={p.all} prominent={false} />
      </aside>
    );
  }
  if (!r || r.points.length === 0) {
    return (
      <aside class="maps-side">
        <EmptyState art="atlas"
          icon={Leaf}
          title={L("Nessun nodo", "No nodes")}
          message={L(
            "Raccogli erbe, minerali o pesca con l'addon attivo: ogni nodo si segna da solo, con zona e posizione. Dopo /reload compare qui, con il percorso di raccolta più breve tra i nodi.",
            "Gather herbs, ore or fish with the addon on: every node is noted by itself, with zone and position. After /reload it shows here, with the shortest loop between the nodes.",
          )}
        />
      </aside>
    );
  }
  const n = r.points.length;
  return (
    <aside class="maps-side">
      <Panel
        title={L("Il tuo percorso di raccolta", "Your gathering loop")}
        help={L(
          "Il percorso collega i nodi nel modo più breve in linea d'aria: non sa di montagne, acqua o nemici.",
          "The loop joins the nodes by the shortest way as the crow flies: it knows nothing of mountains, water or enemies.",
        )}
      >
        <div>
          <div class="maps-loop-title">{Lf(`{n} nodi, in quest'ordine`, `{n} nodes, in this order`, { n })}</div>
          <div class="muted">{summary(r.points)}</div>
        </div>
        <div class="maps-loop-list">
          {r.points.map((pt, i) => (
            <button
              key={`${pt.id}-${i}`}
              class={`maps-loop-row ${p.selected === i ? "on" : ""}`}
              aria-pressed={p.selected === i}
              onClick={() => p.setSelected(p.selected === i ? null : i)}
            >
              <NodeBadge kind={pt.kind} number={i + 1} size={22} />
              <span class="n">{pt.name}</span>
              {i === 0 && <span class="caption gold">{L("partenza", "start")}</span>}
              <span class="caption num maps-xy">
                {pt.x.toFixed(1)}, {pt.y.toFixed(1)}
              </span>
            </button>
          ))}
        </div>
      </Panel>
      <Panel title={L("Nel gioco", "In game")}>
        <button class="btn primary maps-big maps-send" onClick={sendToAddon}>
          <Send size={15} />
          {L("Manda il percorso all'addon", "Send the loop to the addon")}
        </button>
        {/* (The game's loop goes through every node of each zone.) */}
        {p.kind !== null && <div class="muted">{L("In gioco arriva il percorso con tutti i nodi della zona, non solo quelli mostrati qui.", "The game gets the loop with every node of the zone, not only the ones shown here.")}</div>}
        <div class="row muted" style={{ gap: "4px" }}>
          {app?.game_restart_needed
            ? L("Poi chiudi e riapri WoW, e in gioco scrivi /ac route.", "Then quit and restart WoW, and type /ac route in game.")
            : L("Poi in gioco: /reload e /ac route.", "Then in game: /reload and /ac route.")}
          <HelpTip>
            {L(
              "Poi in gioco scrivi /reload e /ac route. Con TomTom vedi tutti i nodi e la freccia ti porta dal primo; senza TomTom compare il segnalino della mappa, e /ac route next passa al nodo dopo. Sulla mappa del mondo il percorso è già disegnato.",
              "Then in game type /reload and /ac route. With TomTom you see every node and the arrow takes you to the first; without TomTom the map's pin appears, and /ac route next moves to the next node. The loop is already drawn on the world map.",
            )}
          </HelpTip>
        </div>
        <div>
          <button class="btn link" style={{ paddingLeft: 0 }} onClick={() => void copy(r.way_commands.join("\n"))}>
            {L("Copia i punti per TomTom (/way)", "Copy the points for TomTom (/way)")}
          </button>
        </div>
      </Panel>
    </aside>
  );
}

// ------------------------------------------------------------------ canvas

interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

const FULL: Rect = { x: 0, y: 0, w: 1, h: 1 };

/** The part of the map shown, in fractions: the loop with a margin, shaped
 *  like the frame; the whole map when that is smaller. */
function viewWindow(points: MapPointRecord[], wholeZone: boolean, frame: { width: number; height: number }, ratio: number): Rect {
  if (wholeZone || points.length === 0 || frame.width <= 0 || frame.height <= 0) return FULL;
  const xs = points.map((p) => p.x / 100);
  const ys = points.map((p) => p.y / 100);
  const x0 = Math.min(...xs);
  const x1 = Math.max(...xs);
  const y0 = Math.min(...ys);
  const y1 = Math.max(...ys);
  // A margin around the loop, and never closer than a quarter of the zone.
  let du = Math.max((x1 - x0) * 1.35, 0.25);
  let dv = Math.max((y1 - y0) * 1.35, 0.25);
  // The window's shape matches the frame's (in the map's own pixels).
  const frameRatio = frame.width / frame.height;
  if ((ratio * du) / dv > frameRatio) dv = (ratio * du) / frameRatio;
  else du = (frameRatio * dv) / ratio;
  if (du >= 1 || dv >= 1) return FULL;
  const cx = (x0 + x1) / 2;
  const cy = (y0 + y1) / 2;
  const u = Math.min(Math.max(cx - du / 2, 0), 1 - du);
  const v = Math.min(Math.max(cy - dv / 2, 0), 1 - dv);
  return { x: u, y: v, w: du, h: dv };
}

/** The map, a window of it around the loop (or the whole zone), the loop's
 *  way with arrows, and the nodes as numbered discs. Points are percents of
 *  the zone's map, as in the game. */
function MapCanvas(p: { points: MapPointRecord[]; picture: MapPicture | null; wholeZone: boolean; selected: number | null; pick: (i: number | null) => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const geo = useSize(ref);
  const ratio = p.picture && p.picture.height > 0 ? p.picture.width / p.picture.height : MAP_RATIO;
  const points = p.points;

  // The frame: the map's shape when the whole map shows, else all the room there is.
  const fitWidth = Math.min(geo.width, geo.height * ratio);
  const fit = { width: fitWidth, height: fitWidth / ratio };
  const zoomed = !p.wholeZone && points.length > 0;
  const frame = zoomed ? geo : fit;
  const w = viewWindow(points, p.wholeZone, frame, ratio);
  const isFull = w.w >= 1 && w.h >= 1;
  const size = isFull ? fit : frame;
  const mapSize = { width: size.width / w.w, height: size.height / w.h };
  const at = (pt: MapPointRecord) => ({
    x: ((pt.x / 100 - w.x) / w.w) * size.width,
    y: ((pt.y / 100 - w.y) / w.h) * size.height,
  });

  const legs = points.map((pt, i) => {
    const a = at(pt);
    const b = at(points[(i + 1) % points.length]);
    const back = i === points.length - 1;
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const len = Math.max(Math.hypot(dx, dy), 1);
    let arrow: string | null = null;
    if (len > 40 && !back) {
      const m = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
      const ux = dx / len;
      const uy = dy / len;
      arrow = [
        [m.x + ux * 6, m.y + uy * 6],
        [m.x - ux * 5 - uy * 5, m.y - uy * 5 + ux * 5],
        [m.x - ux * 5 + uy * 5, m.y - uy * 5 - ux * 5],
      ]
        .map(([x, y]) => `${x.toFixed(1)},${y.toFixed(1)}`)
        .join(" ");
    }
    return { a, b, back, arrow };
  });

  const ready = size.width > 0 && size.height > 0;
  return (
    <div class="maps-canvas" ref={ref}>
      {ready && (
        <div class="maps-frame" style={{ width: `${size.width}px`, height: `${size.height}px` }}>
          {p.picture && (
            // The whole map at the zoom asked, moved so the window shows.
            <img
              src={p.picture.src}
              alt=""
              draggable={false}
              style={{ width: `${mapSize.width}px`, height: `${mapSize.height}px`, left: `${-w.x * mapSize.width}px`, top: `${-w.y * mapSize.height}px` }}
            />
          )}
          {points.length > 0 && (
            // The way, node to node, with an arrow halfway along each leg;
            // the leg back to the start is dashed.
            <svg width={size.width} height={size.height} viewBox={`0 0 ${size.width} ${size.height}`} aria-hidden="true">
              {legs.map((l, i) => (
                <line key={`s${i}`} x1={l.a.x} y1={l.a.y} x2={l.b.x} y2={l.b.y} stroke="rgba(0,0,0,0.45)" stroke-width={5} stroke-linecap="round" />
              ))}
              {legs.map((l, i) => (
                <line key={`l${i}`} x1={l.a.x} y1={l.a.y} x2={l.b.x} y2={l.b.y} style={{ stroke: "var(--gold-bright)" }} stroke-width={2.5} stroke-linecap="round" stroke-dasharray={l.back ? "6 5" : undefined} />
              ))}
              {legs.map((l, i) => l.arrow && <polygon key={`a${i}`} points={l.arrow} style={{ fill: "var(--gold-bright)" }} />)}
            </svg>
          )}
          {points.map((pt, i) => {
            const c = at(pt);
            const on = p.selected === i;
            return (
              <button
                key={`${pt.id}-${i}`}
                class={`maps-node ${on ? "on" : ""}`}
                style={{ left: `${c.x}px`, top: `${c.y}px` }}
                title={`${i + 1}. ${pt.name}`}
                aria-label={`${i + 1}. ${pt.name}`}
                aria-pressed={on}
                onClick={() => p.pick(on ? null : i)}
              >
                <NodeBadge kind={pt.kind} number={i + 1} size={on ? 30 : 22} highlighted={on} />
                {i === 0 && <span class="maps-start">{Lc("route", "Partenza", "Start")}</span>}
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}
