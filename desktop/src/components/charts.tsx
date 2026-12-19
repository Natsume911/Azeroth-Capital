// Charts drawn as SVG, as the Mac app's Swift Charts: lines over time, a
// band for a forecast's uncertainty, rules for moments (now, an event), a
// crosshair that reads the values under the pointer.

import type { ComponentChildren } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import { locale } from "../i18n";

export interface Point {
  x: number; // unix seconds
  y: number;
}

export interface Series {
  name: string;
  points: Point[];
  color: string;
  dashed?: boolean;
  width?: number;
  /** Shade the area under the line. */
  area?: boolean;
  /** The crosshair's line for the point nearest the pointer (its index), in place of the name and the value. */
  tip?: (i: number) => string;
  /** In the crosshair only while the pointer is within the series' own time span. */
  bounded?: boolean;
}

export interface Band {
  name: string;
  points: { x: number; lo: number; hi: number }[];
  color: string;
  opacity?: number;
}

export interface Rule {
  x: number;
  label?: string;
  color?: string;
}

function useWidth(): [preact.RefObject<HTMLDivElement>, number] {
  const ref = useRef<HTMLDivElement>(null);
  const [w, setW] = useState(600);
  useEffect(() => {
    if (!ref.current) return;
    const ro = new ResizeObserver((e) => setW(Math.max(120, Math.floor(e[0].contentRect.width))));
    ro.observe(ref.current);
    return () => ro.disconnect();
  }, []);
  return [ref, w];
}

function niceTicks(lo: number, hi: number, count: number): number[] {
  if (!(hi > lo)) return [lo];
  const raw = (hi - lo) / count;
  const mag = Math.pow(10, Math.floor(Math.log10(raw)));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * mag).find((s) => s >= raw) ?? raw;
  const out: number[] = [];
  for (let v = Math.ceil(lo / step) * step; v <= hi + step * 1e-9; v += step) out.push(v);
  return out;
}

const dayFmt = () => new Intl.DateTimeFormat(locale(), { day: "numeric", month: "short" });
const hourFmt = () => new Intl.DateTimeFormat(locale(), { hour: "2-digit", minute: "2-digit" });

/** Lines over time with optional bands and rules. */
export function TimeChart(p: { series: Series[]; bands?: Band[]; rules?: Rule[]; height?: number; yFormat: (v: number) => string; yZero?: boolean; legend?: boolean }) {
  const [ref, width] = useWidth();
  const [hover, setHover] = useState<number | null>(null);
  const height = p.height ?? 240;
  const pad = { l: 64, r: 14, t: 12, b: 26 };
  const xs: number[] = [];
  const ys: number[] = [];
  p.series.forEach((s) => s.points.forEach((q) => (xs.push(q.x), ys.push(q.y))));
  p.bands?.forEach((b) => b.points.forEach((q) => (xs.push(q.x), ys.push(q.lo, q.hi))));
  if (xs.length < 2) return <div ref={ref} style={{ height }} />;
  const x0 = Math.min(...xs);
  const x1 = Math.max(...xs);
  let y0 = Math.min(...ys);
  let y1 = Math.max(...ys);
  if (p.yZero) y0 = Math.min(0, y0);
  if (y1 === y0) {
    y1 += 1;
    y0 -= 1;
  }
  const yPad = (y1 - y0) * 0.08;
  y1 += yPad;
  if (!p.yZero || y0 < 0) y0 -= yPad;
  const W = width - pad.l - pad.r;
  const H = height - pad.t - pad.b;
  const sx = (x: number) => pad.l + ((x - x0) / Math.max(1, x1 - x0)) * W;
  const sy = (y: number) => pad.t + H - ((y - y0) / (y1 - y0)) * H;
  const yTicks = niceTicks(y0, y1, 4);
  const spanDays = (x1 - x0) / 86_400;
  const xTickCount = Math.max(2, Math.min(7, Math.floor(W / 110)));
  const xTicks = Array.from({ length: xTickCount }, (_, i) => x0 + ((x1 - x0) * i) / (xTickCount - 1));
  const xLabel = (x: number) => (spanDays <= 2 ? hourFmt() : dayFmt()).format(new Date(x * 1000));
  const path = (pts: Point[]) => pts.map((q, i) => `${i ? "L" : "M"}${sx(q.x).toFixed(1)},${sy(q.y).toFixed(1)}`).join(" ");

  const onMove = (e: MouseEvent) => {
    const rect = (e.currentTarget as SVGElement).getBoundingClientRect();
    const px = e.clientX - rect.left;
    if (px < pad.l || px > pad.l + W) return setHover(null);
    setHover(x0 + ((px - pad.l) / W) * (x1 - x0));
  };
  const nearest = (pts: Point[], x: number) => pts.reduce((best, q) => (Math.abs(q.x - x) < Math.abs(best.x - x) ? q : best), pts[0]);
  // The series the crosshair reads at `x`: a bounded one only within its span (half a step beyond each end).
  const under = (x: number) =>
    p.series.filter((s) => {
      if (!s.points.length) return false;
      if (!s.bounded) return true;
      const first = s.points[0].x;
      const last = s.points[s.points.length - 1].x;
      const half = s.points.length > 1 ? (last - first) / (s.points.length - 1) / 2 : 0;
      return x >= first - half && x <= last + half;
    });

  return (
    <div ref={ref} style={{ position: "relative" }}>
      <svg width={width} height={height} onMouseMove={onMove} onMouseLeave={() => setHover(null)} role="img">
        {yTicks.map((t) => (
          <g key={t}>
            <line x1={pad.l} x2={pad.l + W} y1={sy(t)} y2={sy(t)} stroke="var(--hairline)" />
            <text x={pad.l - 8} y={sy(t) + 4} text-anchor="end" font-size="10.5" fill="var(--secondary)">
              {p.yFormat(t)}
            </text>
          </g>
        ))}
        {xTicks.map((t, i) => (
          <text key={i} x={sx(t)} y={height - 8} text-anchor={i === 0 ? "start" : i === xTicks.length - 1 ? "end" : "middle"} font-size="10.5" fill="var(--secondary)">
            {xLabel(t)}
          </text>
        ))}
        {p.bands?.map((b) => {
          if (b.points.length < 2) return null;
          const top = b.points.map((q, i) => `${i ? "L" : "M"}${sx(q.x).toFixed(1)},${sy(q.hi).toFixed(1)}`).join(" ");
          const bottom = [...b.points].reverse().map((q) => `L${sx(q.x).toFixed(1)},${sy(q.lo).toFixed(1)}`).join(" ");
          return <path key={b.name} d={`${top} ${bottom} Z`} fill={b.color} opacity={b.opacity ?? 0.16} />;
        })}
        {p.series.map((s) =>
          s.area && s.points.length > 1 ? (
            <path key={`${s.name}-area`} d={`${path(s.points)} L${sx(s.points[s.points.length - 1].x)},${sy(Math.max(y0, 0))} L${sx(s.points[0].x)},${sy(Math.max(y0, 0))} Z`} fill={s.color} opacity={0.12} />
          ) : null,
        )}
        {p.series.map((s) => (
          <path key={s.name} d={path(s.points)} fill="none" stroke={s.color} stroke-width={s.width ?? 1.8} stroke-dasharray={s.dashed ? "5 4" : undefined} stroke-linejoin="round" />
        ))}
        {p.rules?.map((r, i) => (
          <g key={i}>
            <line x1={sx(r.x)} x2={sx(r.x)} y1={pad.t} y2={pad.t + H} stroke={r.color ?? "var(--secondary)"} stroke-dasharray="3 3" />
            {r.label && (
              <text x={sx(r.x) + 4} y={pad.t + 10} font-size="10" fill={r.color ?? "var(--secondary)"}>
                {r.label}
              </text>
            )}
          </g>
        ))}
        {hover !== null && (
          <g>
            <line x1={sx(hover)} x2={sx(hover)} y1={pad.t} y2={pad.t + H} stroke="var(--tertiary)" />
            {under(hover).map((s) => {
              const q = nearest(s.points, hover);
              return <circle key={s.name} cx={sx(q.x)} cy={sy(q.y)} r={3.2} fill={s.color} />;
            })}
          </g>
        )}
      </svg>
      {hover !== null && (
        <div class="card" style={{ position: "absolute", top: "6px", left: `${Math.min(width - 210, Math.max(pad.l, sx(hover) + 10))}px`, padding: "7px 10px", fontSize: "0.71875rem", pointerEvents: "none", minWidth: "150px" }}>
          <div class="muted">{(spanDays <= 2 ? hourFmt() : dayFmt()).format(new Date(hover * 1000))}</div>
          {under(hover).map((s) => {
            const q = nearest(s.points, hover);
            return (
              <div key={s.name} class="row" style={{ gap: "6px" }}>
                <span style={{ width: "8px", height: "8px", borderRadius: "2px", background: s.color }} />
                {s.tip ? (
                  <span class="grow num" style={{ textAlign: "left" }}>
                    {s.tip(s.points.indexOf(q))}
                  </span>
                ) : (
                  <>
                    <span class="grow">{s.name}</span>
                    <span class="num">{p.yFormat(q.y)}</span>
                  </>
                )}
              </div>
            );
          })}
        </div>
      )}
      {p.legend !== false && (
        <div class="row wrap caption" style={{ gap: "14px", marginTop: "4px" }}>
          {p.series.map((s) => (
            <span key={s.name} class="row" style={{ gap: "5px" }}>
              <span style={{ width: "14px", height: "0", borderTop: `2px ${s.dashed ? "dashed" : "solid"} ${s.color}` }} />
              {s.name}
            </span>
          ))}
          {p.bands?.map((b) => (
            <span key={b.name} class="row" style={{ gap: "5px" }}>
              <span style={{ width: "12px", height: "8px", background: b.color, opacity: 0.35, borderRadius: "2px" }} />
              {b.name}
            </span>
          ))}
        </div>
      )}
    </div>
  );
}

/** Horizontal bars with a label and a value on each row. */
export function BarRows(p: { rows: { label: ComponentChildren; value: number; text?: ComponentChildren; color?: string; second?: number; secondColor?: string }[]; max?: number }) {
  const max = p.max ?? Math.max(1e-9, ...p.rows.map((r) => Math.max(r.value, r.second ?? 0)));
  return (
    <div class="col" style={{ gap: "7px" }}>
      {p.rows.map((r, i) => (
        <div key={i} class="row" style={{ gap: "10px" }}>
          <div style={{ width: "92px", flex: "none" }} class="caption">
            {r.label}
          </div>
          <div class="grow col" style={{ gap: "3px" }}>
            <div class="bar-track">
              <div class="bar-fill" style={{ width: `${(Math.max(0, r.value) / max) * 100}%`, background: r.color }} />
            </div>
            {r.second !== undefined && (
              <div class="bar-track" style={{ height: "5px" }}>
                <div class="bar-fill" style={{ width: `${(Math.max(0, r.second) / max) * 100}%`, background: r.secondColor ?? "var(--tertiary)" }} />
              </div>
            )}
          </div>
          <div style={{ width: "120px", flex: "none" }} class="num caption">
            {r.text}
          </div>
        </div>
      ))}
    </div>
  );
}
