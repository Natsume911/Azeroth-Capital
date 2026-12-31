// Building blocks shared by every page, as the Mac app's Components.swift.

import { Component, createContext } from "preact";
import type { ComponentChildren, JSX } from "preact";
import { createPortal } from "preact/compat";
import { useContext, useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import { ChevronRight, CircleCheck, CircleDashed, CircleExclamationPoint, CircleQuestionMark, CircleX, Download, Ellipsis, Package } from "lucide-preact";
import type { LucideIcon } from "lucide-preact";
import { L, coinLetters, locale } from "../i18n";
import * as Fmt from "../format";
import { useKept } from "../store";
import { engine, type ItemPick, type OutcomeInfo } from "../generated/engine";
import { ILLUSTRATIONS, type Art } from "../assets/illustrations";

/**
 * What makes a piece of text a link for the keyboard too: reached with Tab,
 * opened with Enter (`role="button"`: Space as well). Spread it on the `<a>`.
 */
export function link(run: () => void, role: "link" | "button" = "link") {
  return {
    role,
    tabIndex: 0,
    onClick: run,
    onKeyDown: (e: KeyboardEvent) => {
      // (What it holds answers its own keys.)
      if (e.target !== e.currentTarget || (e.key !== "Enter" && !(role === "button" && e.key === " "))) return;
      e.preventDefault();
      run();
    },
  };
}

/** A KPI tile: label in small caps, large value, optional detail and "?". */
export function MetricTile(p: { title: string; value: ComponentChildren; detail?: ComponentChildren; tint?: string; icon?: LucideIcon; onClick?: () => void; help?: ComponentChildren }) {
  const Icon = p.icon;
  return (
    <div class="card tile" style={p.onClick ? { cursor: "pointer" } : undefined} {...(p.onClick ? link(p.onClick) : {})} title={p.help ? undefined : p.title}>
      <div class="t-title">
        {Icon && <Icon size={12} />}
        <span class="t-title-text" title={p.help ? p.title : undefined}>
          {p.title}
        </span>
        {p.help && <HelpTip>{p.help}</HelpTip>}
      </div>
      <div class="t-value" style={p.tint ? { color: p.tint } : undefined}>
        {p.value}
      </div>
      {p.detail && <div class="t-detail">{p.detail}</div>}
    </div>
  );
}

/** Tiles that wrap to the window width. */
export function TileGrid(p: { min?: number; class?: string; children: ComponentChildren }) {
  return (
    <div class={`tiles ${p.class ?? ""}`} style={{ "--tile-min": `${p.min ?? 176}px` } as JSX.CSSProperties}>
      {p.children}
    </div>
  );
}

/** A titled card; `help` puts a "?" with the longer explanation next to the title. */
export function Panel(p: { title?: string; help?: ComponentChildren; helpLabel?: string; trailing?: ComponentChildren; children: ComponentChildren; style?: JSX.CSSProperties; class?: string }) {
  return (
    <section class={`card panel ${p.class ?? ""}`} style={p.style}>
      {(p.title || p.trailing) && (
        <div class="panel-head">
          <div class="panel-title-wrap">
            <div class="panel-title">{p.title}</div>
            {p.help && <HelpTip label={p.helpLabel}>{p.help}</HelpTip>}
          </div>
          {p.trailing}
        </div>
      )}
      {p.children}
    </section>
  );
}

/** An amount in the game's coins, each unit in its coin colour. */
export function Coins(p: { copper: number | null | undefined }) {
  const v = p.copper;
  if (v === null || v === undefined || !Number.isFinite(v)) return <span class="num">—</span>;
  const sign = v < 0 ? "−" : "";
  const a = Math.abs(Math.trunc(v));
  const g = Math.floor(a / 10_000);
  const s = Math.floor(a / 100) % 100;
  const c = a % 100;
  const k = coinLetters();
  let parts: ComponentChildren;
  if (g >= 1000) {
    parts = (
      <>
        {g.toLocaleString(locale())}
        <span class="g">{k.gold}</span>
      </>
    );
  } else if (g > 0) {
    parts = (
      <>
        {g}
        <span class="g">{k.gold}</span>
        {s > 0 && (
          <>
            {" "}
            {s}
            <span class="s">{k.silver}</span>
          </>
        )}
      </>
    );
  } else if (s > 0) {
    parts = (
      <>
        {s}
        <span class="s">{k.silver}</span>
        {c > 0 && (
          <>
            {" "}
            {c}
            <span class="c">{k.copper}</span>
          </>
        )}
      </>
    );
  } else {
    parts = (
      <>
        {c}
        <span class="c">{k.copper}</span>
      </>
    );
  }
  return (
    <span class="coins num">
      {sign}
      {parts}
    </span>
  );
}

/** Copper: coins, or signed (the digits coloured as profit or loss). */
export function Money(p: { copper: number | null | undefined; signed?: boolean }) {
  if (!p.signed || p.copper === null || p.copper === undefined) return <Coins copper={p.copper} />;
  const v = p.copper;
  return (
    <span class="num signed-coins" style={{ color: Fmt.signedColor(v) }}>
      {v > 0 ? "+" : ""}
      <Coins copper={v} />
    </span>
  );
}

// ------------------------------------------------------------- outcomes

let tipSeq = 0;

/**
 * A tooltip drawn over the page: it opens a moment after the pointer rests
 * on its anchor, or at once when the anchor gets the keyboard's focus, and
 * closes when either leaves (or the page scrolls). Spread `anchor` on the
 * element it explains and put `pop(content)` anywhere inside the component.
 */
export function useTip<T extends HTMLElement>() {
  const ref = useRef<T>(null);
  const pop = useRef<HTMLDivElement>(null);
  const timer = useRef<number | undefined>(undefined);
  const [pos, setPos] = useState<{ left: number; top: number; placed: boolean } | null>(null);
  const [id] = useState(() => `tip-${++tipSeq}`);
  const show = (delay: number) => {
    window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => {
      const r = ref.current?.getBoundingClientRect();
      if (r) setPos({ left: r.left, top: r.bottom + 6, placed: false });
    }, delay);
  };
  const hide = () => {
    window.clearTimeout(timer.current);
    setPos(null);
  };
  // Within the window: beside the right edge, above the anchor when there is no room under it.
  useLayoutEffect(() => {
    if (!pos || pos.placed || !pop.current || !ref.current) return;
    const r = ref.current.getBoundingClientRect();
    const w = pop.current.offsetWidth;
    const h = pop.current.offsetHeight;
    const left = Math.max(8, Math.min(r.right - w, window.innerWidth - w - 8));
    const top = r.bottom + 6 + h > window.innerHeight - 8 && r.top - h - 6 > 8 ? r.top - h - 6 : r.bottom + 6;
    setPos({ left, top, placed: true });
  }, [pos]);
  useEffect(() => {
    if (!pos) return;
    document.addEventListener("scroll", hide, true);
    window.addEventListener("resize", hide);
    return () => {
      document.removeEventListener("scroll", hide, true);
      window.removeEventListener("resize", hide);
    };
  }, [pos !== null]);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  return {
    anchor: {
      ref,
      onMouseEnter: () => show(350),
      onMouseLeave: hide,
      onFocus: () => show(0),
      onBlur: hide,
      "aria-describedby": pos ? id : undefined,
    },
    pop: (content: ComponentChildren) =>
      pos &&
      createPortal(
        <div id={id} ref={pop} role="tooltip" class="card tip" style={{ left: `${pos.left}px`, top: `${pos.top}px`, visibility: pos.placed ? "visible" : "hidden" }}>
          {content}
        </div>,
        document.body,
      ),
  };
}

/** A tooltip's text: an optional title in bold, then one line each; the note (one sentence or several, each on its own line) under a rule. */
export function TipLines(p: { title?: string; lines: (string | null | undefined)[]; note?: string | null | (string | null | undefined)[] }) {
  const notes = (Array.isArray(p.note) ? p.note : [p.note]).filter((n): n is string => !!n);
  return (
    <>
      {p.title && <div class="tip-title">{p.title}</div>}
      {p.lines
        .filter((l): l is string => !!l)
        .map((l, i) => (
          <div key={i} class="tip-line">
            {l}
          </div>
        ))}
      {notes.length > 0 && (
        <div class="tip-note">
          {notes.map((n, i) => (
            <div key={i}>{n}</div>
          ))}
        </div>
      )}
    </>
  );
}

/** The span a group of range bars is drawn on: zero always inside it. */
export interface RangeScale {
  lo: number;
  hi: number;
}

/** The scale of a group of outcomes, from the lowest P10 (or zero) to the highest P90 (or zero); none without a band. */
export function rangeScale(list: (OutcomeInfo | null | undefined)[]): RangeScale | null {
  let lo = 0;
  let hi = 0;
  let any = false;
  for (const o of list) {
    if (!Fmt.hasBand(o)) continue;
    any = true;
    lo = Math.min(lo, o.p10);
    hi = Math.max(hi, o.p90);
  }
  return any && hi > lo ? { lo, hi } : null;
}

const BAR_W = 56;
const BAR_H = 10;

/**
 * A band as a small bar: a track from P10 to P90 with a dot at the median,
 * on the scale of its group so rows compare at a glance. A band that
 * crosses zero shows the zero tick, its part below zero in the loss colour;
 * `signed` colours the rest as a gain, otherwise neutral. Without a band, a
 * faint dotted line keeps the place.
 */
export function RangeBar(p: { o: OutcomeInfo | null | undefined; scale?: RangeScale | null; signed?: boolean }) {
  const o = p.o;
  if (!Fmt.hasBand(o)) {
    return (
      <svg class="range-bar" width={BAR_W} height={BAR_H} aria-hidden="true">
        <line class="rb-none" x1={2} x2={BAR_W - 2} y1={BAR_H / 2} y2={BAR_H / 2} />
      </svg>
    );
  }
  const own = rangeScale([o]);
  const s = p.scale && p.scale.lo <= o.p10 && p.scale.hi >= o.p90 ? p.scale : own;
  const pad = 3;
  const span = s ? s.hi - s.lo : 1;
  const x = (v: number) => pad + ((v - (s ? s.lo : 0)) / span) * (BAR_W - 2 * pad);
  const lo = x(o.p10);
  const hi = Math.max(x(o.p90), lo + 1);
  const zero = x(0);
  const mid = x(o.p50);
  const y = BAR_H / 2 - 1.5;
  const crosses = o.p10 < 0 && o.p90 > 0;
  const gain = p.signed === false ? "rb-neutral" : "rb-gain";
  return (
    <svg class="range-bar" width={BAR_W} height={BAR_H} aria-hidden="true">
      <line class="rb-base" x1={pad} x2={BAR_W - pad} y1={BAR_H / 2} y2={BAR_H / 2} />
      {o.p10 < 0 && <rect class="rb-loss" x={lo} y={y} width={Math.max((crosses ? zero : hi) - lo, 1)} height={3} rx={1.5} />}
      {o.p90 > 0 && <rect class={gain} x={crosses ? zero : lo} y={y} width={Math.max(hi - (crosses ? zero : lo), 1)} height={3} rx={1.5} />}
      {crosses && <line class="rb-zero" x1={zero} x2={zero} y1={0.5} y2={BAR_H - 0.5} />}
      <circle class={o.p50 < 0 ? "rb-dot loss" : "rb-dot"} cx={mid} cy={BAR_H / 2} r={3} />
    </svg>
  );
}

/**
 * What an action is expected to bring (the engine's `OutcomeInfo`) in a
 * row, on one line: the median in compact money (`+61s`) and its band as a
 * small bar on the group's `scale`; with `loss`, an amber chip when it
 * loses 2 times in 10 or more. The band in words, how often it loses and
 * the player's own results behind it are in its tooltip (`tip={false}`
 * when the whole row has one). Without a band the mean, and why there is
 * none in the tooltip; with no outcome at all, `fallback`. `point` is a
 * figure that has no range by nature (a vendor's price, a sure profit):
 * the bar's place stays empty, so the medians of a list still line up.
 * `bar={false}` is for a list without any bar (the simple level): the
 * figures end at the row's edge.
 */
export function OutcomeFigure(p: { o: OutcomeInfo | null | undefined; fallback: number; signed?: boolean; loss?: boolean; scale?: RangeScale | null; tip?: boolean; start?: boolean; point?: boolean; bar?: boolean }) {
  const signed = p.signed ?? true;
  const tip = useTip<HTMLSpanElement>();
  const value = Fmt.median(p.o, p.fallback);
  const chip = p.loss ? Fmt.lossChip(p.o) : null;
  const withTip = p.tip !== false;
  return (
    <span class={`outcome ${p.start ? "start" : ""}`} {...(withTip ? tip.anchor : {})} tabIndex={withTip ? 0 : undefined}>
      {chip && (
        <span class="chip outcome-loss" style={{ color: "var(--caution)" }}>
          {chip}
        </span>
      )}
      <span class="num outcome-median" style={signed ? { color: Fmt.signedColor(value) } : undefined}>
        {Fmt.compactCoins(value, signed)}
      </span>
      {p.bar === false ? null : p.point ? <span class="range-bar-space" aria-hidden="true" /> : <RangeBar o={p.o} scale={p.scale} signed={signed} />}
      {withTip && tip.pop(<TipLines lines={Fmt.outcomeTip(p.o, p.fallback, signed)} />)}
    </span>
  );
}

/**
 * A big single figure (a tile, the best trade): the median in compact
 * money with its band under it, and how often it loses only when that
 * matters (2 times in 10 or more); without a band the mean and why.
 * `after` sits beside the median (a return, a unit).
 */
export function BandFigure(p: { o: OutcomeInfo | null | undefined; fallback: number; signed?: boolean; loss?: boolean; after?: ComponentChildren }) {
  const signed = p.signed ?? true;
  const parts = Fmt.bandParts(p.o, signed);
  const value = Fmt.median(p.o, p.fallback);
  const loss = parts && p.loss !== false ? Fmt.lossLine(p.o) : null;
  const tag = parts ? null : Fmt.evidenceTag(p.o);
  return (
    <span class="band-figure">
      <span class="band-top">
        <span class="num band-median" style={signed ? { color: Fmt.signedColor(value) } : undefined}>
          {parts ? parts.median : Fmt.compactCoins(value, signed)}
        </span>
        {p.after}
      </span>
      {parts && <span class="num band-range">{parts.range}</span>}
      {loss && <span class="band-loss">{loss}</span>}
      {tag && <span class="outcome-tag">{tag}</span>}
    </span>
  );
}

/**
 * An outcome in full words, for a detail pane: the median and the band
 * with their full coins, then how often it loses (with `loss`) and the
 * player's own results behind it, or why there is no band.
 */
export function OutcomeWords(p: { o: OutcomeInfo | null | undefined; fallback: number; signed?: boolean; loss?: boolean }) {
  const signed = p.signed ?? true;
  const words = Fmt.bandWords(p.o, signed);
  const value = Fmt.median(p.o, p.fallback);
  const notes = words ? [p.loss ? Fmt.lossOdds(p.o) : null, Fmt.ownTag(p.o)] : [Fmt.evidenceTag(p.o)];
  return (
    <span class="outcome-words">
      <span class="num outcome-median" style={signed ? { color: Fmt.signedColor(value) } : undefined}>
        {words ?? (signed ? Fmt.signedCoins(value) : Fmt.coins(value))}
      </span>
      {notes
        .filter((n): n is string => !!n)
        .map((n) => (
          <span key={n} class="caption">
            {n}
          </span>
        ))}
    </span>
  );
}

/** A percentage coloured by its sign. */
export function Pct(p: { value: number | null | undefined; digits?: number }) {
  return (
    <span class="num" style={{ color: Fmt.signedColor(p.value) }}>
      {Fmt.percent(p.value, true, p.digits ?? 1)}
    </span>
  );
}

/** A small line, rising green and falling red. */
export function Sparkline(p: { values: number[]; width?: number; height?: number }) {
  const w = p.width ?? 80;
  const h = p.height ?? 22;
  const v = p.values;
  if (v.length < 2) return <svg width={w} height={h} />;
  const lo = Math.min(...v);
  const hi = Math.max(...v);
  const span = Math.max(hi - lo, 1);
  const step = w / (v.length - 1);
  const d = v.map((x, i) => `${i === 0 ? "M" : "L"}${(i * step).toFixed(1)},${(h - 1 - ((x - lo) / span) * (h - 2)).toFixed(1)}`).join(" ");
  const rising = v[v.length - 1] >= v[0];
  return (
    <svg width={w} height={h} aria-hidden="true">
      <path d={d} fill="none" stroke={rising ? "var(--profit)" : "var(--loss)"} stroke-width="1.4" stroke-linejoin="round" />
    </svg>
  );
}

/** One of the illustrations of empty pages (assets/illustrations), in the theme's gold. */
export function Illustration(p: { art: Art; size?: number }) {
  const side = p.size ? `${p.size}px` : undefined;
  return <span class="illo" aria-hidden="true" style={side ? { width: side, height: side } : undefined} dangerouslySetInnerHTML={{ __html: ILLUSTRATIONS[p.art] }} />;
}

/**
 * An empty page: an illustration (or an icon), one title, one line of why,
 * one action (UX rule R10). `link`: a second way out, under the action.
 */
export function EmptyState(p: { icon?: LucideIcon; art?: Art; title: string; message?: ComponentChildren; action?: { title: string; run: () => void }; link?: { title: string; run: () => void }; prominent?: boolean }) {
  const Icon = p.icon ?? Package;
  return (
    <div class="empty">
      {p.art ? <Illustration art={p.art} /> : <Icon size={34} strokeWidth={1.5} />}
      <div class="e-title">{p.title}</div>
      {p.message && <div class="e-text">{p.message}</div>}
      {p.action && (
        <button class={p.prominent === false ? "btn" : "btn primary"} onClick={p.action.run}>
          {p.action.title}
        </button>
      )}
      {p.link && (
        <button class="btn link" onClick={p.link.run}>
          {p.link.title}
        </button>
      )}
    </div>
  );
}

/** Icon names are file names (`inv_misc_herb_16`): anything else is no URL. */
export function iconUrl(icon: string | null | undefined): string | null {
  if (!icon || icon.length > 96 || !/^[A-Za-z0-9_-]+$/.test(icon)) return null;
  return `https://render.worldofwarcraft.com/us/icons/56/${icon.toLowerCase()}.jpg`;
}

/** An item's icon from Blizzard's render service, framed in its quality colour. */
export function ItemIcon(p: { icon?: string | null; quality?: number | null; size?: number }) {
  const size = p.size ?? 28;
  const url = iconUrl(p.icon);
  const [failed, setFailed] = useState(false);
  const border = p.quality !== null && p.quality !== undefined ? `1.5px solid ${Fmt.qualityColor(p.quality)}` : undefined;
  if (!url || failed) {
    return (
      <span class="item-icon" style={{ width: size, height: size, border }} aria-hidden="true">
        <Package size={size * 0.45} />
      </span>
    );
  }
  return <img class="item-icon" src={url} width={size} height={size} style={{ border }} loading="lazy" alt="" onError={() => setFailed(true)} />;
}

/** An item's name with its quality as a small gem. */
export function ItemName(p: { name: string; quality?: number | null; icon?: string | null; size?: number; onClick?: () => void }) {
  const q = p.quality;
  return (
    <span class="item-name" {...(p.onClick ? link(p.onClick) : {})} style={p.onClick ? { cursor: "pointer" } : undefined}>
      {p.icon !== undefined && <ItemIcon icon={p.icon} quality={q} size={p.size ?? 22} />}
      {q !== null && q !== undefined && q !== 1 && p.icon === undefined && <span class="gem" style={{ background: Fmt.qualityColor(q) }} title={Fmt.quality(q)} />}
      <span class="n">{p.name}</span>
    </span>
  );
}

export function Chip(p: { text: string; color?: string; title?: string }) {
  return (
    <span class="chip" style={{ color: p.color ?? "var(--gold)" }} title={p.title}>
      {p.text}
    </span>
  );
}

export function WarningChips(p: { codes: string[] }) {
  return (
    <span class="row" style={{ gap: "4px" }}>
      {p.codes
        .filter((c) => c !== "estimated_prices")
        .map((c) => (
          <Chip key={c} text={Fmt.warning(c)} color="var(--caution)" />
        ))}
    </span>
  );
}

/**
 * A field for gold amounts (`250`, `250g`, `12g 50s`, `1,5g`). `onChange`
 * gets the amount once Enter is pressed or the field is left, or at each
 * letter with `live` (a form whose button waits for the amount). A text that
 * is not an amount gives null and `refused`: the last good amount is never
 * kept for it. While one is typed the field says what it understood
 * (`= 250g`); left, it is written that way.
 */
/** `onEnter`: Enter on an amount that can be read; `onLeave`: the field left with one. */
export function MoneyField(p: { value: number | null; onChange: (v: number | null, refused: boolean) => void; placeholder?: string; width?: number; onEnter?: () => void; onLeave?: () => void; label?: string; live?: boolean }) {
  const [text, setText] = useState(p.value !== null ? Fmt.exactCoins(p.value) : "");
  const [bad, setBad] = useState(false);
  const said = Fmt.understoodAs(text);
  const read = (typed: string): { v: number | null; refused: boolean } => {
    const v = Fmt.parseMoney(typed);
    return { v, refused: v === null && typed.trim() !== "" };
  };
  /** True when the text is an amount (or empty). */
  const commit = (): boolean => {
    const { v, refused } = read(text);
    setBad(refused);
    p.onChange(v, refused);
    return !refused;
  };
  return (
    <span class="money-field">
      <input
        type="text"
        value={text}
        placeholder={p.placeholder}
        // (What was understood stands at the field's end: the text stops before it.)
        style={{ width: `${p.width ?? 140}px`, borderColor: bad ? "var(--loss)" : undefined, paddingRight: said ? `calc(${said.length + 2} * 0.45rem + 10px)` : undefined }}
        title={L("Esempi: 250g, 12g 50s, 1,5g", "Examples: 250g, 12g 50s, 1.5g")}
        aria-label={p.label ?? p.placeholder}
        aria-invalid={bad}
        onInput={(e) => {
          const typed = (e.target as HTMLInputElement).value;
          setText(typed);
          if (!p.live) return;
          const { v, refused } = read(typed);
          if (!refused) setBad(false);
          p.onChange(v, refused);
        }}
        onBlur={() => {
          if (!commit()) return;
          const { v } = read(text);
          if (v !== null) setText(Fmt.exactCoins(v));
          p.onLeave?.();
        }}
        onKeyDown={(e) => {
          if (e.key === "Enter" && commit()) p.onEnter?.();
        }}
      />
      <span class="money-said" aria-live="polite">
        {said && `= ${said}`}
      </span>
    </span>
  );
}

/** A pause this long after the last key: what is typed is taken (ms). */
const TYPED_AFTER = 600;

/**
 * A budget the page works with as it is typed, a moment after the last key
 * (at once on Enter or on leaving the field): no button. An amount that
 * cannot be read changes nothing: none would be all the gold.
 */
export function BudgetField(p: { value: number | null; onBudget: (v: number | null) => void; placeholder: string; label: string; width?: number }) {
  const typed = useRef(p.value);
  const wait = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  useEffect(() => () => clearTimeout(wait.current), []);
  const take = () => {
    clearTimeout(wait.current);
    p.onBudget(typed.current);
  };
  return (
    <MoneyField
      value={p.value}
      live
      placeholder={p.placeholder}
      label={p.label}
      width={p.width}
      onChange={(v, refused) => {
        clearTimeout(wait.current);
        if (refused) return;
        typed.current = v;
        wait.current = setTimeout(take, TYPED_AFTER);
      }}
      onEnter={take}
      onLeave={take}
    />
  );
}

export function Segmented<T extends string | number>(p: { value: T; options: { value: T; label: string }[]; onChange: (v: T) => void; title?: string }) {
  const row = useContext(RowLabel);
  return (
    <div class="segmented" title={p.title} role="radiogroup" aria-labelledby={p.title ? undefined : row}>
      {p.options.map((o) => (
        <button key={String(o.value)} class={o.value === p.value ? "on" : ""} role="radio" aria-checked={o.value === p.value} onClick={() => p.onChange(o.value)}>
          {o.label}
        </button>
      ))}
    </div>
  );
}

/** The label of the setting a control is for, for the ones that carry none of their own ([SettingRow]). */
const RowLabel = createContext<string | undefined>(undefined);

export function Toggle(p: { checked: boolean; onChange: (v: boolean) => void; label?: ComponentChildren; disabled?: boolean }) {
  const row = useContext(RowLabel);
  return (
    <label class="toggle">
      <input type="checkbox" aria-labelledby={p.label ? undefined : row} checked={p.checked} disabled={p.disabled} onChange={(e) => p.onChange((e.target as HTMLInputElement).checked)} />
      {p.label && <span>{p.label}</span>}
    </label>
  );
}

export function Select<T extends string | number>(p: { value: T; options: { value: T; label: string }[]; onChange: (v: T) => void; width?: number; title?: string }) {
  const row = useContext(RowLabel);
  return (
    <select
      value={String(p.value)}
      title={p.title}
      aria-labelledby={p.title ? undefined : row}
      style={p.width ? { width: `${p.width}px` } : undefined}
      onChange={(e) => {
        const raw = (e.target as HTMLSelectElement).value;
        const found = p.options.find((o) => String(o.value) === raw);
        if (found) p.onChange(found.value);
      }}
    >
      {p.options.map((o) => (
        <option key={String(o.value)} value={String(o.value)}>
          {o.label}
        </option>
      ))}
    </select>
  );
}

/**
 * A page's sections, as underlined tabs; `help` is the "?" of the tab shown,
 * `trailing` sits at the right of the row (filters, pickers).
 */
export function Tabs<T extends string>(p: { value: T; tabs: { value: T; label: string; title?: string }[]; onChange: (v: T) => void; class?: string; help?: ComponentChildren; trailing?: ComponentChildren }) {
  return (
    <div class={`tabs ${p.class ?? ""}`} role="tablist">
      {p.tabs.map((t) => (
        <button key={t.value} class={t.value === p.value ? "on" : ""} role="tab" aria-selected={t.value === p.value} title={t.title} onClick={() => p.onChange(t.value)}>
          {t.label}
        </button>
      ))}
      {p.help && (
        <span class="tabs-help">
          <HelpTip>{p.help}</HelpTip>
        </span>
      )}
      {p.trailing && <div class="tabs-trailing">{p.trailing}</div>}
    </div>
  );
}

/**
 * An item's name, with the items that hold what is typed offered under the
 * field (the engine's search, asked once typing pauses). `onChange` gets the
 * text, the item picked and the names found (null: not known yet).
 */
export function ItemField(p: { id: string; value: string; maxLength?: number; onChange: (text: string, picked: ItemPick | null) => void; onFound: (found: ItemPick[] | null) => void }) {
  const [found, setFound] = useState<ItemPick[]>([]);
  const [open, setOpen] = useState(false);
  const [on, setOn] = useState(-1);
  const input = useRef<HTMLInputElement>(null);
  const picked = useRef<string | null>(null);
  useEffect(() => input.current?.focus(), []);
  // (The list is shorter than eight names: the one the arrows are on shows.)
  useEffect(() => {
    if (on >= 0) document.getElementById(`${p.id}-${on}`)?.scrollIntoView({ block: "nearest" });
  }, [on]);
  useEffect(() => {
    const text = p.value.trim();
    // (The name just picked is not searched again.)
    if (picked.current === text && text) return;
    picked.current = null;
    p.onFound(null);
    setOn(-1);
    if (text.length < 2) return setFound([]);
    let live = true;
    const wait = setTimeout(async () => {
      const rows = await engine.findItems(text, 8).catch(() => null);
      if (!live) return;
      setFound(rows ?? []);
      p.onFound(rows);
    }, 150);
    return () => {
      live = false;
      clearTimeout(wait);
    };
  }, [p.value]);
  const pick = (i: ItemPick) => {
    picked.current = i.name;
    p.onChange(i.name, i);
    setOpen(false);
    setFound([]);
  };
  const shown = open && found.length > 0;
  return (
    <div class="item-field" onFocusOut={() => setOpen(false)}>
      <input
        id={p.id}
        ref={input}
        type="text"
        maxLength={p.maxLength}
        value={p.value}
        autocomplete="off"
        role="combobox"
        aria-autocomplete="list"
        aria-expanded={shown}
        aria-controls={`${p.id}-list`}
        aria-activedescendant={shown && on >= 0 ? `${p.id}-${on}` : undefined}
        onInput={(e) => {
          p.onChange((e.target as HTMLInputElement).value, null);
          setOpen(true);
        }}
        onKeyDown={(e) => {
          if (e.key === "ArrowDown" || e.key === "ArrowUp") {
            if (!found.length) return;
            e.preventDefault();
            setOpen(true);
            const step = e.key === "ArrowDown" ? 1 : -1;
            setOn((n) => (n < 0 && step < 0 ? found.length - 1 : (n + step + found.length) % found.length));
          } else if (e.key === "Enter" && shown && on >= 0) {
            e.preventDefault();
            pick(found[on]);
          } else if (e.key === "Escape" && shown) {
            // (The list closes, the form stays.)
            e.stopPropagation();
            setOpen(false);
          }
        }}
      />
      {shown && (
        <div class="item-list" id={`${p.id}-list`} role="listbox" aria-label={L("Oggetti", "Items")}>
          {found.map((i, n) => (
            <div key={i.item_id} id={`${p.id}-${n}`} class={n === on ? "on" : ""} role="option" aria-selected={n === on} onMouseMove={() => setOn(n)} onMouseDown={(e) => (e.preventDefault(), pick(i))}>
              <ItemIcon icon={i.icon} quality={i.quality} size={18} />
              <ItemName name={i.name} quality={i.quality} />
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

export function Spinner() {
  return <span class="spinner" aria-label={L("Caricamento", "Loading")} />;
}

const FOCUSABLE = 'button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex="0"]';

let dialogSeq = 0;
/** The dialogs open now, the one in front last. */
export const openDialogs: string[] = [];

/**
 * A modal dialog; Escape and a click outside close it (Escape the one in
 * front alone: an error over a form leaves the form). The keyboard goes
 * into it when it opens, Tab stays inside it, and it goes back to where it
 * was when it closes; its heading is its name for a screen reader.
 */
export function Dialog(p: { onClose: () => void; children: ComponentChildren; wide?: boolean }) {
  const ref = useRef<HTMLDivElement>(null);
  const [id] = useState(() => `dialog-${++dialogSeq}`);
  const [name, setName] = useState<string | undefined>(undefined);
  useLayoutEffect(() => {
    openDialogs.push(id);
    return () => void openDialogs.splice(openDialogs.indexOf(id), 1);
  }, []);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.key !== "Escape" || openDialogs[openDialogs.length - 1] !== id) return;
      // (The one behind is in front as soon as this one is gone: the same
      // Escape is not for it.)
      e.stopImmediatePropagation();
      p.onClose();
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, [p.onClose]);
  useLayoutEffect(() => {
    const box = ref.current;
    if (!box) return;
    const before = document.activeElement as HTMLElement | null;
    const heading = box.querySelector("h1, h2, h3");
    if (heading) {
      heading.id ||= id;
      setName(heading.id);
    }
    // A field that asked for it (autofocus) keeps the keyboard.
    if (!box.contains(document.activeElement)) box.focus({ preventScroll: true });
    return () => {
      if (before?.isConnected) before.focus({ preventScroll: true });
    };
  }, []);
  const tab = (e: KeyboardEvent) => {
    const box = ref.current;
    if (e.key !== "Tab" || !box) return;
    const all = [...box.querySelectorAll<HTMLElement>(FOCUSABLE)].filter((x) => x.offsetParent !== null);
    if (all.length === 0) return e.preventDefault();
    const at = document.activeElement;
    const edge = e.shiftKey ? at === all[0] || at === box : at === all[all.length - 1];
    if (!edge) return;
    e.preventDefault();
    all[e.shiftKey ? all.length - 1 : 0].focus();
  };
  return (
    <div class="overlay" onMouseDown={(e) => e.target === e.currentTarget && p.onClose()}>
      <div class={`card dialog ${p.wide ? "wide" : ""}`} ref={ref} role="dialog" aria-modal="true" aria-labelledby={name} tabIndex={-1} onKeyDown={tab}>
        {p.children}
      </div>
    </div>
  );
}

/** A bar for a share (0 to 1). */
export function Bar(p: { value: number; color?: string }) {
  return (
    <div class="bar-track">
      <div class="bar-fill" style={{ width: `${Math.max(0, Math.min(1, p.value)) * 100}%`, background: p.color }} />
    </div>
  );
}

export interface Column<T> {
  key: string;
  title: string;
  num?: boolean;
  width?: number;
  sort?: (a: T, b: T) => number;
  render: (row: T) => ComponentChildren;
  help?: string;
}

/** The row the keyboard goes to from `row`: the next, the one before, the first, the last. */
function rowAt(row: HTMLElement, key: string): Element | null | undefined {
  switch (key) {
    case "ArrowDown":
      return row.nextElementSibling;
    case "ArrowUp":
      return row.previousElementSibling;
    case "Home":
      return row.parentElement?.firstElementChild;
    case "End":
      return row.parentElement?.lastElementChild;
    default:
      return undefined;
  }
}

interface RowProps<T> {
  row: T;
  columns: Column<T>[];
  click: boolean;
  selected: boolean;
  /** The row Tab stops at. */
  stop: boolean;
  open: (r: T) => void;
  reach: (r: T) => void;
}

/**
 * A row, drawn again only when what it shows changes: choosing one, or
 * going down with the arrows, redraws two rows, not five hundred.
 */
class TableRow<T> extends Component<RowProps<T>> {
  shouldComponentUpdate(n: RowProps<T>) {
    const p = this.props;
    return n.row !== p.row || n.columns !== p.columns || n.click !== p.click || n.selected !== p.selected || n.stop !== p.stop;
  }

  render(p: RowProps<T>) {
    const onKey = (e: KeyboardEvent) => {
      const row = e.currentTarget as HTMLElement;
      // (A link or a button inside the row answers its own keys.)
      if (e.target !== row) return;
      const to = rowAt(row, e.key);
      if (to === undefined && e.key !== "Enter" && e.key !== " ") return;
      e.preventDefault();
      if (to === undefined) p.open(p.row);
      else (to as HTMLElement | null)?.focus();
    };
    return (
      <tr
        class={`${p.click ? "click" : ""} ${p.selected ? "selected" : ""}`}
        tabIndex={p.click ? (p.stop ? 0 : -1) : undefined}
        onClick={() => p.open(p.row)}
        onFocus={p.click ? () => p.reach(p.row) : undefined}
        onKeyDown={p.click ? onKey : undefined}
      >
        {p.columns.map((c) => (
          <td key={c.key} class={c.num ? "num" : ""}>
            {c.render(p.row)}
          </td>
        ))}
      </tr>
    );
  }
}

/** Rows a table draws at once (more than a window shows), and how many it adds in each of the next frames. */
const FIRST_ROWS = 60;
const MORE_ROWS = 110;

/**
 * A table with sortable columns and clickable rows. From the keyboard: Tab
 * reaches the column headings (Enter sorts) and one row, the arrows, Home
 * and End move between the rows, Enter opens the one it is on. A long one
 * shows its first rows at once and the others in the next frames.
 */
export function Table<T>(p: { name?: string; rows: T[]; columns: Column<T>[]; rowKey: (r: T) => string | number; onRow?: (r: T) => void; selected?: string | number | null; initialSort?: { key: string; desc?: boolean }; maxHeight?: string; empty?: ComponentChildren }) {
  const [sort, setSort] = useKept<{ key: string; desc: boolean } | null>(`sort:${p.name ?? ""}:${p.columns.map((c) => c.key).join()}`, p.initialSort ? { key: p.initialSort.key, desc: !!p.initialSort.desc } : null);
  const [at, setAt] = useState<string | number | null>(null);
  let rows = p.rows;
  const col = sort && p.columns.find((c) => c.key === sort.key);
  if (col?.sort) {
    rows = [...rows].sort(col.sort);
    if (sort!.desc) rows.reverse();
  }
  const sortBy = (c: Column<T>) => c.sort && setSort(sort?.key === c.key ? { key: c.key, desc: !sort.desc } : { key: c.key, desc: !!c.num });
  // The one row Tab stops at: the last the keyboard was on, else the one chosen, else the first.
  const keys = p.onRow ? rows.map(p.rowKey) : [];
  const stop = [at, p.selected ?? null].find((k) => k !== null && keys.includes(k)) ?? keys[0];
  // (What the page does with a row now, for the rows not drawn again.)
  const now = useRef(p);
  now.current = p;
  const [acts] = useState(() => ({ open: (r: T) => now.current.onRow?.(r), reach: (r: T) => setAt(now.current.rowKey(r)) }));
  const [drawn, setDrawn] = useState(FIRST_ROWS);
  useEffect(() => {
    if (drawn >= rows.length) return;
    const id = requestAnimationFrame(() => setDrawn(drawn + MORE_ROWS));
    return () => cancelAnimationFrame(id);
  }, [drawn, rows.length]);
  return (
    <div class="table-wrap" style={p.maxHeight ? { maxHeight: p.maxHeight } : undefined}>
      <table class="data">
        <thead>
          <tr>
            {p.columns.map((c) => (
              <th
                key={c.key}
                class={`${c.num ? "num" : ""} ${c.sort ? "sortable" : ""}`}
                style={c.width ? { width: `${c.width}px` } : undefined}
                title={c.help}
                aria-sort={c.sort ? (sort?.key !== c.key ? "none" : sort.desc ? "descending" : "ascending") : undefined}
                tabIndex={c.sort ? 0 : undefined}
                onClick={() => sortBy(c)}
                onKeyDown={(e) => {
                  if (!c.sort || (e.key !== "Enter" && e.key !== " ")) return;
                  e.preventDefault();
                  sortBy(c);
                }}
              >
                {c.title}
                {sort?.key === c.key ? (sort.desc ? " ↓" : " ↑") : ""}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.slice(0, drawn).map((r) => {
            const k = p.rowKey(r);
            return <TableRow key={k} row={r} columns={p.columns} click={!!p.onRow} selected={p.selected === k} stop={k === stop} open={acts.open} reach={acts.reach} />;
          })}
        </tbody>
      </table>
      {rows.length === 0 && p.empty}
    </div>
  );
}

export const byNum =
  <T,>(f: (r: T) => number | null | undefined) =>
  (a: T, b: T) =>
    (f(a) ?? -Infinity) - (f(b) ?? -Infinity);

export const byText =
  <T,>(f: (r: T) => string) =>
  (a: T, b: T) =>
    f(a).localeCompare(f(b), locale());

// ------------------------------------------------------------ help and state

/** Plain strings become paragraphs; anything else is shown as given. */
function paragraphs(c: ComponentChildren): ComponentChildren {
  if (typeof c === "string") return <p>{c}</p>;
  if (Array.isArray(c) && c.every((x) => typeof x === "string")) return (c as string[]).map((t, i) => <p key={i}>{t}</p>);
  return c;
}

let helpSeq = 0;

/**
 * A "?" that opens the longer explanation in a popover under it: a click
 * opens and closes it, as do Escape and a click outside. The popover is drawn
 * over the page, so no card or table clips it.
 */
export function HelpTip(p: { children: ComponentChildren; label?: string }) {
  const [open, setOpen] = useState(false);
  const [pos, setPos] = useState<{ left: number; top: number; flipped: boolean } | null>(null);
  const btn = useRef<HTMLButtonElement>(null);
  const pop = useRef<HTMLDivElement>(null);
  const [id] = useState(() => `help-${++helpSeq}`);

  const place = () => {
    const r = btn.current?.getBoundingClientRect();
    if (!r) return;
    const left = Math.max(8, Math.min(r.left - 8, window.innerWidth - 348));
    setPos({ left, top: r.bottom + 6, flipped: false });
  };
  // Above the "?" when there is no room under it.
  useLayoutEffect(() => {
    if (!open || !pos || pos.flipped || !pop.current || !btn.current) return;
    const h = pop.current.offsetHeight;
    const r = btn.current.getBoundingClientRect();
    if (pos.top + h > window.innerHeight - 8 && r.top - h - 6 > 8) setPos({ ...pos, top: r.top - h - 6, flipped: true });
  }, [open, pos]);
  // Listening from the moment it opens (a layout effect: no frame in between).
  useLayoutEffect(() => {
    if (!open) return;
    const outside = (e: MouseEvent) => {
      const t = e.target as Node;
      if (btn.current?.contains(t) || pop.current?.contains(t)) return;
      setOpen(false);
    };
    const key = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      e.stopPropagation();
      setOpen(false);
      btn.current?.focus();
    };
    const away = (e: Event) => {
      if (pop.current && e.target instanceof Node && pop.current.contains(e.target)) return;
      setOpen(false);
    };
    window.addEventListener("mousedown", outside);
    window.addEventListener("keydown", key, true);
    window.addEventListener("resize", away);
    document.addEventListener("scroll", away, true);
    return () => {
      window.removeEventListener("mousedown", outside);
      window.removeEventListener("keydown", key, true);
      window.removeEventListener("resize", away);
      document.removeEventListener("scroll", away, true);
    };
  }, [open]);

  return (
    <>
      <button
        type="button"
        ref={btn}
        class="set-help-btn"
        aria-expanded={open}
        aria-controls={open ? id : undefined}
        aria-label={p.label ?? L("Spiegazione", "Explanation")}
        title={open ? undefined : (p.label ?? L("Spiegazione", "Explanation"))}
        onClick={(e) => {
          e.stopPropagation();
          if (!open) place();
          setOpen(!open);
        }}
      >
        <CircleQuestionMark size={14} />
      </button>
      {open &&
        pos &&
        createPortal(
          <div id={id} ref={pop} role="note" class="card set-pop" style={{ left: `${pos.left}px`, top: `${pos.top}px` }}>
            {paragraphs(p.children)}
          </div>,
          document.body,
        )}
    </>
  );
}

export type Tone = "ok" | "warn" | "err" | "off" | "gold";

const TONE_ICON: Record<Tone, LucideIcon> = { ok: CircleCheck, warn: CircleExclamationPoint, err: CircleX, off: CircleDashed, gold: Download };

/** A state as a chip: green ok, amber attention, red broken, grey not set, gold news. */
export function StatusChip(p: { tone: Tone; text: string; title?: string }) {
  const Icon = TONE_ICON[p.tone];
  return (
    <span class={`chip tone-${p.tone}`} title={p.title}>
      <Icon size={12} />
      {p.text}
    </span>
  );
}

/** The icon of a tone, for status strips. */
export function ToneIcon(p: { tone: Tone; size?: number }) {
  const Icon = TONE_ICON[p.tone];
  return <Icon size={p.size ?? 18} class={`tone-${p.tone}`} />;
}

// -------------------------------------------------------------- value fields

/**
 * A number typed in place, with its unit: committed on Enter or when the
 * field is left, kept within [min, max] and on the step; ↑ and ↓ step it.
 * Text that is not a number turns the border red and goes back on leaving.
 */
export function NumberField(p: { value: number; min: number; max: number; step: number; unit?: string; decimals?: number; onCommit: (v: number) => void; disabled?: boolean; label?: string }) {
  const digits = p.decimals ?? 0;
  const show = (v: number) => v.toLocaleString(locale(), { minimumFractionDigits: digits, maximumFractionDigits: digits, useGrouping: false });
  const [text, setText] = useState(show(p.value));
  const [focused, setFocused] = useState(false);
  const [bad, setBad] = useState(false);
  useEffect(() => {
    if (!focused) setText(show(p.value));
  }, [p.value, focused, locale()]);
  const parse = (t: string): number | null => {
    const s = t.trim().replace(/\s/g, "").replace(",", ".");
    return /^-?\d+(\.\d+)?$/.test(s) ? Number(s) : /^-?\.\d+$/.test(s) ? Number(s) : null;
  };
  const fit = (v: number) => {
    const stepped = p.min + Math.round((v - p.min) / p.step) * p.step;
    const clamped = Math.min(p.max, Math.max(p.min, stepped));
    return Number(clamped.toFixed(Math.max(digits, 4)));
  };
  const commit = (v: number) => {
    const next = fit(v);
    setText(show(next));
    setBad(false);
    if (next !== p.value) p.onCommit(next);
  };
  return (
    <div class="set-num">
      <input
        type="text"
        inputMode="decimal"
        aria-label={p.label}
        value={text}
        disabled={p.disabled}
        style={bad ? { borderColor: "var(--loss)" } : undefined}
        onFocus={() => setFocused(true)}
        onInput={(e) => {
          const t = (e.target as HTMLInputElement).value;
          setText(t);
          setBad(parse(t) === null);
        }}
        onBlur={() => {
          setFocused(false);
          const v = parse(text);
          if (v === null) {
            setText(show(p.value));
            setBad(false);
          } else commit(v);
        }}
        onKeyDown={(e) => {
          if (e.key === "Enter") {
            const v = parse(text);
            if (v !== null) commit(v);
          } else if (e.key === "ArrowUp" || e.key === "ArrowDown") {
            e.preventDefault();
            const v = parse(text) ?? p.value;
            commit(v + (e.key === "ArrowUp" ? p.step : -p.step));
          }
        }}
      />
      {p.unit && <span class="unit">{p.unit}</span>}
    </div>
  );
}

/** A slider with its value beside it: shown while dragging, committed on release. */
export function SliderField(p: { value: number; min: number; max: number; step?: number; format: (v: number) => string; onCommit: (v: number) => void; disabled?: boolean; label?: string }) {
  const [live, setLive] = useState<number | null>(null);
  const v = live ?? p.value;
  return (
    <div class="set-slider">
      <input
        type="range"
        aria-label={p.label}
        min={p.min}
        max={p.max}
        step={p.step ?? 0.01}
        value={v}
        disabled={p.disabled}
        onInput={(e) => setLive(Number((e.target as HTMLInputElement).value))}
        onChange={(e) => {
          const next = Number((e.target as HTMLInputElement).value);
          setLive(null);
          if (next !== p.value) p.onCommit(next);
        }}
      />
      <span class="num">{p.format(v)}</span>
    </div>
  );
}

/** A button that shows or hides more; `inline` is the small link of a row. */
export function Disclosure(p: { title: string; summary?: string; open: boolean; onToggle: (open: boolean) => void; children?: ComponentChildren; inline?: boolean }) {
  if (p.inline) {
    return (
      <button type="button" class="btn link set-disclosure inline" aria-expanded={p.open} onClick={() => p.onToggle(!p.open)}>
        {p.title}
        <ChevronRight size={14} class="chev" />
      </button>
    );
  }
  return (
    <>
      <button type="button" class="set-disclosure" aria-expanded={p.open} onClick={() => p.onToggle(!p.open)}>
        <ChevronRight size={15} class="chev" />
        {p.title}
        {p.summary && <span class="caption set-disclosure-summary">{p.summary}</span>}
      </button>
      {p.open && p.children}
    </>
  );
}

// ------------------------------------------------------------- settings rows

/** A group of settings: its title (and "?") above, its rows in one card. */
export function SettingsGroup(p: { title?: string; help?: ComponentChildren; trailing?: ComponentChildren; footer?: ComponentChildren; children: ComponentChildren }) {
  return (
    <section class="set-group">
      {(p.title || p.trailing) && (
        <div class="set-group-head">
          {p.title && <div class="panel-title">{p.title}</div>}
          {p.help && <HelpTip>{p.help}</HelpTip>}
          <div class="grow" />
          {p.trailing}
        </div>
      )}
      <div class="card set-card">
        {p.children}
        {p.footer && <div class="set-footer">{p.footer}</div>}
      </div>
    </section>
  );
}

let rowSeq = 0;

/** One setting: label (with "?") and a one-line helper on the left, the control on the right. */
export function SettingRow(p: { label: ComponentChildren; help?: ComponentChildren; helper?: ComponentChildren; helperTone?: "caution"; helperTitle?: string; children?: ComponentChildren; below?: ComponentChildren }) {
  const [id] = useState(() => `setting-${++rowSeq}`);
  return (
    <div class="set-row-wrap">
      <div class="set-row">
        <div style={{ minWidth: 0 }}>
          <div class="set-label">
            <span id={id}>{p.label}</span>
            {p.help && <HelpTip>{p.help}</HelpTip>}
          </div>
          {p.helper && (
            <div class={`set-helper ${p.helperTone ?? ""}`} title={p.helperTitle ?? (typeof p.helper === "string" ? p.helper : undefined)}>
              {p.helper}
            </div>
          )}
        </div>
        <div class="set-control">
          <RowLabel.Provider value={id}>{p.children}</RowLabel.Provider>
        </div>
      </div>
      {p.below}
    </div>
  );
}

// ------------------------------------------------------------ confirmations

/** Asks before something is deleted: Cancel, and the red button that deletes. */
export function Confirm(p: { title: string; body: ComponentChildren; confirm: string; onConfirm: () => void; onClose: () => void }) {
  return (
    <Dialog onClose={p.onClose}>
      <h2>{p.title}</h2>
      <div>{p.body}</div>
      <div class="row" style={{ justifyContent: "flex-end" }}>
        <button class="btn" autoFocus onClick={p.onClose}>
          {L("Annulla", "Cancel")}
        </button>
        <button
          class="btn destructive"
          onClick={() => {
            p.onClose();
            p.onConfirm();
          }}
        >
          {p.confirm}
        </button>
      </div>
    </Dialog>
  );
}

/** A row's "…" menu: rarer and destructive actions out of the row's way. */
export function RowMenu(p: { items: { label: string; danger?: boolean; run: () => void }[]; label?: string }) {
  const [open, setOpen] = useState(false);
  const [pos, setPos] = useState<{ right: number; top: number } | null>(null);
  const btn = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    if (!open) return;
    const outside = (e: MouseEvent) => {
      const t = e.target as Node;
      if (btn.current?.contains(t) || menu.current?.contains(t)) return;
      setOpen(false);
    };
    // The keyboard goes into the menu with its opening (drawn at the end of
    // the page) and back to the button with Escape or Tab.
    const entries = () => [...(menu.current?.querySelectorAll("button") ?? [])];
    entries()[0]?.focus({ preventScroll: true });
    const key = (e: KeyboardEvent) => {
      if (e.key === "Escape" || e.key === "Tab") {
        setOpen(false);
        btn.current?.focus({ preventScroll: true });
      } else if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        e.preventDefault();
        const all = entries();
        const at = all.indexOf(document.activeElement as HTMLButtonElement);
        all[(at + (e.key === "ArrowDown" ? 1 : all.length - 1)) % all.length]?.focus();
      }
    };
    const away = () => setOpen(false);
    window.addEventListener("mousedown", outside);
    window.addEventListener("keydown", key);
    document.addEventListener("scroll", away, true);
    return () => {
      window.removeEventListener("mousedown", outside);
      window.removeEventListener("keydown", key);
      document.removeEventListener("scroll", away, true);
    };
  }, [open]);
  return (
    <>
      <button
        ref={btn}
        type="button"
        class="btn icon"
        title={p.label ?? L("Altro", "More")}
        aria-label={p.label ?? L("Altro", "More")}
        aria-haspopup="menu"
        aria-expanded={open}
        onClick={(e) => {
          e.stopPropagation();
          const r = btn.current?.getBoundingClientRect();
          if (r) setPos({ right: window.innerWidth - r.right, top: r.bottom + 4 });
          setOpen(!open);
        }}
      >
        <Ellipsis size={16} />
      </button>
      {open &&
        pos &&
        createPortal(
          <div ref={menu} class="card row-menu" role="menu" style={{ right: `${pos.right}px`, top: `${pos.top}px` }}>
            {p.items.map((it) => (
              <button
                key={it.label}
                role="menuitem"
                class={it.danger ? "danger" : ""}
                onClick={() => {
                  setOpen(false);
                  it.run();
                }}
              >
                {it.label}
              </button>
            ))}
          </div>,
          document.body,
        )}
    </>
  );
}

/** An empty panel's one line, with the link that fixes it. */
export function EmptyLine(p: { text: string; action?: { title: string; run: () => void } }) {
  return (
    <div class="empty-line">
      <span>{p.text}</span>
      {p.action && (
        <button class="btn link" onClick={p.action.run}>
          {p.action.title}
        </button>
      )}
    </div>
  );
}
