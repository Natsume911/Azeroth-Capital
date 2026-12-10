// Building blocks shared by every page, as the Mac app's Components.swift.

import type { ComponentChildren, JSX } from "preact";
import { createPortal } from "preact/compat";
import { useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import { ChevronRight, CircleCheck, CircleDashed, CircleExclamationPoint, CircleQuestionMark, CircleX, Download, Ellipsis, Package } from "lucide-preact";
import type { LucideIcon } from "lucide-preact";
import { L, locale } from "../i18n";
import * as Fmt from "../format";
import type { OutcomeInfo } from "../generated/engine";

/** A KPI tile: label in small caps, large value, optional detail and "?". */
export function MetricTile(p: { title: string; value: ComponentChildren; detail?: ComponentChildren; tint?: string; icon?: LucideIcon; onClick?: () => void; help?: ComponentChildren }) {
  const Icon = p.icon;
  return (
    <div class="card tile" style={p.onClick ? { cursor: "pointer" } : undefined} onClick={p.onClick} title={p.help ? undefined : p.title}>
      <div class="t-title">
        {Icon && <Icon size={12} />}
        <span class="t-title-text">{p.title}</span>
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
export function TileGrid(p: { min?: number; children: ComponentChildren }) {
  return (
    <div class="tiles" style={{ "--tile-min": `${p.min ?? 176}px` } as JSX.CSSProperties}>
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
  let parts: ComponentChildren;
  if (g >= 1000) {
    parts = (
      <>
        {g.toLocaleString(locale())}
        <span class="g">g</span>
      </>
    );
  } else if (g > 0) {
    parts = (
      <>
        {g}
        <span class="g">g</span>
        {s > 0 && (
          <>
            {" "}
            {s}
            <span class="s">s</span>
          </>
        )}
      </>
    );
  } else if (s > 0) {
    parts = (
      <>
        {s}
        <span class="s">s</span>
        {c > 0 && (
          <>
            {" "}
            {c}
            <span class="c">c</span>
          </>
        )}
      </>
    );
  } else {
    parts = (
      <>
        {c}
        <span class="c">c</span>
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

/**
 * What an action is expected to bring (the engine's `OutcomeInfo`), by the
 * rules every page follows: with a band (the house's tables passed) the
 * median and the band, `+4 g (tra 1 e 6)`, with, when the player's own
 * results bear on it, a small tag saying so (`verificato: 24 su 30 nella
 * fascia`), and, with `loss`, how often it loses; without one the mean as
 * the page shows money, with a small tag for why there is no band; with no
 * outcome at all, `fallback` (the figure shown before) and no tag. `stack`
 * puts the second part under the first, aligned right (`start`: left).
 */
export function OutcomeFigure(p: { o: OutcomeInfo | null | undefined; fallback: number; signed?: boolean; loss?: boolean; stack?: boolean; start?: boolean }) {
  const signed = p.signed ?? true;
  const cls = `outcome ${p.stack ? "stack" : ""} ${p.start ? "start" : ""}`;
  const band = Fmt.band(p.o, signed);
  if (band) {
    const loss = p.loss ? Fmt.lossOdds(p.o) : null;
    const own = Fmt.ownTag(p.o);
    return (
      <span class={cls}>
        <span class="num outcome-band" style={signed ? { color: Fmt.signedColor(p.o!.p50) } : undefined}>
          {band}
        </span>
        {(loss || own) && (
          <span class="outcome-sub">
            {loss && <span class="outcome-note">{loss}</span>}
            {own && <span class="outcome-tag">{own}</span>}
          </span>
        )}
      </span>
    );
  }
  const tag = Fmt.evidenceTag(p.o);
  const value = p.o ? p.o.mean : p.fallback;
  return (
    <span class={cls}>
      {signed ? <Money copper={value} signed /> : <Coins copper={value} />}
      {tag && <span class="outcome-tag">{tag}</span>}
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

export function EmptyState(p: { icon?: LucideIcon; title: string; message?: ComponentChildren; action?: { title: string; run: () => void } }) {
  const Icon = p.icon ?? Package;
  return (
    <div class="empty">
      <Icon size={34} strokeWidth={1.5} />
      <div class="e-title">{p.title}</div>
      {p.message && <div class="e-text">{p.message}</div>}
      {p.action && (
        <button class="btn primary" onClick={p.action.run}>
          {p.action.title}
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
    <span class="item-name" onClick={p.onClick} style={p.onClick ? { cursor: "pointer" } : undefined}>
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

/** A field for gold amounts (`250g`, `12g 50s`, `1,5g`). */
export function MoneyField(p: { value: number | null; onChange: (v: number | null) => void; placeholder?: string; width?: number; onEnter?: () => void; label?: string }) {
  const [text, setText] = useState(p.value !== null ? Fmt.money(p.value) : "");
  const [bad, setBad] = useState(false);
  /** True when the text is an amount (or empty). */
  const commit = (): boolean => {
    if (!text.trim()) {
      setBad(false);
      p.onChange(null);
      return true;
    }
    const v = Fmt.parseMoney(text);
    setBad(v === null);
    if (v !== null) p.onChange(v);
    return v !== null;
  };
  return (
    <input
      type="text"
      value={text}
      placeholder={p.placeholder}
      style={{ width: `${p.width ?? 140}px`, borderColor: bad ? "var(--loss)" : undefined }}
      title={L("Esempi: 250g, 12g 50s, 1,5g", "Examples: 250g, 12g 50s, 1.5g")}
      aria-label={p.label ?? p.placeholder}
      onInput={(e) => setText((e.target as HTMLInputElement).value)}
      onBlur={() => void commit()}
      onKeyDown={(e) => {
        if (e.key === "Enter" && commit()) p.onEnter?.();
      }}
    />
  );
}

export function Segmented<T extends string | number>(p: { value: T; options: { value: T; label: string }[]; onChange: (v: T) => void; title?: string }) {
  return (
    <div class="segmented" title={p.title} role="radiogroup">
      {p.options.map((o) => (
        <button key={String(o.value)} class={o.value === p.value ? "on" : ""} role="radio" aria-checked={o.value === p.value} onClick={() => p.onChange(o.value)}>
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Toggle(p: { checked: boolean; onChange: (v: boolean) => void; label?: ComponentChildren; disabled?: boolean }) {
  return (
    <label class="toggle">
      <input type="checkbox" checked={p.checked} disabled={p.disabled} onChange={(e) => p.onChange((e.target as HTMLInputElement).checked)} />
      {p.label && <span>{p.label}</span>}
    </label>
  );
}

export function Select<T extends string | number>(p: { value: T; options: { value: T; label: string }[]; onChange: (v: T) => void; width?: number; title?: string }) {
  return (
    <select
      value={String(p.value)}
      title={p.title}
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

export function Spinner() {
  return <span class="spinner" aria-label={L("Caricamento", "Loading")} />;
}

/** A modal dialog; Escape and a click outside close it. */
export function Dialog(p: { onClose: () => void; children: ComponentChildren; wide?: boolean }) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const key = (e: KeyboardEvent) => e.key === "Escape" && p.onClose();
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, [p.onClose]);
  return (
    <div class="overlay" onMouseDown={(e) => e.target === e.currentTarget && p.onClose()}>
      <div class={`card dialog ${p.wide ? "wide" : ""}`} ref={ref} role="dialog" aria-modal="true">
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

/** A table with sortable columns and clickable rows. */
export function Table<T>(p: { rows: T[]; columns: Column<T>[]; rowKey: (r: T) => string | number; onRow?: (r: T) => void; selected?: string | number | null; initialSort?: { key: string; desc?: boolean }; maxHeight?: string; empty?: ComponentChildren }) {
  const [sort, setSort] = useState<{ key: string; desc: boolean } | null>(p.initialSort ? { key: p.initialSort.key, desc: !!p.initialSort.desc } : null);
  let rows = p.rows;
  const col = sort && p.columns.find((c) => c.key === sort.key);
  if (col?.sort) {
    rows = [...rows].sort(col.sort);
    if (sort!.desc) rows.reverse();
  }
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
                onClick={() => c.sort && setSort(sort?.key === c.key ? { key: c.key, desc: !sort.desc } : { key: c.key, desc: !!c.num })}
              >
                {c.title}
                {sort?.key === c.key ? (sort.desc ? " ↓" : " ↑") : ""}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => {
            const k = p.rowKey(r);
            return (
              <tr key={k} class={`${p.onRow ? "click" : ""} ${p.selected === k ? "selected" : ""}`} onClick={() => p.onRow?.(r)}>
                {p.columns.map((c) => (
                  <td key={c.key} class={c.num ? "num" : ""}>
                    {c.render(r)}
                  </td>
                ))}
              </tr>
            );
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

/** One setting: label (with "?") and a one-line helper on the left, the control on the right. */
export function SettingRow(p: { label: ComponentChildren; help?: ComponentChildren; helper?: ComponentChildren; helperTone?: "caution"; helperTitle?: string; children?: ComponentChildren; below?: ComponentChildren }) {
  return (
    <div class="set-row-wrap">
      <div class="set-row">
        <div style={{ minWidth: 0 }}>
          <div class="set-label">
            {p.label}
            {p.help && <HelpTip>{p.help}</HelpTip>}
          </div>
          {p.helper && (
            <div class={`set-helper ${p.helperTone ?? ""}`} title={p.helperTitle ?? (typeof p.helper === "string" ? p.helper : undefined)}>
              {p.helper}
            </div>
          )}
        </div>
        <div class="set-control">{p.children}</div>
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
    const key = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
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
