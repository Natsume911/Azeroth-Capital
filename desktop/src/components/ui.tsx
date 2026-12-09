// Building blocks shared by every page, as the Mac app's Components.swift.

import type { ComponentChildren, JSX } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import { Package } from "lucide-preact";
import type { LucideIcon } from "lucide-preact";
import { L, locale } from "../i18n";
import * as Fmt from "../format";

/** A KPI tile: label in small caps, large value, optional detail. */
export function MetricTile(p: { title: string; value: ComponentChildren; detail?: ComponentChildren; tint?: string; icon?: LucideIcon; onClick?: () => void }) {
  const Icon = p.icon;
  return (
    <div class="card tile" style={p.onClick ? { cursor: "pointer" } : undefined} onClick={p.onClick} title={p.title}>
      <div class="t-title">
        {Icon && <Icon size={12} />}
        {p.title}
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

/** A titled card. */
export function Panel(p: { title?: string; trailing?: ComponentChildren; children: ComponentChildren; style?: JSX.CSSProperties; class?: string }) {
  return (
    <section class={`card panel ${p.class ?? ""}`} style={p.style}>
      {(p.title || p.trailing) && (
        <div class="panel-head">
          <div class="panel-title">{p.title}</div>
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

/** Copper: coins, or signed and coloured as profit or loss. */
export function Money(p: { copper: number | null | undefined; signed?: boolean }) {
  if (!p.signed) return <Coins copper={p.copper} />;
  const v = p.copper ?? 0;
  return (
    <span class="num" style={{ color: Fmt.signedColor(v) }}>
      {v > 0 ? "+" : ""}
      {Fmt.money(v)}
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
export function MoneyField(p: { value: number | null; onChange: (v: number | null) => void; placeholder?: string; width?: number }) {
  const [text, setText] = useState(p.value !== null ? Fmt.money(p.value) : "");
  const [bad, setBad] = useState(false);
  const commit = () => {
    if (!text.trim()) {
      setBad(false);
      p.onChange(null);
      return;
    }
    const v = Fmt.parseMoney(text);
    setBad(v === null);
    if (v !== null) p.onChange(v);
  };
  return (
    <input
      type="text"
      value={text}
      placeholder={p.placeholder}
      style={{ width: `${p.width ?? 140}px`, borderColor: bad ? "var(--loss)" : undefined }}
      title={L("Esempi: 250g, 12g 50s, 1,5g", "Examples: 250g, 12g 50s, 1.5g")}
      onInput={(e) => setText((e.target as HTMLInputElement).value)}
      onBlur={commit}
      onKeyDown={(e) => e.key === "Enter" && commit()}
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

export function Tabs<T extends string>(p: { value: T; tabs: { value: T; label: string }[]; onChange: (v: T) => void }) {
  return (
    <div class="tabs" role="tablist">
      {p.tabs.map((t) => (
        <button key={t.value} class={t.value === p.value ? "on" : ""} role="tab" aria-selected={t.value === p.value} onClick={() => p.onChange(t.value)}>
          {t.label}
        </button>
      ))}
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
