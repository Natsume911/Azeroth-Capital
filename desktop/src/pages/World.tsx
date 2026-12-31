// The world catalogue in the window: where an item is found (the item's
// page) and where a character farms best (the Atlas). The data is Efficient
// Games' EG Link data set (CC BY 4.0), merged by the engine across the
// game's builds; every place it shows carries the credit line. The way to
// take a place into the game is the one the Maps page already has: a `/way`
// command for TomTom, copied to paste in the game's chat. As the Mac app's
// WorldViews.swift.

import { Copy, Fish, Leaf, Pickaxe, Skull, Sword } from "lucide-preact";
import type { LucideIcon } from "lucide-preact";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, store, useKept, useLoad } from "../store";
import { engine, type FarmIndexDto, type FarmSessionDto, type FarmSpotDto, type WorldDropDto, type WorldMerchantDto, type WorldPlaceDto, type WorldRecipeDto } from "../generated/engine";
import { Chip, Coins, Disclosure, EmptyLine, HelpTip, Panel, Select, Spinner } from "../components/ui";
import { gameAction } from "./Connect";

/** Text to the clipboard; the older way when the web view refuses the new one. */
async function copyText(text: string) {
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
  store.notice(L("Comando /way copiato: incollalo nella chat di gioco, con TomTom.", "/way command copied: paste it in the game chat, with TomTom."));
}

/** A name on one line, cut short when the panel is narrow (whole on hover). */
const NAME = { fontWeight: 500, minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" } as const;

/** «Duskwood 73.7, 48.8», or nothing when the spot is not known. */
export function placeText(p: WorldPlaceDto): string {
  if (p.zone && p.x !== null && p.y !== null) return `${p.zone} ${Fmt.number(p.x, 1)}, ${Fmt.number(p.y, 1)}`;
  return p.zone ?? "";
}

/** The place in words and, when the spot is known, the button that copies its `/way` command. */
function Place(p: { place: WorldPlaceDto }) {
  const text = placeText(p.place);
  if (!text) return <span class="muted">{L("posizione non nota", "place not known")}</span>;
  const way = p.place.waypoint;
  return (
    <span class="row" style={{ gap: "4px" }}>
      <span class="muted">{text}</span>
      {way && (
        <button class="btn icon small" title={L("Copia il comando /way per TomTom", "Copy the /way command for TomTom")} onClick={() => void copyText(way)}>
          <Copy size={13} />
        </button>
      )}
    </span>
  );
}

function sideName(side: string | null): string | null {
  if (side === "alliance") return L("Alleanza", "Alliance");
  if (side === "horde") return L("Orda", "Horde");
  return null;
}

function levels(lo: number | null, hi: number | null): string | null {
  if (lo === null && hi === null) return null;
  if (lo === null || hi === null || lo === hi) return Lf("livello {hi}", "level {hi}", { hi: String(hi ?? lo) });
  return Lf("livelli {lo}–{hi}", "levels {lo}–{hi}", { lo, hi });
}

function kindIcon(kind: string): LucideIcon {
  switch (kind) {
    case "herbalism":
      return Leaf;
    case "mining":
      return Pickaxe;
    case "fishing":
      return Fish;
    case "creature":
    case "skinning":
    case "pickpocket":
      return Skull;
    default:
      return Sword;
  }
}

function kindName(kind: string): string {
  switch (kind) {
    case "creature":
      return L("creatura", "creature");
    case "skinning":
      return L("scuoiatura", "skinning");
    case "mining":
      return L("estrazione", "mining");
    case "herbalism":
      return L("erbalismo", "herbalism");
    case "pickpocket":
      return L("borseggio", "pick pocket");
    case "fishing":
      return L("pesca", "fishing");
    case "container":
      return L("contenitore", "container");
    default:
      return L("oggetto", "object");
  }
}

/** The data set's credit, under every list it fills. */
function Credit(p: { text: string; build?: string | null; at?: string | null }) {
  const when = [p.build ? Lf("build {build}", "build {build}", { build: p.build }) : null, p.at ? Lf("dati fino al {at}", "data up to {at}", { at: p.at }) : null].filter(Boolean).join(" · ");
  return (
    <div class="caption muted" style={{ marginTop: "8px" }}>
      {p.text}
      {when ? ` · ${when}` : ""}
    </div>
  );
}

// ------------------------------------------------------------ the item page

/** «Dove si trova»: merchants, drops and recipes of the item. */
export function WhereToFind(p: { itemId: number }) {
  const where = useLoad(() => engine.whereToFind(market(), p.itemId), [p.itemId], { quiet: true });
  const w = where.data;
  if (!w) return null;
  const empty = w.merchants.length === 0 && w.drops.length === 0 && w.recipes.length === 0;
  return (
    <Panel
      title={L("Dove si trova", "Where to find it")}
      help={L(
        "Mercanti, creature, nodi e pesca del catalogo del mondo (quel che i giocatori hanno registrato) e i mercanti che hai visto tu: il tuo prezzo vale sul loro. Una probabilità è in percentuale solo quando i conti bastano; altrimenti dice quante volte è caduto.",
        "Merchants, creatures, nodes and fishing of the world catalogue (what players recorded) and the merchants you saw: your price wins over theirs. A chance is a percentage only when the counts are enough; otherwise it says how often it dropped.",
      )}
    >
      {empty ? (
        <EmptyLine text={w.empty_note ?? L("Nessun luogo noto per questo oggetto.", "No place known for this item.")} />
      ) : (
        <div class="col" style={{ gap: "12px" }}>
          {w.merchants.length > 0 && <Merchants list={w.merchants} />}
          {w.drops.length > 0 && <Drops list={w.drops} />}
          {w.recipes.length > 0 && <Recipes list={w.recipes} />}
        </div>
      )}
      {w.has_catalogue && <Credit text={w.credit} build={w.build} at={w.at} />}
    </Panel>
  );
}

function MerchantRow(p: { m: WorldMerchantDto }) {
  const m = p.m;
  const side = sideName(m.side);
  return (
    <div class="col" style={{ gap: "2px" }}>
      <div class="row" style={{ gap: "6px" }}>
        <span style={NAME} title={m.name}>{m.name}</span>
        <div class="grow" />
        <span class="num" style={{ whiteSpace: "nowrap" }} title={m.stack > 1 ? Lf("{stack} per acquisto a ", "{stack} a purchase at ", { stack: m.stack }) + Fmt.coins(m.price) : undefined}>
          <Coins copper={m.unit_price} />
          <span class="caption muted">{L(" l'uno", " each")}</span>
        </span>
      </div>
      <div class="row caption" style={{ gap: "6px", flexWrap: "wrap" }}>
        {side && <span class="muted">{side}</span>}
        <Chip text={m.origin === "visited" ? L("visto da te", "seen by you") : L("dal catalogo", "from the catalogue")} color={m.origin === "visited" ? "var(--profit)" : "var(--secondary)"} />
        {m.stock !== null && <Chip text={Lf("limitato: {stock}", "limited: {stock}", { stock: m.stock })} />}
        <Place place={m.place} />
        {m.standing && <span class="muted">· {Lf("prezzo con reputazione {standing}", "{standing} price", { standing: m.standing })}</span>}
        {m.older_build && <span class="muted">· {L("visto in una build precedente: il prezzo può essere cambiato", "seen in an earlier build: the price may have changed")}</span>}
      </div>
    </div>
  );
}

function Merchants(p: { list: WorldMerchantDto[] }) {
  return (
    <div class="col" style={{ gap: "8px" }}>
      <div class="caption" style={{ fontWeight: 600 }}>
        {L("Mercanti", "Merchants")}
      </div>
      {p.list.map((m) => (
        <MerchantRow key={`${m.npc_id}-${m.origin}`} m={m} />
      ))}
    </div>
  );
}

function DropRow(p: { d: WorldDropDto }) {
  const d = p.d;
  const Icon = kindIcon(d.kind);
  const lv = levels(d.level_min, d.level_max);
  return (
    <div class="col" style={{ gap: "2px" }}>
      <div class="row" style={{ gap: "6px" }}>
        <Icon size={14} style={{ color: "var(--gold)", flex: "none" }} aria-hidden="true" />
        <span style={NAME} title={d.name}>{d.name}</span>
        <div class="grow" />
        <span class="num" style={{ whiteSpace: "nowrap" }} title={Lf("{drops} volte su {windows} bottini", "{drops} times in {windows} loot windows", { drops: d.drops, windows: d.windows })}>
          {d.chance_text}
        </span>
      </div>
      <div class="row caption" style={{ gap: "6px", flexWrap: "wrap", paddingLeft: "20px" }}>
        <span class="muted">{kindName(d.kind)}</span>
        {d.elite && <Chip text={L("élite o raro", "elite or rare")} color="var(--loss)" />}
        {d.quest && <Chip text={L("solo con la missione", "only on the quest")} color="var(--secondary)" />}
        <Place place={d.place} />
        {lv && <span class="muted">· {lv}</span>}
      </div>
    </div>
  );
}

function Drops(p: { list: WorldDropDto[] }) {
  return (
    <div class="col" style={{ gap: "8px" }}>
      <div class="caption" style={{ fontWeight: 600 }}>
        {L("Lo lasciano cadere", "Dropped by")}
      </div>
      {p.list.map((d) => (
        <DropRow key={d.key} d={d} />
      ))}
    </div>
  );
}

function Recipes(p: { list: WorldRecipeDto[] }) {
  return (
    <div class="col" style={{ gap: "8px" }}>
      <div class="caption" style={{ fontWeight: 600 }}>
        {L("Dove si impara la ricetta", "Where the recipe is learned")}
      </div>
      {p.list.map((r) => (
        <div key={r.spell_id} class="col" style={{ gap: "2px" }}>
          <div class="row" style={{ gap: "6px" }}>
            <span style={{ fontWeight: 500 }}>{r.name}</span>
            <span class="caption muted">
              {r.profession}
              {r.skill !== null ? ` ${r.skill}` : ""}
            </span>
          </div>
          {r.trainers.map((t) => (
            <div key={`t-${t.npc_id}`} class="row caption" style={{ gap: "6px" }}>
              <span>{Lf("Si impara da {name}", "Taught by {name}", { name: t.name })}</span>
              {t.cost !== null && (
                <span class="num">
                  <Coins copper={t.cost} />
                </span>
              )}
              <Place place={t.place} />
            </div>
          ))}
          {r.recipe_item_name &&
            r.sold_by.map((m) => (
              <div key={`m-${m.npc_id}`} class="row caption" style={{ gap: "6px" }}>
                <span>{Lf("{recipe_item_name} da {name}", "{recipe_item_name} from {name}", { recipe_item_name: String(r.recipe_item_name), name: m.name })}</span>
                <span class="num">
                  <Coins copper={m.unit_price} />
                </span>
                <Place place={m.place} />
              </div>
            ))}
          {r.trainers.length === 0 && r.sold_by.length === 0 && (
            <div class="caption muted">{r.recipe_item_name ? Lf("Si impara da {recipe_item_name}: nessun mercante noto la vende.", "Learned from {recipe_item_name}: no merchant known sells it.", { recipe_item_name: r.recipe_item_name }) : L("Nessun istruttore noto la insegna.", "No trainer known teaches it.")}</div>
          )}
        </div>
      ))}
    </div>
  );
}

// ---------------------------------------------------------------- the Atlas

function FarmRow(p: { s: FarmSpotDto; open: boolean; toggle: () => void }) {
  const s = p.s;
  const Icon = kindIcon(s.kind);
  const lv = levels(s.level_min, s.level_max);
  const unit = s.kind === "herbalism" || s.kind === "mining" ? L("a nodo", "a node") : s.kind === "fishing" ? L("a pescata", "a catch") : L("a uccisione", "a kill");
  // Gold an hour first, with where it comes from; without it, what a kill
  // is worth.
  const rate = Fmt.farmRate(s);
  return (
    <div class="col" style={{ gap: "3px", padding: "6px 0", borderTop: "1px solid var(--hairline)" }}>
      <div class="row" style={{ gap: "6px" }}>
        <Icon size={15} style={{ color: "var(--gold)", flex: "none" }} aria-hidden="true" />
        <span style={NAME} title={s.name}>{s.name}</span>
        {lv && <span class="caption muted" style={{ whiteSpace: "nowrap" }}>{lv}</span>}
        {s.skinning && <Chip text={L("con la scuoiatura", "with skinning")} />}
        {s.skill_note && <Chip text={s.skill_note} color="var(--secondary)" />}
        {s.rough && <Chip text={L("stima grezza", "rough")} color="var(--caution)" title={L("Conta molto su oggetti visti poche volte.", "Much of it from items seen only a few times.")} />}
        {s.ratio !== null && (
          <Chip
            text={Lf("bottino reale {ratio} dell'atteso", "loot {ratio} of the expected", { ratio: Fmt.ratio(s.ratio) })}
            color="var(--secondary)"
            title={L("Quanto ha reso il bottino delle tue sessioni qui rispetto a quanto il catalogo si aspettava dalle stesse uccisioni, agli stessi prezzi.", "What the loot of your sessions here made against what the catalogue expected of the same kills, at the same prices.")}
          />
        )}
        <div class="grow" />
        {rate ? (
          <>
            {rate.about && <span class="caption muted">{L("circa", "about")}</span>}
            <span class="num" style={{ fontWeight: 600 }}>
              <Coins copper={rate.hour} />
            </span>
            <span class="caption muted">{L("l'ora", "an hour")}</span>
          </>
        ) : (
          <>
            <span class="num" style={{ fontWeight: 600 }}>
              <Coins copper={s.per_kill} />
            </span>
            <span class="caption muted">{unit}</span>
          </>
        )}
      </div>
      <div class="row caption" style={{ gap: "6px" }}>
        <Place place={s.place} />
        {rate ? (
          <span class="muted" title={s.pace_words}>
            · {rate.words} · {Fmt.coins(s.per_kill)} {unit}
          </span>
        ) : (
          <span class="muted">
            · {L("ritmo non misurato", "pace not measured")} · {Lf("su {windows} bottini", "from {windows} loot windows", { windows: s.windows })}
          </span>
        )}
        <div class="grow" />
        <Disclosure inline title={p.open ? L("Meno", "Less") : L("Dettagli", "Details")} open={p.open} onToggle={p.toggle} />
      </div>
      {p.open && (
        <div class="col caption" style={{ gap: "2px", paddingLeft: "21px" }}>
          {rate && <span>{s.pace_words}</span>}
          <span>{s.words}</span>
          {s.top.map((t) => (
            <span key={t.item_id} class="muted">
              {Fmt.number(t.units, 2)} × {t.name}
              {t.unit_value !== null ? ` · ${Fmt.coins(t.unit_value)} ${L("l'uno", "each")}` : ` · ${L("senza prezzo", "no price")}`}
            </span>
          ))}
          {s.coins > 0 && <span class="muted">{Lf("monete: {coins} {world_text}", "coins: {coins} {world_text}", { coins: Fmt.coins(s.coins), world_text: unit })}</span>}
        </div>
      )}
    </div>
  );
}

/** One session of «Le tue sessioni»: zone, day, minutes, what it did, gold an hour, against the catalogue. */
function SessionRow(p: { s: FarmSessionDto }) {
  const s = p.s;
  const did = [
    s.kills > 0 ? Lf("{kills} uccisioni", "{kills} kills", { kills: s.kills }) : null,
    s.gatherings > 0 ? Lf("{gatherings} raccolte", "{gatherings} gatherings", { gatherings: s.gatherings }) : null,
    s.casts > 0 ? Lf("{casts} pescate", "{casts} catches", { casts: s.casts }) : null,
  ].filter(Boolean);
  const tip = [
    s.day_prices
      ? Lf("Bottino {loot} ai prezzi di quel giorno", "Loot {loot} at that day's prices", { loot: Fmt.coins(s.loot_value) })
      : Lf("Bottino {loot} ai prezzi di oggi", "Loot {loot} at today's prices", { loot: Fmt.coins(s.loot_value) }),
    s.repairs !== null ? Lf("riparazioni {repairs} (tolte dall'oro all'ora)", "repairs {repairs} (taken off gold an hour)", { repairs: Fmt.coins(s.repairs) }) : null,
    s.xp > 0 ? Lf("{xp} PE", "{xp} XP", { xp: Fmt.int(s.xp) }) : null,
  ].filter(Boolean).join(" · ");
  return (
    <div class="row caption" style={{ gap: "6px", padding: "3px 0", borderTop: "1px solid var(--hairline)" }} title={tip}>
      <span style={NAME}>{s.zone}</span>
      <span class="muted" style={{ whiteSpace: "nowrap" }}>{Fmt.day(s.started_at)}</span>
      <span class="muted" style={{ whiteSpace: "nowrap" }}>{s.minutes} min</span>
      {did.length > 0 && <span class="muted" style={{ whiteSpace: "nowrap" }}>{did.join(", ")}</span>}
      {s.origin === "yield" && <Chip text={L("da Yield", "from Yield")} color="var(--secondary)" />}
      <div class="grow" />
      {s.ratio !== null && <span class="muted" style={{ whiteSpace: "nowrap" }}>{Lf("reale/atteso {ratio}", "actual/expected {ratio}", { ratio: Fmt.ratio(s.ratio) })}</span>}
      <span class="num" style={{ fontWeight: 600, whiteSpace: "nowrap" }}>{s.per_hour !== null ? <Coins copper={s.per_hour} /> : "—"}</span>
      <span class="muted">{L("l'ora", "an hour")}</span>
    </div>
  );
}

/** «Dove farmare»: the places that pay the most a kill for the character, at this house's prices. */
export function WhereToFarm() {
  const [characterId, setCharacterId] = useKept<string | null>("character", null);
  const characters = useLoad(() => engine.characters(), [], { quiet: true, account: true });
  const farm = useLoad<FarmIndexDto>(() => engine.farmIndex(market(), characterId), [characterId], { quiet: true, keep: `farm_index|${characterId}` });
  const [open, setOpen] = useKept<string | null>("open", null);
  const f = farm.data;
  const list = (characters.data ?? []).filter((c) => !c.id.startsWith("bnet-"));
  const options = [{ value: "", label: L("Ultimo giocato", "Played last") }, ...list.map((c) => ({ value: c.id, label: c.name }))];
  return (
    <Panel
      title={L("Dove farmare", "Where to farm")}
      help={f ? f.rules : undefined}
      trailing={list.length > 1 ? <Select value={characterId ?? ""} options={options} onChange={(v) => setCharacterId(v === "" ? null : v)} width={190} title={L("Personaggio", "Character")} /> : undefined}
    >
      {!f ? (
        <div class="empty" style={{ minHeight: "60px" }}>
          {farm.loading && <Spinner />}
        </div>
      ) : (
        <>
          {/* Without a character nothing was worked out: its line says so, not the prices or the pace. */}
          {f.character && (
            <div class="caption muted" style={{ marginBottom: "6px" }}>
              {f.spots.length > 0 && f.spots.every((s) => Fmt.farmRate(s))
                ? Lf("{who}: oro all'ora ai prezzi di questa casa d'aste; ogni riga dice da dove viene", "{who}: gold an hour at this auction house's prices; each row says where it comes from", { who: characterLevel(f.character, f.level) })
                : f.measured > 0
                  ? Lf(
                      "{who}: oro all'ora dal tuo ritmo dove l'hai misurato, altrove valore a uccisione, ai prezzi di questa casa d'aste",
                      "{who}: gold an hour from your pace where you measured it, elsewhere worth a kill, at this auction house's prices",
                      { who: characterLevel(f.character, f.level) },
                    )
                  : Lf("{who}: valore a uccisione ai prezzi di questa casa d'aste · {pace}", "{who}: worth a kill at this auction house's prices · {pace}", { who: characterLevel(f.character, f.level), pace: f.pace })}
              {!f.priced && f.has_catalogue ? L(" · prezzi della casa d'aste non ancora scaricati: contano solo i mercanti", " · auction prices not downloaded yet: merchants only") : ""}
            </div>
          )}
          {f.spots.length === 0 ? (
            <EmptyLine text={f.empty_note ?? L("Nessun posto da proporre.", "No place to suggest.")} action={f.character ? undefined : gameAction()} />
          ) : (
            <div class="col">
              {f.spots.map((s) => (
                <FarmRow key={s.key} s={s} open={open === s.key} toggle={() => setOpen(open === s.key ? null : s.key)} />
              ))}
            </div>
          )}
          {f.spots.length > 0 && (
            <div class="row caption muted" style={{ gap: "4px", marginTop: "6px" }}>
              <span>{L("Esclusi élite e rari.", "Elites and rares left out.")}</span>
              <HelpTip>{f.rules}</HelpTip>
            </div>
          )}
          {f.sessions.length > 0 && (
            <div class="col" style={{ marginTop: "10px" }}>
              <div class="row caption" style={{ gap: "4px", fontWeight: 600 }}>
                <span>{L("Le tue sessioni", "Your sessions")}</span>
                {f.session_count > f.sessions.length && <span class="muted" style={{ fontWeight: 400 }}>{Lf("(le ultime {sessions} di {session_count})", "(the last {sessions} of {session_count})", { sessions: f.sessions.length, session_count: f.session_count })}</span>}
                <HelpTip>
                  {L(
                    "L'addon le registra da solo: una sessione comincia con la prima uccisione, raccolta o pesca nel mondo aperto e finisce dopo 10 minuti senza, cambiando zona o uscendo. Il tempo attivo esclude le pause oltre 3 minuti e l'assenza (AFK).",
                    "The addon records them by itself: a session starts with the first kill, gathering or catch in the open world and ends after 10 minutes without one, on a change of zone or at logout. Active time leaves out breaks over 3 minutes and time away (AFK).",
                  )}
                </HelpTip>
              </div>
              {f.sessions.map((s) => (
                <SessionRow key={`${s.started_at}-${s.origin}`} s={s} />
              ))}
              {f.evidence && <div class="caption muted" style={{ marginTop: "4px" }}>{f.evidence}</div>}
            </div>
          )}
          {f.has_catalogue && <Credit text={f.credit} />}
        </>
      )}
    </Panel>
  );
}

/** A character with its level when known: `Arwen, livello 42`. */
function characterLevel(name: string, level: number | null | undefined): string {
  return level ? Lf("{name}, livello {level}", "{name}, level {level}", { name, level }) : name;
}
