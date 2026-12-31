// The character page, as the Mac app's CharacterView (Views/CharacterView.swift):
// gear slot by slot, what the auction house sells now to improve each slot,
// talents and stats. Click a slot to see its piece and only its upgrades.
// The role the pieces are rated for sits in the control row, its weights
// behind the "?" beside it.

import type { ComponentChildren } from "preact";
import { useState } from "preact/hooks";
import type { LucideIcon } from "lucide-preact";
import { ChevronRight, CircleArrowUp, CircleDashed, CircleDot, Crosshair, Crown, Info, Shield, ShieldHalf, Shirt, Sparkle, Sparkles, SquareUser, Star, User, Wind, Zap } from "lucide-preact";
import { call } from "../bridge";
import { L, Lf, locale } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useKept, useLoad, useStore } from "../store";
import { engine, type CharacterSheetInfo, type SheetSlotInfo, type UpgradeInfo } from "../generated/engine";
import { Chip, Coins, EmptyState, HelpTip, ItemIcon, MetricTile, MoneyField, Panel, Select, Spinner, TileGrid, iconUrl } from "../components/ui";
import { NoRows } from "../components/NoRows";
import { gameAction } from "./Connect";
import { CharacterPicker } from "./Crafting";
import "./Character.css";

export function CharacterPage() {
  const { nav } = useStore();
  const [budget, setBudget] = useKept<number | null>("budget", null);
  const sheet = useLoad(() => engine.characterSheet(market(), nav.sheetCharacter, budget), [nav.sheetCharacter, budget]);
  const s = sheet.data;
  return (
    <div class="page ch-page">
      <div class="row wrap ch-head">
        <CharacterPicker value={nav.sheetCharacter} onChange={(id) => store.setNav({ sheetCharacter: id })} noneLabel={L("Ultimo giocato", "Last played")} />
        {s && <RolePicker s={s} reload={sheet.reload} />}
        <label class="row ch-label">
          <span class="muted">{L("Budget", "Budget")}</span>
          {/* (A text that cannot be read keeps the last budget: none would be all the gold.) */}
          <MoneyField value={budget} onChange={(v, bad) => !bad && setBudget(v)} placeholder={L("oro del personaggio", "the character's gold")} label={L("Budget", "Budget")} width={190} />
        </label>
        {sheet.loading && s && <Spinner />}
      </div>
      {s ? (
        <Sheet s={s} />
      ) : (
        <NoRows of={sheet} sheet failed={L("La scheda del personaggio non si è caricata.", "The character sheet did not load.")}>
          <EmptyState art="shield"
            icon={SquareUser}
            title={L("Nessun personaggio", "No character")}
            message={L("Entra in gioco con l'addon e fai /reload: l'app legge equipaggiamento, talenti e statistiche.", "Log in with the addon and /reload: the app reads gear, talents and stats.")}
            action={gameAction()}
          />
        </NoRows>
      )}
    </div>
  );
}

/** Gear, talents and stats arrive with the addon: until it has read the character, one banner says so. */
function NotReadBanner() {
  const action = gameAction();
  return (
    <div class="row well ch-unread">
      <Info size={16} color="var(--gold)" style={{ flex: "none" }} />
      <div class="grow col" style={{ gap: "1px" }}>
        <span class="strong">{L("Questo personaggio non è ancora stato letto", "This character has not been read yet")}</span>
        <span class="caption">{L("Entra in gioco con questo personaggio e fai /reload.", "Log in with this character and /reload.")}</span>
      </div>
      <button class="btn" onClick={action.run}>
        {action.title}
      </button>
    </div>
  );
}

function Sheet(p: { s: CharacterSheetInfo }) {
  const { nav } = useStore();
  const s = p.s;
  const slot = nav.characterSlot;
  const best = s.picks[0];
  const within = s.upgrades.filter((u) => u.within_budget).length;
  const read = s.gear_seen_at !== null;
  return (
    <>
      <TileGrid min={200}>
        <MetricTile
          title={s.name}
          value={`${L("Livello", "Level")} ${s.level}`}
          detail={[Fmt.race(s.race), s.class ? Fmt.className(s.class) : null, s.spec].filter((x): x is string => !!x).join(" · ")}
          icon={User}
        />
        {read && (
          <>
            <MetricTile
              title={L("Livello oggetti", "Item level")}
              value={s.average_item_level !== null ? Fmt.number(s.average_item_level, 1) : "—"}
              detail={L("media dei pezzi indossati", "average of the worn pieces")}
              icon={ShieldHalf}
            />
            <MetricTile
              title={L("Incantamenti mancanti", "Missing enchants")}
              value={String(s.missing_enchants)}
              detail={L("slot incantabili senza incantamento", "enchantable slots without one")}
              tint={s.missing_enchants > 0 ? "var(--caution)" : undefined}
              icon={Sparkles}
            />
            {best && best.score_gain !== null ? (
              <MetricTile
                title={L("Miglior acquisto", "Best buy")}
                value={`${Fmt.points(best.score_gain)} ` + L("punti", "points")}
                detail={best.name + " · " + Fmt.coins(best.price)}
                tint="var(--profit)"
                icon={Star}
              />
            ) : (
              <MetricTile
                title={L("Pezzi migliori", "Better pieces")}
                value={String(within)}
                detail={Lf("in vendita entro {budget}", "on sale within {budget}", { budget: Fmt.coins(s.budget) })}
                tint={within > 0 ? "var(--profit)" : undefined}
                icon={CircleArrowUp}
              />
            )}
          </>
        )}
      </TileGrid>
      {!read ? (
        <NotReadBanner />
      ) : (
        !s.worn_stats_known && (
          <div class="row ch-note caution">
            <Info size={14} />
            <span>
              {L(
                "Mancano le statistiche dei pezzi: le legge l'addon aggiornato. Entra in gioco e fai /reload (chiudi e riapri il gioco se l'avviso in alto lo chiede). Intanto il confronto è per livello oggetto.",
                "The pieces' stats are missing: the updated addon reads them. Log in and /reload (restart the game if the banner above asks). Meanwhile pieces are compared by item level.",
              )}
            </span>
          </div>
        )
      )}
      {slot === null && s.picks.length > 0 && <PicksPanel s={s} />}
      {slot === null && s.market_best.length > 0 && <MarketBestPanel s={s} />}
      <div class="ch-pair">
        {s.slots.length > 0 && <GearPanel s={s} />}
        <UpgradesPanel s={s} />
      </div>
      {(s.talents.length > 0 || s.stats.length > 0) && (
        <div class="ch-pair">
          {s.talents.length > 0 && <TalentsPanel s={s} />}
          {s.stats.length > 0 && <StatsPanel s={s} />}
        </div>
      )}
    </>
  );
}

// ------------------------------------------------------------------ role

const ROLES = ["strength", "agility", "ranged", "tank", "caster", "healer"];

/** Which role the points are for, the choice to change it, and why behind its "?". */
function RolePicker(p: { s: CharacterSheetInfo; reload: () => void }) {
  const { app } = useStore();
  const s = p.s;
  let source: string;
  switch (s.role_source) {
    case "chosen":
      source = L("scelto da te", "chosen by you");
      break;
    case "talents":
      source = L("dai talenti: ", "from the talents: ") + (Fmt.build(s.spec, s.build_variant) ?? "");
      break;
    case "spec":
      source = L("dalla specializzazione", "from the specialization");
      break;
    case "gear":
      source = L("dall'equipaggiamento che indossi", "from the gear you wear");
      break;
    case "class":
      source = L("ruolo tipico della classe", "the class's usual role");
      break;
    default:
      source = L("non determinato: scegli il ruolo", "unknown: choose the role");
  }
  const automatic = L("Automatico", "Automatic") + (s.role_source !== "chosen" && s.role ? ` (${Fmt.role(s.role)})` : "");
  const setRole = (role: string | null) =>
    void act(async () => {
      await engine.setCharacterRole(s.character_id, role);
      p.reload();
      // The addon's lists follow the new role (quietly, as the Mac app: only
      // with a game folder, never in the demo).
      if (app && !app.demo && app.wow_folder) await call("app.export_addon_data", { character_id: null, quiet: true }).catch(() => undefined);
    });
  const weight = (v: number) => v.toLocaleString(locale(), { maximumFractionDigits: 2 });
  const help: string[] = [L("Ruolo: ", "Role: ") + source + "."];
  if (s.build_weapons.length > 0) {
    help.push(
      L("I tuoi talenti migliorano: ", "Your talents improve: ") +
        s.build_weapons.map(Fmt.category).join(", ") +
        L(" (un'arma di questo tipo vale il 10% in più)", " (such a weapon is worth 10% more)"),
    );
  }
  if (s.weights.length > 0) {
    help.push(
      L("Punti per ogni unità: ", "Points per unit: ") +
        s.weights
          .slice(0, 6)
          .map((w) => `${Fmt.itemStat(w.key)} ${weight(w.value)}`)
          .join(" · "),
    );
  }
  help.push(
    L(
      "Ogni pezzo in vendita è confrontato con quello che indossi nello stesso slot: i punti in più sono la somma delle statistiche guadagnate (o perse) moltiplicate per questi pesi. Gli stessi punti compaiono nel tooltip in gioco.",
      "Every piece on sale is compared with the one you wear in the same slot: the extra points are the stats gained (or lost) times these weights. The same points show in the in-game tooltip.",
    ),
  );
  if (s.stats_pending > 0) {
    help.push(
      Lf(
        `{stats_pending} pezzi in vendita non hanno ancora statistiche: l'addon le legge al prossimo login o /reload.`,
        `{stats_pending} pieces on sale have no stats yet: the addon reads them at the next login or /reload.`,
        { stats_pending: s.stats_pending },
      ),
    );
  }
  return (
    <span class="row ch-label">
      <span class="muted">{L("Ruolo", "Role")}</span>
      <Select
        value={s.role_source === "chosen" ? (s.role ?? "") : ""}
        title={source}
        options={[{ value: "", label: automatic }, ...ROLES.map((r) => ({ value: r, label: Fmt.role(r) }))]}
        onChange={(v) => setRole(v === "" ? null : v)}
        width={230}
      />
      <HelpTip label={L("Come valuto i pezzi", "How pieces are rated")}>{help}</HelpTip>
    </span>
  );
}

// ----------------------------------------------------------------- icons

const SLOT_SYMBOLS: Record<number, LucideIcon> = {
  1: Crown,
  2: CircleDashed,
  4: Shirt,
  11: CircleDot,
  12: CircleDot,
  13: Sparkle,
  14: Sparkle,
  15: Wind,
  16: Zap,
  17: Zap,
  18: Crosshair,
  19: Shirt,
};

/** An item's icon, or the slot's symbol when the item has none. */
function GearIcon(p: { icon: string | null; quality: number | null; slot: number; size: number }) {
  if (iconUrl(p.icon)) return <ItemIcon icon={p.icon} quality={p.quality} size={p.size} />;
  const Icon = SLOT_SYMBOLS[p.slot] ?? Shield;
  const border = p.quality !== null ? `1.5px solid ${Fmt.qualityColor(p.quality)}` : undefined;
  return (
    <span class="item-icon" style={{ width: p.size, height: p.size, border }} aria-hidden="true">
      <Icon size={Math.round(p.size * 0.5)} />
    </span>
  );
}

const qualityColor = (q: number | null) => (q !== null ? Fmt.qualityColor(q) : "var(--text)");

// ----------------------------------------------------------------- picks

function PicksPanel(p: { s: CharacterSheetInfo }) {
  return (
    <Panel
      title={L("Da comprare prima", "Buy these first")}
      help={L(
        "I pezzi che migliorano di più il personaggio per l'oro che costano, uno per slot, entro il budget.",
        "The pieces that improve the character most for the gold they cost, one per slot, within the budget.",
      )}
    >
      <div class="col ch-rows">
        {p.s.picks.map((u, i) => (
          <UpgradeRow key={i} u={u} s={p.s} showSlot />
        ))}
      </div>
    </Panel>
  );
}

// ----------------------------------------------------------- market best

/** The best of the whole auction house for the build, slot by slot,
    whatever it costs: what to aim for. */
function MarketBestPanel(p: { s: CharacterSheetInfo }) {
  const s = p.s;
  return (
    <Panel
      title={L("Il meglio dell'asta per la tua build", "The auction house's best for your build")}
      help={L(
        "Per ogni slot il pezzo con più punti per il ruolo, su tutta la casa d'aste e a qualunque prezzo, tra quelli che puoi già indossare. Verde: migliora ciò che indossi; grigio: hai già di meglio.",
        "For each slot the piece with the most points for the role, across the whole auction house and at any price, among those you can already wear. Green: better than what you wear; grey: you already have better.",
      )}
    >
      <div class="col ch-rows">
        {s.market_best.map((u, i) => (
          <button key={i} class="ch-row ch-best" onClick={() => store.openItem(u.item_id, u.name)} title={u.name + " — " + L("clic per il mercato di questo pezzo", "click for this piece's market")}>
            <span class="caption ch-slot-name">{Fmt.slot(u.slot)}</span>
            <GearIcon icon={u.icon} quality={u.quality} slot={u.slot} size={26} />
            <span class="col grow ch-text">
              <span class="ch-ellipsis" style={{ color: qualityColor(u.quality) }}>
                {u.name}
              </span>
              <span class="ch-ellipsis ch-small muted">{Fmt.statLine(u.stats, s.weights, 4) + (u.stats_source === "estimate" ? L(" · stima", " · estimate") : "")}</span>
            </span>
            {u.score_gain !== null && (
              <span class="num ch-gain" style={{ color: u.score_gain > 0.5 ? "var(--profit)" : "var(--secondary)" }}>
                {u.score_gain > 0.5 ? `${Fmt.points(u.score_gain)} ` + L("punti", "pts") : L("hai già di meglio", "you have better")}
              </span>
            )}
            <Price u={u} />
          </button>
        ))}
      </div>
    </Panel>
  );
}

function Price(p: { u: UpgradeInfo }) {
  return (
    <span class="col ch-price">
      <Coins copper={p.u.price} />
      {!p.u.within_budget && <span class="ch-small caution">{L("oltre il budget", "over budget")}</span>}
    </span>
  );
}

// ------------------------------------------------------------------ gear

function GearPanel(p: { s: CharacterSheetInfo }) {
  const { nav } = useStore();
  const s = p.s;
  return (
    <Panel title={L("Equipaggiamento", "Gear")}>
      {s.slots.length === 0 && <div class="muted">{L("Nessun pezzo registrato.", "No piece recorded.")}</div>}
      {s.slots.length > 0 && (
        <div class="col ch-rows">
          {s.slots.map((slot) => {
            const options = s.upgrades.filter((u) => u.slot === slot.slot && u.within_budget);
            const gains = options.map((u) => u.score_gain).filter((g): g is number => g !== null);
            const bestGain = gains.length > 0 ? Math.max(...gains) : null;
            const on = nav.characterSlot === slot.slot;
            return (
              <button
                key={slot.slot}
                class={`ch-row ch-slot ${on ? "on" : ""}`}
                onClick={() => store.setNav({ characterSlot: on ? null : slot.slot })}
                title={slot.name ?? ""}
                aria-pressed={on}
              >
                <GearIcon icon={slot.icon} quality={slot.quality} slot={slot.slot} size={30} />
                <span class="col grow ch-text">
                  <span class="ch-ellipsis" style={{ color: qualityColor(slot.quality) }}>
                    {slot.name ?? (slot.item_id !== null ? `#${slot.item_id}` : "—")}
                  </span>
                  <span class="ch-ellipsis caption">
                    {Fmt.slot(slot.slot)}
                    {slot.item_level !== null && ` · ilvl ${slot.item_level}`}
                    {slot.enchantable && !slot.enchanted && <span class="caution">{" · " + L("senza incantamento", "no enchant")}</span>}
                  </span>
                  {slot.stats.length > 0 && <span class="ch-ellipsis ch-small faint">{Fmt.statLine(slot.stats, s.weights, 4)}</span>}
                </span>
                {bestGain !== null ? (
                  <Chip
                    text={Lf(`fino a {best_gain} punti`, `up to {best_gain} points`, { best_gain: Fmt.points(bestGain) })}
                    color="var(--profit)"
                    title={Lf(
                      `Il pezzo migliore in vendita entro il budget vale {best_gain} punti più di questo. Clic per vederli.`,
                      `The best piece on sale within the budget is worth {best_gain} points more than this one. Click to see them.`,
                      { best_gain: Fmt.points(bestGain) },
                    )}
                  />
                ) : (
                  options.length > 0 && (
                    <Chip
                      text={Lf(`{n} in vendita`, `{n} on sale`, { n: options.length })}
                      color="var(--profit)"
                      title={L("Pezzi di livello oggetto più alto in vendita entro il budget. Clic per vederli.", "Pieces of a higher item level on sale within the budget. Click to see them.")}
                    />
                  )
                )}
                <ChevronRight size={14} class="faint ch-chevron" />
              </button>
            );
          })}
        </div>
      )}
    </Panel>
  );
}

// -------------------------------------------------------------- upgrades

/** Rows shown before "Show all". */
const FOLD = 8;

const UNREAD = () => L("statistiche non ancora lette: confronto per livello oggetto", "stats not read yet: compared by item level");

function UpgradesPanel(p: { s: CharacterSheetInfo }) {
  const { nav } = useStore();
  const s = p.s;
  const slot = nav.characterSlot;
  const [all, setAll] = useState(false);
  const found = s.upgrades.filter((u) => slot === null || u.slot === slot);
  // Every slot together: what the gold buys now, then the rest behind "Show all"; one slot: all of it.
  const short = slot === null && !all && found.length > FOLD;
  const list = short ? [...found.filter((u) => u.within_budget), ...found.filter((u) => !u.within_budget)].slice(0, FOLD) : found;
  // Said once when no piece has its stats, not on every row.
  const unread = found.length > 0 && found.every((u) => u.deltas.length === 0 && u.score_gain === null);
  const current = slot === null ? undefined : s.slots.find((x) => x.slot === slot);
  const title = slot !== null ? L("Aggiornamenti · ", "Upgrades · ") + Fmt.slot(slot) : L("Aggiornamenti all'asta", "Upgrades on the auction house");
  const trailing: ComponentChildren =
    slot === null ? undefined : (
      <button class="btn link" onClick={() => store.setNav({ characterSlot: null })}>
        {L("Tutti gli slot", "All slots")}
      </button>
    );
  return (
    <Panel
      title={title}
      trailing={trailing}
      help={L(
        'Punti: quanto il pezzo migliora il personaggio rispetto a quello che indossi, per il ruolo scelto sopra; sotto, le statistiche che cambiano. "stima": suffisso casuale non ancora visto in gioco, valori stimati dal livello oggetto (esatti appena lo vedi in un tooltip o all\'asta). Senza statistiche il confronto è per livello oggetto (ilvl). Clic su un pezzo per il mercato.',
        'Points: how much the piece improves the character over the one you wear, for the role chosen above; below, the stats that change. "estimate": a random suffix not yet seen in game, values estimated from the item level (exact once you see it in a tooltip or at the auction house). Without stats pieces are compared by item level (ilvl). Click a piece for the market.',
      )}
    >
      {current && (
        <>
          <CurrentPiece slot={current} s={s} />
          <div class="ch-divider" />
        </>
      )}
      {list.length === 0 && (
        <div class="muted">
          {slot === null
            ? L("Nessun pezzo migliore in vendita per la tua classe e il tuo livello.", "No better piece on sale for your class and level.")
            : L("Nessun pezzo migliore in vendita per questo slot.", "No better piece on sale for this slot.")}
        </div>
      )}
      {list.length > 0 && (
        <div class="col ch-rows">
          {unread && <div class="ch-small faint">{UNREAD()}</div>}
          {list.map((u, i) => (
            <UpgradeRow key={i} u={u} s={s} showSlot={slot === null} quiet={unread} />
          ))}
          {(short || (all && slot === null && found.length > FOLD)) && (
            <button class="btn link ch-fold" onClick={() => setAll(!all)}>
              {all ? L("Mostra meno", "Show fewer") : Lf("Mostra tutte ({sorted})", "Show all ({sorted})", { sorted: found.length })}
            </button>
          )}
        </div>
      )}
    </Panel>
  );
}

function UpgradeRow(p: { u: UpgradeInfo; s: CharacterSheetInfo; showSlot: boolean; quiet?: boolean }) {
  const u = p.u;
  const facts = [p.showSlot ? Fmt.slot(u.slot) : null, u.kind ? Fmt.category(u.kind) : null, u.required_level ? Lf(`liv. {required_level}`, `lvl {required_level}`, { required_level: u.required_level }) : null, `ilvl ${u.item_level}`]
    .filter((x): x is string => x !== null)
    .join(" · ");
  return (
    <button
      class="ch-row ch-upgrade"
      style={{ opacity: u.within_budget ? 1 : 0.7 }}
      onClick={() => store.openItem(u.item_id, u.name)}
      title={u.name + " — " + L("clic per il mercato di questo pezzo", "click for this piece's market")}
    >
      <GearIcon icon={u.icon} quality={u.quality} slot={u.slot} size={30} />
      <span class="col grow ch-text">
        <span class="ch-ellipsis" style={{ color: qualityColor(u.quality) }}>
          {u.name}
        </span>
        <span class="ch-ellipsis caption">{facts}</span>
        {u.deltas.length > 0 ? (
          <span class="ch-deltas ch-small">
            {u.deltas.map((d, i) => (
              <span key={i} style={{ color: d.value >= 0 ? "var(--profit)" : "var(--loss)" }}>
                {Fmt.statChange(d.key, d.value)}
              </span>
            ))}
            {u.stats_source === "estimate" && <span class="caution">{L("stima", "estimate")}</span>}
            {u.top_pick && <Chip text={L("consigliato", "recommended")} color="var(--gold)" />}
          </span>
        ) : (
          u.score_gain === null && !p.quiet && <span class="ch-small faint">{UNREAD()}</span>
        )}
      </span>
      <span class="ch-gain-col">
        {u.score_gain !== null ? (
          <span class="num ch-points">{`${Fmt.points(u.score_gain)} ` + L("punti", "pts")}</span>
        ) : (
          <span class="num muted">{`ilvl +${u.gain}`}</span>
        )}
      </span>
      <Price u={u} />
    </button>
  );
}

function CurrentPiece(p: { slot: SheetSlotInfo; s: CharacterSheetInfo }) {
  const slot = p.slot;
  const facts = [
    L("Indossato", "Worn"),
    slot.item_level !== null ? `ilvl ${slot.item_level}` : null,
    slot.enchantable ? (slot.enchanted ? L("incantato", "enchanted") : L("senza incantamento", "no enchant")) : null,
    slot.score !== null ? Lf(`{score} punti`, `{score} points`, { score: Fmt.points(slot.score).replace("+", "") }) : null,
  ]
    .filter((x): x is string => x !== null)
    .join(" · ");
  const id = slot.item_id;
  return (
    <div class="row top ch-current">
      <GearIcon icon={slot.icon} quality={slot.quality} slot={slot.slot} size={44} />
      <div class="col grow ch-text">
        <div class="ch-current-name" style={{ color: qualityColor(slot.quality) }}>
          {slot.name ?? "—"}
        </div>
        <div class="caption">{facts}</div>
        {slot.stats.length > 0 && <div class="ch-small">{Fmt.statLine(slot.stats, p.s.weights, 8)}</div>}
        {slot.value !== null && (
          <div class="row ch-small ch-again">
            <span class="muted">{L("Ricomprarlo costa", "Buying it again costs")}</span>
            <Coins copper={slot.value} />
          </div>
        )}
      </div>
      {slot.value !== null && id !== null && (
        <button class="btn small" onClick={() => store.openItem(id)}>
          {L("Mercato", "Market")}
        </button>
      )}
    </div>
  );
}

// --------------------------------------------------------------- talents

function TalentsPanel(p: { s: CharacterSheetInfo }) {
  const s = p.s;
  const n = s.unspent_talents;
  const trailing =
    n === null ? undefined : (
      <span class="ch-unspent" style={{ color: n > 0 ? "var(--caution)" : "var(--secondary)" }}>
        {n > 0 ? Lf(`{n} punti liberi`, `{n} unspent points`, { n }) : L("tutti spesi", "all spent")}
      </span>
    );
  return (
    <Panel title={L("Talenti", "Talents")} trailing={trailing}>
      {s.talents.length === 0 && <div class="muted">{L("Talenti non ancora letti dall'addon: entra con questo personaggio e fai /reload.", "Talents not read by the addon yet: log in with this character and /reload.")}</div>}
      {s.talents.map((tree) => (
        <div class="col ch-tree" key={tree.name}>
          <div class="row">
            <span class="grow strong">{tree.name}</span>
            <span class="num" style={{ color: tree.name === s.spec ? "var(--gold)" : "var(--secondary)" }}>
              {Lf(`{score} punti`, `{score} points`, { score: tree.points })}
            </span>
          </div>
          <FlowChips items={tree.talents.map((t) => `${t.name} ${t.rank}/${t.max_rank}`)} />
        </div>
      ))}
    </Panel>
  );
}

/** Small labels that wrap onto as many lines as they need. */
function FlowChips(p: { items: string[] }) {
  return (
    <div class="ch-flow">
      {p.items.map((text, i) => (
        <span key={i} class="ch-flow-chip" title={text}>
          {text}
        </span>
      ))}
    </div>
  );
}

// ----------------------------------------------------------------- stats

function StatsPanel(p: { s: CharacterSheetInfo }) {
  const s = p.s;
  const stats = [...s.stats].sort((a, b) => Fmt.statOrder(a.key) - Fmt.statOrder(b.key));
  return (
    <Panel title={L("Statistiche", "Stats")}>
      {s.stats.length === 0 && <div class="muted">{L("Statistiche non ancora lette dall'addon.", "Stats not read by the addon yet.")}</div>}
      {stats.length > 0 && (
        <div class="ch-stats">
          {stats.map((st) => (
            <div class="col ch-stat" key={st.key}>
              <span class="caption">{Fmt.stat(st.key)}</span>
              <span class="num ch-stat-value">{Fmt.statValue(st.key, st.value)}</span>
            </div>
          ))}
        </div>
      )}
    </Panel>
  );
}
