// What the Maps and Atlas pages share: the game's own maps (drawn by the
// app from the game installed, `app.game_map`, kept in memory per map id),
// the gathering nodes' colours and symbols, and the banner that says how
// to see the real maps.

import type { ComponentChildren, RefObject } from "preact";
import { useEffect, useState } from "preact/hooks";
import type { LucideIcon } from "lucide-preact";
import { Fish, Leaf, MapPin, Mountain } from "lucide-preact";
import { call } from "../bridge";
import { L } from "../i18n";
import { act } from "../store";
import "./Maps.css";

/** A map drawn from the game: a `data:` image and its size in pixels. */
export interface MapPicture {
  src: string;
  width: number;
  height: number;
}

export interface FoundMap {
  picture: MapPicture | null;
  /** Why there is no map, in words (null: no game folder, or no map id). */
  note: string | null;
}

/** A zone's map is about 3:2 (1002 × 668); without one, the same shape. */
export const MAP_RATIO = 1002 / 668;

const full = new Map<number, MapPicture>();
const small = new Map<number, MapPicture>();
const asking = new Map<number, Promise<FoundMap>>();

function measure(src: string): Promise<MapPicture | null> {
  return new Promise((resolve) => {
    const img = new Image();
    img.onload = () => resolve(img.naturalWidth > 0 && img.naturalHeight > 0 ? { src, width: img.naturalWidth, height: img.naturalHeight } : null);
    img.onerror = () => resolve(null);
    img.src = src;
  });
}

/** One question to the app per map at a time; failures become the note, as on the Mac. */
function ask(mapId: number): Promise<FoundMap> {
  const already = asking.get(mapId);
  if (already) return already;
  const p = call<{ image: string | null; note: string | null }>("app.game_map", { map_id: mapId })
    .then(async (a): Promise<FoundMap> => {
      if (!a.image) return { picture: null, note: a.note };
      const picture = await measure(a.image);
      return { picture, note: picture ? null : a.note };
    })
    .catch((e: Error): FoundMap => ({ picture: null, note: e.message }))
    .finally(() => asking.delete(mapId));
  asking.set(mapId, p);
  return p;
}

/** The full map, already drawn in this session. */
export function cachedMap(mapId: number): MapPicture | null {
  return full.get(mapId) ?? null;
}

/** A zone's real map, in full; kept once found. */
export async function gameMap(mapId: number): Promise<FoundMap> {
  const have = full.get(mapId);
  if (have) return { picture: have, note: null };
  const found = await ask(mapId);
  if (found.picture) full.set(mapId, found.picture);
  return found;
}

/** A small copy for cards, already made in this session. */
export function cachedThumb(mapId: number): MapPicture | null {
  return small.get(mapId) ?? full.get(mapId) ?? null;
}

/** A copy at most `width` pixels wide, for cards (a full map is large). */
async function scaled(p: MapPicture, width: number): Promise<MapPicture> {
  if (p.width <= width) return p;
  try {
    const img = new Image();
    img.src = p.src;
    await img.decode();
    const height = Math.round((p.height * width) / p.width);
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext("2d");
    if (!ctx) return p;
    ctx.imageSmoothingQuality = "high";
    ctx.drawImage(img, 0, 0, width, height);
    return { src: canvas.toDataURL("image/webp", 0.86), width, height };
  } catch {
    return p;
  }
}

/** A zone's map for its card: drawn, made small, kept (the full one is not kept). */
export async function gameMapThumb(mapId: number, width = 640): Promise<MapPicture | null> {
  const have = cachedThumb(mapId);
  if (have) return have;
  const found = await ask(mapId);
  if (!found.picture) return null;
  const thumb = await scaled(found.picture, width);
  small.set(mapId, thumb);
  return thumb;
}

/** The game folder (`_forever_`): the maps are read from the World of Warcraft folder holding it. */
export function chooseGameFolder() {
  void act(() => call<boolean>("app.choose_game_folder"));
}

/** The size of an element, kept up to date. */
export function useSize(ref: RefObject<HTMLElement>): { width: number; height: number } {
  const [size, setSize] = useState({ width: 0, height: 0 });
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const read = () => {
      const r = el.getBoundingClientRect();
      setSize((s) => (Math.abs(s.width - r.width) < 0.5 && Math.abs(s.height - r.height) < 0.5 ? s : { width: r.width, height: r.height }));
    };
    read();
    const ro = new ResizeObserver(read);
    ro.observe(el);
    return () => ro.disconnect();
  }, [ref.current]);
  return size;
}

// ------------------------------------------------------------------ nodes

/** What a node is, as a colour and a symbol. */
export function nodeColour(kind: string): string {
  switch (kind) {
    case "herb":
      return "#3FAE5A";
    case "ore":
      return "#C98A3B";
    case "fish":
      return "#3D8FD6";
    default:
      return "var(--gold)";
  }
}

export function nodeSymbol(kind: string): LucideIcon {
  switch (kind) {
    case "herb":
      return Leaf;
    case "ore":
      return Mountain;
    case "fish":
      return Fish;
    default:
      return MapPin;
  }
}

/** A numbered disc in the node's colour. */
export function NodeBadge(p: { kind: string; number: number; size?: number; highlighted?: boolean }) {
  const size = p.size ?? 24;
  return (
    <span
      class={`node-badge ${p.highlighted ? "on" : ""}`}
      style={{ width: `${size + 4}px`, height: `${size + 4}px`, "--node": nodeColour(p.kind), fontSize: `${Math.round(size * 0.48)}px` }}
      aria-hidden="true"
    >
      {/* (Dark digits: white on the green is 2.8:1. The gold is itself dark in light.) */}
      <span class="disc" style={{ width: `${size}px`, height: `${size}px`, color: nodeColour(p.kind).startsWith("var") ? "var(--surface)" : undefined }}>
        {p.number}
      </span>
    </span>
  );
}

// ----------------------------------------------------------------- banner

/**
 * An invitation above a map: how to see the game's own maps, or why one is
 * missing. Its buttons are plain: the page's one primary is its own action.
 */
export function MapBanner(p: { icon: LucideIcon; tint?: string; title: string; text: ComponentChildren; actions?: { title: string; run: () => void }[] }) {
  const Icon = p.icon;
  return (
    <div class="map-banner">
      <Icon size={26} style={{ color: p.tint ?? "var(--gold)" }} class="map-banner-icon" />
      <div class="grow col" style={{ gap: "4px" }}>
        <div class="map-banner-title">{p.title}</div>
        <div class="map-banner-text">{p.text}</div>
      </div>
      {p.actions?.map((a) => (
        <button key={a.title} class="btn maps-big" onClick={a.run}>
          {a.title}
        </button>
      ))}
    </div>
  );
}

/** The game folder's invitation, as the Mac says it for its World of Warcraft folder. */
export function gameFolderText(): string {
  return L(
    "Scegli una volta la cartella _forever_ del gioco: l'app legge le mappe dalla cartella World of Warcraft che la contiene, senza cambiare nulla.",
    "Choose the game's _forever_ folder once: the app reads the maps from the World of Warcraft folder holding it and changes nothing.",
  );
}
