// The Atlas: Azeroth, its two continents and every zone, with the game's
// own painted maps (drawn from the game installed on this PC, never
// shipped), what the game says of each zone (levels, flight points,
// dungeon entrances, through the addon), the places the characters used,
// the rank trainers of the path to 300, a few sentences of story written
// for the app, and where the character farms best (the world catalogue).
// As the Mac app's AtlasView.

import { useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import type { LucideIcon } from "lucide-preact";
import { Banknote, Bird, Book, ChevronLeft, DoorOpen, GraduationCap, Landmark, Leaf, Mail, Map as MapIcon, MapPinned, Search, ShoppingCart, Star } from "lucide-preact";
import { call } from "../bridge";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, store, useKept, useLoad, useStore } from "../store";
import { NoRows } from "../components/NoRows";
import { engine, type AtlasInstanceDto, type AtlasMapDto, type AtlasPin, type AtlasViewDto, type AtlasZoneDto } from "../generated/engine";
import { EmptyLine, HelpTip, Panel, Segmented, link } from "../components/ui";
import { MAP_RATIO, MapBanner, cachedMap, cachedThumb, chooseGameFolder, gameFolderText, gameMap, gameMapThumb, nodeColour, nodeSymbol, type MapPicture } from "./MapsCommon";
import { WhereToFarm } from "./World";
import "./Atlas.css";

export function AtlasPage() {
  const { app } = useStore();
  const hasGameRoot = !!app?.wow_folder;
  const atlas = useLoad(() => engine.atlas(), [], { keep: "atlas" });
  const [selected, setSelected] = useKept<number | null>("zone", null);
  /** Bumped as each drawn map arrives. */
  const [, setDrawn] = useState(0);
  const root = useRef<HTMLDivElement>(null);
  const homeScroll = useRef(0);

  // Every noted map, drawn once (the first time takes a while: the engine
  // draws them all and keeps them), kept small; the world in full.
  useEffect(() => {
    const a = atlas.data;
    if (!a || !hasGameRoot) return;
    let live = true;
    void (async () => {
      const world = a.world?.has_art ? a.world.map_id : null;
      if (world !== null && !cachedMap(world)) {
        const found = await gameMap(world);
        if (live && found.picture) setDrawn((n) => n + 1);
      }
      const ids: number[] = [];
      for (const c of a.continents) {
        if (c.map.has_art) ids.push(c.map.map_id);
        ids.push(...c.zones.filter((z) => z.has_art).map((z) => z.map_id));
      }
      ids.push(...a.others.filter((z) => z.has_art).map((z) => z.map_id));
      for (const id of ids) {
        if (!live) return;
        if (cachedThumb(id)) continue;
        const thumb = await gameMapThumb(id);
        if (live && thumb) setDrawn((n) => n + 1);
      }
    })();
    return () => {
      live = false;
    };
  }, [atlas.data, hasGameRoot]);

  const scroller = () => root.current?.closest(".content") as HTMLElement | null;
  const open = (id: number) => {
    const s = scroller();
    if (selected === null) homeScroll.current = s?.scrollTop ?? 0;
    setSelected(id);
  };
  // A zone opens at its top; the Atlas comes back where it was left.
  useLayoutEffect(() => {
    const s = scroller();
    if (s) s.scrollTop = selected === null ? homeScroll.current : 0;
  }, [selected]);

  return (
    <div ref={root}>
      {selected !== null ? (
        <ZoneDetail key={selected} id={selected} hasGameRoot={hasGameRoot} back={() => setSelected(null)} />
      ) : atlas.data ? (
        <Home atlas={atlas.data} hasGameRoot={hasGameRoot} open={open} />
      ) : (
        <NoRows of={atlas} sheet failed={L("Questa pagina non si è caricata.", "This page did not load.")}>
          {null}
        </NoRows>
      )}
    </div>
  );
}

// --------------------------------------------------------------------- home

/** The game's own names, in the app's language (the atlas data names the continents in English). */
function placeName(name: string): string {
  switch (name) {
    case "Eastern Kingdoms":
      return L("Regni Orientali", "Eastern Kingdoms");
    default:
      return name;
  }
}

const OTHERS = -1;

function Home(p: { atlas: AtlasViewDto; hasGameRoot: boolean; open: (id: number) => void }) {
  const a = p.atlas;
  const [query, setQuery] = useKept("query", "");
  const [part, setPart] = useKept<number>("part", 0);
  const q = query.trim().toLowerCase();
  const match = (name: string, more?: string | null) => !q || name.toLowerCase().includes(q) || placeName(name).toLowerCase().includes(q) || (!!more && more.toLowerCase().includes(q));
  const zonesOf = (list: AtlasMapDto[]) => list.filter((z) => match(z.name));
  const continents = a.continents.filter((c) => part === 0 || part === c.map.map_id).map((c) => ({ c, zones: zonesOf(c.zones) }));
  const others = part === 0 || part === OTHERS ? zonesOf(a.others) : [];
  const instances = a.instances.filter((i) => match(i.name, i.zone_name));
  const nothing = continents.every((x) => x.zones.length === 0) && others.length === 0 && (part !== 0 || a.instances.length === 0 || instances.length === 0);
  return (
    <div class="page atlas-home">
      <div class="atlas-head">
        <h1 class="brand atlas-title">{a.world ? a.world.name : L("Atlante", "Atlas")}</h1>
        {a.world?.story && <HelpTip>{a.world.story}</HelpTip>}
        <div class="grow" />
        <div class="atlas-search">
          <Search size={14} />
          <input type="text" placeholder={L("Cerca una zona", "Find a zone")} value={query} onInput={(e) => setQuery((e.target as HTMLInputElement).value)} />
        </div>
        <Segmented
          value={part}
          onChange={setPart}
          options={[
            { value: 0, label: L("Tutto", "All") },
            ...a.continents.map((c) => ({ value: c.map.map_id, label: placeName(c.map.name) })),
            ...(a.others.length > 0 ? [{ value: OTHERS, label: L("Campi di battaglia", "Battlegrounds") }] : []),
          ]}
        />
      </div>
      <Setup hasGameRoot={p.hasGameRoot} noted={a.noted} journal={a.instances.length > 0} />
      {!q && part === 0 && <WhereToFarm />}
      {q && nothing && <EmptyLine text={L("Nessuna zona con questo nome.", "No zone by that name.")} action={{ title: L("Mostra tutto", "Show all"), run: () => (setQuery(""), setPart(0)) }} />}
      {continents.map(({ c, zones }) =>
        zones.length > 0 ? <Section key={c.map.map_id} title={placeName(c.map.name)} story={c.map.story} zones={zones} banner={cachedThumb(c.map.map_id)} open={p.open} /> : null,
      )}
      {others.length > 0 && <Section title={L("Campi di battaglia e altro", "Battlegrounds and more")} story={null} zones={others} open={p.open} />}
      {part === 0 && (a.instances.length === 0 ? !q : instances.length > 0) && <Instances list={instances} open={p.open} />}
    </div>
  );
}

/** What it takes to see the game's own maps and the Guide's pictures: one bar, a button for each step not done. */
function Setup(p: { hasGameRoot: boolean; noted: number; journal: boolean }) {
  if (p.hasGameRoot && p.noted > 0 && p.journal) return null;
  const actions: { title: string; run: () => void }[] = [];
  if (!p.hasGameRoot) actions.push({ title: L("Scegli la cartella…", "Choose the folder…"), run: chooseGameFolder });
  if (!p.journal) actions.push({ title: L("Scarica le tavole", "Download the pictures"), run: downloadJournal });
  const maps = !p.hasGameRoot
    ? gameFolderText()
    : p.noted === 0
      ? L(
          "Entra in gioco una volta con l'addon aggiornato: annota da solo mappe, livelli, punti di volo e dungeon di ogni zona. Poi sincronizza.",
          "Log in once with the updated addon: it notes every zone's map, levels, flight points and dungeons by itself. Then sync.",
        )
      : null;
  return (
    <MapBanner
      icon={MapIcon}
      title={maps ? L("Le mappe dipinte del gioco, zona per zona", "The game's painted maps, zone by zone") : L("Le tavole ufficiali della Guida dell'avventuriero", "The Adventure Guide's official pictures")}
      text={maps ?? L("Immagini e descrizioni di dungeon e incursioni, dall'API ufficiale di Blizzard.", "Pictures and descriptions of dungeons and raids, from Blizzard's official API.")}
      actions={actions}
    />
  );
}

function copyright() {
  return (
    <div class="caption">
      {L("Immagini e descrizioni: © Blizzard Entertainment, dall'API ufficiale di Battle.net.", "Pictures and descriptions: © Blizzard Entertainment, from the official Battle.net API.")}
    </div>
  );
}

function downloadJournal() {
  if (!store.app?.has_credentials) {
    store.fail(L("Aggiungi le chiavi Battle.net nelle Impostazioni, poi riprova.", "Add the Battle.net keys in Settings, then try again."));
    return;
  }
  void act(() => call("app.refresh_journal"));
}

/** Blizzard's own dungeons and raids: their pictures and descriptions, from the game's Adventure Guide. */
function Instances(p: { list: AtlasInstanceDto[]; open: (id: number) => void }) {
  return (
    <section class="atlas-section">
      <h2 class="brand atlas-title">{L("Dungeon e incursioni", "Dungeons and raids")}</h2>
      {p.list.length === 0 ? (
        <div class="row atlas-journal-line">
          <Book size={16} style={{ color: "var(--gold)", flex: "none" }} aria-hidden="true" />
          <span class="muted">
            {L(
              "Immagini e descrizioni di ogni dungeon e incursione arrivano dall'API ufficiale di Blizzard, in italiano: servono le tue chiavi Battle.net (",
              "Every dungeon's and raid's picture and description come from Blizzard's official API: it takes your Battle.net keys (",
            )}
            <a {...link(() => store.openSettings("battlenet"))}>{L("Impostazioni", "Settings")}</a>).
          </span>
          <button class="btn link" onClick={downloadJournal}>
            {L("Scarica ora", "Download now")}
          </button>
        </div>
      ) : (
        <>
          <div class="atlas-grid cards" style={{ "--min": "260px" }}>
            {p.list.map((i) => (
              <InstanceCard key={i.id} instance={i} open={i.zone !== null ? () => p.open(i.zone!) : undefined} />
            ))}
          </div>
          {copyright()}
        </>
      )}
    </section>
  );
}

function Section(p: { title: string; story: string | null; zones: AtlasMapDto[]; banner?: MapPicture | null; open: (id: number) => void }) {
  return (
    <section class="atlas-section">
      <div class="atlas-section-head">
        {p.banner && <img class="atlas-section-banner" src={p.banner.src} alt="" draggable={false} />}
        <div class="row" style={{ gap: "6px", minWidth: 0 }}>
          <h2 class="brand atlas-title">{p.title}</h2>
          {p.story && <HelpTip>{p.story}</HelpTip>}
        </div>
      </div>
      <div class="atlas-grid cards" style={{ "--min": "230px" }}>
        {p.zones.map((z) => (
          <ZoneCard key={z.map_id} zone={z} image={cachedThumb(z.map_id)} open={() => p.open(z.map_id)} />
        ))}
      </div>
    </section>
  );
}

function levels(lo: number | null, hi: number | null): string | null {
  if (lo === null || hi === null) return null;
  return lo === hi ? `${lo}` : `${lo}–${hi}`;
}

function Count(p: { icon: LucideIcon; n: number; title: string }) {
  if (p.n <= 0) return null;
  const Icon = p.icon;
  return (
    <span class="atlas-count" title={p.title}>
      <Icon size={12} aria-hidden="true" />
      {p.n}
    </span>
  );
}

/** A zone's card: the game's own painting of the zone, or none at all. */
function ZoneCard(p: { zone: AtlasMapDto; image: MapPicture | null; open: () => void }) {
  const z = p.zone;
  const lv = levels(z.level_min, z.level_max);
  const counts = z.flights + z.entrances + z.places + z.nodes + z.instances > 0;
  return (
    <button class="card atlas-card" onClick={p.open}>
      {p.image && <img class="atlas-card-map" src={p.image.src} alt="" draggable={false} />}
      <div class="atlas-card-body">
        <div class="atlas-card-head">
          <span class="atlas-card-name">{z.name}</span>
          {lv && (
            <span class="atlas-level" title={L("Livelli", "Levels")}>
              {lv}
            </span>
          )}
        </div>
        {z.story && <div class="atlas-card-story">{z.story}</div>}
        {counts && (
          <div class="atlas-counts">
            <Count icon={Bird} n={z.flights} title={L("Punti di volo", "Flight points")} />
            <Count icon={DoorOpen} n={z.entrances} title={L("Dungeon", "Dungeons")} />
            <Count icon={MapPinned} n={z.places} title={L("Luoghi che hai usato", "Places you used")} />
            <Count icon={Leaf} n={z.nodes} title={L("Nodi di raccolta", "Gathering nodes")} />
            <Count icon={Book} n={z.instances} title={L("Dungeon e incursioni della Guida", "Dungeons and raids of the Guide")} />
          </div>
        )}
      </div>
    </button>
  );
}

// ------------------------------------------------------- dungeons and raids

/** Blizzard's picture of a dungeon or raid, from its image service. A
 *  picture the service does not have (some wings of a dungeon have none),
 *  or that cannot load, leaves no empty box behind. */
function OfficialPicture(p: { url: string | null; height: number; class?: string }) {
  const [state, setState] = useState<"loading" | "ready" | "failed">("loading");
  useEffect(() => setState("loading"), [p.url]);
  if (!p.url || !p.url.startsWith("https://render.worldofwarcraft.com/") || state === "failed") return null;
  return (
    <div class={`atlas-picture ${state} ${p.class ?? ""}`} style={{ height: `${p.height}px` }}>
      <img src={p.url} alt="" loading="lazy" draggable={false} onLoad={() => setState("ready")} onError={() => setState("failed")} />
    </div>
  );
}

function RaidChip() {
  return <span class="atlas-raid">{L("Incursione", "Raid")}</span>;
}

function InstanceCard(p: { instance: AtlasInstanceDto; open?: () => void }) {
  const i = p.instance;
  return (
    <button class={`card atlas-card ${p.open ? "" : "still"}`} onClick={p.open} disabled={!p.open}>
      <OfficialPicture url={i.tile} height={140} />
      <div class="atlas-card-body">
        <div class="atlas-card-head">
          <span class="atlas-card-name">{i.name}</span>
          {i.raid && <RaidChip />}
        </div>
        {(i.zone_name || i.min_level !== null) && (
          <div class="caption">
            {i.zone_name}
            {i.zone_name && i.min_level !== null ? " " : ""}
            {i.min_level !== null && Lf(`· dal livello {min_level}`, `· from level {min_level}`, { min_level: i.min_level })}
          </div>
        )}
        {i.description && <div class="atlas-card-story four">{i.description}</div>}
      </div>
    </button>
  );
}

function InstanceRow(p: { instance: AtlasInstanceDto }) {
  const i = p.instance;
  return (
    <div class="card atlas-instance-row">
      <OfficialPicture url={i.tile} height={120} class="side" />
      <div class="col grow" style={{ gap: "6px" }}>
        <div class="row wrap" style={{ gap: "8px", alignItems: "baseline" }}>
          <span class="atlas-instance-name">{i.name}</span>
          {i.raid && <RaidChip />}
          {i.min_level !== null && <span class="muted">{Lf(`dal livello {min_level}`, `from level {min_level}`, { min_level: i.min_level })}</span>}
        </div>
        {i.description && <div class="selectable">{i.description}</div>}
      </div>
    </div>
  );
}

// ------------------------------------------------------------------- pins

const PIN_ORDER = ["flight", "entrance", "rank", "trainer", "auction", "bank", "mail", "merchant"];

function pinTitle(kind: string): string {
  switch (kind) {
    case "flight":
      return L("Punti di volo", "Flight points");
    case "entrance":
      return L("Dungeon e incursioni", "Dungeons and raids");
    case "rank":
      return L("Istruttori di rango", "Rank trainers");
    case "trainer":
      return L("Istruttori", "Trainers");
    case "auction":
      return L("Case d'aste", "Auction houses");
    case "bank":
      return L("Banche", "Banks");
    case "mail":
      return L("Cassette della posta", "Mailboxes");
    case "merchant":
      return L("Mercanti", "Merchants");
    default:
      return kind;
  }
}

function pinSymbol(kind: string): LucideIcon {
  switch (kind) {
    case "flight":
      return Bird;
    case "entrance":
      return DoorOpen;
    case "rank":
      return Star;
    case "trainer":
      return GraduationCap;
    case "auction":
      return Landmark;
    case "bank":
      return Banknote;
    case "mail":
      return Mail;
    default:
      return ShoppingCart;
  }
}

function pinColour(kind: string): string {
  switch (kind) {
    case "flight":
      return "#4A9BD9";
    case "entrance":
      return "#B04A4A";
    case "rank":
      return "var(--gold)";
    case "auction":
      return "#8A6FC9";
    default:
      return "#6F8F7A";
  }
}

/** A line under a pin's name: whom a flight point serves, what a rank
 *  trainer teaches, which house an auction house is. */
function pinDetail(p: AtlasPin): string | null {
  switch (p.kind) {
    case "flight":
      if (p.detail === "alliance") return L("Alleanza", "Alliance");
      if (p.detail === "horde") return L("Orda", "Horde");
      return null;
    case "rank": {
      const parts = p.detail.split(" ").filter((s) => s.length > 0);
      if (parts.length < 2) return null;
      const faction = parts.length > 2 ? parts[2] : "";
      const who = faction === "alliance" ? L(" · Alleanza", " · Alliance") : faction === "horde" ? L(" · Orda", " · Horde") : "";
      return `${Fmt.profession(parts[0])} · ${Fmt.rank(parts[1])}${who}`;
    }
    case "auction":
      return p.detail === "neutral" ? L("Blackwater, per entrambe le fazioni", "Blackwater, for both factions") : null;
    default:
      return null;
  }
}

function PinIcon(p: { kind: string; size?: number }) {
  const size = p.size ?? 18;
  const Icon = pinSymbol(p.kind);
  return (
    <span class="atlas-pin" style={{ width: `${size + 6}px`, height: `${size + 6}px` }} aria-hidden="true">
      <span style={{ width: `${size + 2}px`, height: `${size + 2}px`, background: pinColour(p.kind) }}>
        <Icon size={Math.round(size * 0.62)} strokeWidth={2.6} fill={p.kind === "rank" ? "currentColor" : "none"} />
      </span>
    </span>
  );
}

/** The zone's map with its pins, in the map's own proportions. */
function PinnedMap(p: { image: MapPicture | null; pins: AtlasPin[] }) {
  const ratio = p.image && p.image.height > 0 ? p.image.width / p.image.height : MAP_RATIO;
  return (
    <div class="atlas-pinned" style={{ aspectRatio: `${ratio}` }}>
      {/* The pins on a plain field until the game's own map is drawn. */}
      {p.image && <img src={p.image.src} alt="" draggable={false} />}
      {p.pins.map((pin, i) => (
        <span key={i} class="atlas-pinned-pin" style={{ left: `${pin.x}%`, top: `${pin.y}%` }} title={pin.name || pinTitle(pin.kind)}>
          <PinIcon kind={pin.kind} size={16} />
        </span>
      ))}
    </div>
  );
}

// -------------------------------------------------------------- a zone in full

function ZoneDetail(p: { id: number; hasGameRoot: boolean; back: () => void }) {
  const loaded = useLoad(() => engine.atlasZone(p.id), [p.id]);
  const z = loaded.data && loaded.data.map.map_id === p.id ? loaded.data : null;
  const hasArt = !!z?.map.has_art;
  const [image, setImage] = useState<MapPicture | null>(() => cachedMap(p.id));

  useEffect(() => {
    if (!p.hasGameRoot || !hasArt) return;
    const have = cachedMap(p.id);
    if (have) {
      setImage(have);
      return;
    }
    let live = true;
    void gameMap(p.id).then((found) => live && found.picture && setImage(found.picture));
    return () => {
      live = false;
    };
  }, [p.id, p.hasGameRoot, hasArt]);

  return (
    <div class="page atlas-detail">
      <div>
        <button class="btn link atlas-back" onClick={p.back}>
          <ChevronLeft size={15} />
          {L("Atlante", "Atlas")}
        </button>
      </div>
      {z ? (
        <>
          <Header zone={z} />
          <div class="atlas-detail-top">
            <div class="card atlas-detail-map">
              <PinnedMap image={image} pins={z.pins} />
            </div>
            <div class="atlas-detail-side">
              {z.map.story && (
                <Panel title={L("Storia", "Story")}>
                  <div class="selectable atlas-story-body">{z.map.story}</div>
                </Panel>
              )}
              <Facts zone={z} />
            </div>
          </div>
          {z.instances.length > 0 && (
            <section class="atlas-section" style={{ gap: "10px" }}>
              <h2 class="brand atlas-title small">{L("Dungeon e incursioni", "Dungeons and raids")}</h2>
              {z.instances.map((i) => (
                <InstanceRow key={i.id} instance={i} />
              ))}
              {copyright()}
            </section>
          )}
          {!image && z.map.has_art && !p.hasGameRoot && (
            <div>
              <button class="btn primary" onClick={chooseGameFolder}>
                {L("Mostra la mappa vera: scegli la cartella _forever_ del gioco…", "Show the real map: choose the game's _forever_ folder…")}
              </button>
            </div>
          )}
          <Lists zone={z} />
        </>
      ) : (
        <NoRows of={loaded} sheet failed={L("Questa pagina non si è caricata.", "This page did not load.")}>
          {null}
        </NoRows>
      )}
    </div>
  );
}

function Header(p: { zone: AtlasZoneDto }) {
  const z = p.zone;
  const lo = z.map.level_min;
  const hi = z.map.level_max;
  return (
    <div class="atlas-detail-head">
      <h1 class="brand">{z.map.name}</h1>
      {z.parent_name && <span class="atlas-parent">{placeName(z.parent_name)}</span>}
      <div class="grow" />
      {lo !== null && hi !== null && <span class="atlas-level big">{Lf(`Livelli {lo}–{hi}`, `Levels {lo}–{hi}`, { lo, hi })}</span>}
    </div>
  );
}

function Facts(p: { zone: AtlasZoneDto }) {
  const pins = p.zone.pins;
  return (
    <Panel title={L("Sulla mappa", "On the map")}>
      {PIN_ORDER.map((kind) => {
        const n = pins.filter((x) => x.kind === kind).length;
        if (n === 0) return null;
        return (
          <div key={kind} class="atlas-fact">
            <PinIcon kind={kind} size={18} />
            <span class="grow">{pinTitle(kind)}</span>
            <span class="num muted">{n}</span>
          </div>
        );
      })}
      {pins.length === 0 && (
        <div class="muted">
          {L(
            "Niente ancora: l'addon annota punti di volo e dungeon all'accesso, e i luoghi quando ne apri la finestra.",
            "Nothing yet: the addon notes flight points and dungeons at login, and places when you open their window.",
          )}
        </div>
      )}
    </Panel>
  );
}

function Lists(p: { zone: AtlasZoneDto }) {
  const z = p.zone;
  const panels = PIN_ORDER.map((kind) => ({ kind, pins: z.pins.filter((x) => x.kind === kind) })).filter((g) => g.pins.length > 0);
  if (panels.length === 0 && z.nodes.length === 0) return null;
  return (
    <div class="atlas-grid" style={{ "--min": "300px" }}>
      {panels.map((g) => (
        <Panel key={g.kind} title={pinTitle(g.kind)}>
          <div class="atlas-list">
            {g.pins.map((pin, i) => {
              const detail = pinDetail(pin);
              return (
                <div key={i} class="atlas-list-row">
                  <PinIcon kind={g.kind} size={16} />
                  <div class="grow col" style={{ gap: "1px" }}>
                    <span>{pin.name || pinTitle(g.kind)}</span>
                    {detail && <span class="caption">{detail}</span>}
                  </div>
                  <span class="caption num">
                    {pin.x.toFixed(1)}, {pin.y.toFixed(1)}
                  </span>
                </div>
              );
            })}
          </div>
        </Panel>
      ))}
      {z.nodes.length > 0 && (
        <Panel title={L("Nodi di raccolta", "Gathering nodes")}>
          <div class="atlas-list">
            {z.nodes.map((n, i) => {
              const Icon = nodeSymbol(n.kind);
              return (
                <div key={i} class="atlas-list-row">
                  <Icon size={15} style={{ color: nodeColour(n.kind), flex: "none" }} aria-hidden="true" />
                  <span class="grow">{n.name}</span>
                  <span class="num muted">{n.count}</span>
                </div>
              );
            })}
          </div>
        </Panel>
      )}
    </div>
  );
}
