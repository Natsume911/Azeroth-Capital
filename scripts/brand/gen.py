"""Azeroth Capital brand generator: monogram mark, macOS icon, logotype.

The mark: a Roman "A" (thin left stroke, heavy right stroke) whose peak
breaks out of a coin ring, with a faceted gem in place of the crossbar.
Everything is vector; text is converted to outlines (Cinzel, SIL OFL).
"""
import math
import os
import sys

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.environ.get("BRAND_OUT", os.path.join(HERE, "out"))
os.makedirs(OUT, exist_ok=True)
# Cinzel (SIL OFL 1.1), from the @fontsource/cinzel npm package.
FONT_DIR = os.environ["CINZEL_DIR"]

# ------------------------------------------------------------------ palettes

PALETTES = {
    "midnight": {
        "label": "Midnight & Gold",
        "bg": ("#202B45", "#0D1324", "#05070E"),
        "keyline": "#0E1528",
        "gem": "gold",
    },
    "emerald": {
        "label": "Emerald & Gold",
        "bg": ("#164539", "#08241E", "#020C0A"),
        "keyline": "#0A2620",
        "gem": "gold",
    },
    "obsidian": {
        "label": "Obsidian, Gold & Emerald",
        "bg": ("#24211D", "#100E0C", "#050404"),
        "keyline": "#12100E",
        "gem": "emerald",
    },
}

GOLD = [(0, "#FDF1CB"), (0.26, "#EDD18A"), (0.52, "#CFA757"), (0.78, "#A07836"), (1, "#6E501F")]
GOLD_RING = [(0, "#FFF4D2"), (0.3, "#E6C677"), (0.62, "#B98D44"), (1, "#7A5A24")]
EMERALD = ("#7FE3BF", "#2FA57E", "#17704F", "#0B4130")
GOLD_GEM = ("#FFF8E1", "#F0D592", "#C49A4C", "#8A6428")

# ---------------------------------------------------------------- geometry

CX, CY = 512.0, 520.0          # ring centre (icon canvas 1024)
R, W = 284.0, 25.0             # ring radius (centreline) and width
APEX_Y = CY - R - W / 2 - 26   # the peak breaks out of the ring
FOOT_Y = 700.0
HALF = 150.0                   # half spread of the A at the feet
THIN, THICK = 28.0, 58.0       # horizontal stroke widths (left, right)
SERIF_H = 11.0


def a_geometry():
    s = HALF / (FOOT_Y - APEX_Y)  # dx per dy of the outer edges
    lo, ro = CX - HALF, CX + HALF
    li, ri = lo + THIN, ro - THICK
    # inner apex: intersection of the two inner edges
    d = (ri - li) / (2 * s)
    iy = FOOT_Y - d
    ix = li + s * d
    return s, lo, ro, li, ri, ix, iy


def a_path():
    s, lo, ro, li, ri, ix, iy = a_geometry()
    sl = (lo - 22, lo + THIN + 12)        # left serif
    sr = (ri - 16, ro + 20)               # right serif
    y0, y1 = FOOT_Y - SERIF_H, FOOT_Y
    # Outline clockwise: apex, right outer edge, right serif, right inner
    # edge up to the inner apex, left inner edge down, left serif, back.
    def x_on_right_outer(y):
        return CX + s * (y - APEX_Y)

    def x_on_left_outer(y):
        return CX - s * (y - APEX_Y)

    pts = [
        (CX, APEX_Y),
        (x_on_right_outer(y0), y0),
        (sr[1], y0), (sr[1], y1), (sr[0], y1), (sr[0], y0),
        (ri + s * (y0 - FOOT_Y), y0),
        (ix, iy),
        (li - s * (y0 - FOOT_Y), y0),
        (sl[1], y0), (sl[1], y1), (sl[0], y1), (sl[0], y0),
        (x_on_left_outer(y0), y0),
    ]
    # clearance of the serif corners inside the ring
    inner = R - W / 2
    clear = min(inner - math.hypot(x - CX, y1 - CY) for x in (sl[0], sr[1]))
    if clear < 18:
        sys.exit(f"serifs too close to the ring: {clear:.1f}px")
    return "M" + " L".join(f"{x:.2f},{y:.2f}" for x, y in pts) + " Z"


def gem():
    s, lo, ro, li, ri, ix, iy = a_geometry()
    yc = APEX_Y + 0.70 * (FOOT_Y - APEX_Y)
    left = li - s * (yc - FOOT_Y) if False else li + s * (FOOT_Y - yc)
    right = ri - s * (FOOT_Y - yc)
    cx = (left + right) / 2
    hw = (right - left) / 2 - 12
    hh = hw * 1.38
    top, bot = (cx, yc - hh), (cx, yc + hh)
    l, r = (cx - hw, yc), (cx + hw, yc)
    c = (cx, yc - hh * 0.18)  # facet centre, slightly high: reads as a cut stone
    assert top[1] > iy + 14, "gem touches the inner apex"
    return top, r, bot, l, c


def squircle(x0, y0, size, n=5.0, steps=720):
    a = size / 2
    cx, cy = x0 + a, y0 + a
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        ct, st = math.cos(t), math.sin(t)
        x = cx + a * math.copysign(abs(ct) ** (2 / n), ct)
        y = cy + a * math.copysign(abs(st) ** (2 / n), st)
        pts.append((x, y))
    return "M" + " L".join(f"{x:.2f},{y:.2f}" for x, y in pts) + " Z"


def stops(lst, opacity=1.0):
    return "".join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{opacity}"/>' for o, c in lst)


# ------------------------------------------------------------------- mark

def mark_defs(p, pal, shadow=0.55):
    gem_cols = EMERALD if pal["gem"] == "emerald" else GOLD_GEM
    return f"""
    <linearGradient id="{p}gold" x1="0.1" y1="0" x2="0.9" y2="1">{stops(GOLD)}</linearGradient>
    <linearGradient id="{p}ring" x1="0.25" y1="0" x2="0.75" y2="1">{stops(GOLD_RING)}</linearGradient>
    <linearGradient id="{p}sheen" x1="0" y1="0" x2="0.6" y2="0.8">
      <stop offset="0" stop-color="#fff" stop-opacity="0.55"/><stop offset="0.45" stop-color="#fff" stop-opacity="0.06"/><stop offset="1" stop-color="#fff" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="{p}g1" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{gem_cols[0]}"/><stop offset="1" stop-color="{gem_cols[1]}"/></linearGradient>
    <linearGradient id="{p}g2" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{gem_cols[1]}"/><stop offset="1" stop-color="{gem_cols[2]}"/></linearGradient>
    <linearGradient id="{p}g3" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{gem_cols[2]}"/><stop offset="1" stop-color="{gem_cols[3]}"/></linearGradient>
    <filter id="{p}shadow" x="-30%" y="-30%" width="160%" height="160%">
      <feDropShadow dx="0" dy="9" stdDeviation="11" flood-color="#000" flood-opacity="{shadow}"/>
    </filter>"""


def mark_body(p, pal, keyline=True):
    a = a_path()
    top, r, bot, l, c = gem()
    ring = f'<circle cx="{CX}" cy="{CY}" r="{R}" fill="none" stroke="url(#{p}ring)" stroke-width="{W}"/>'
    hair = f'<circle cx="{CX}" cy="{CY}" r="{R - W / 2 - 16}" fill="none" stroke="url(#{p}ring)" stroke-width="2.2" stroke-opacity="0.45"/>'
    hair2 = f'<circle cx="{CX}" cy="{CY}" r="{R + W / 2 + 11}" fill="none" stroke="url(#{p}ring)" stroke-width="1.6" stroke-opacity="0.28"/>'
    key = f'<path d="{a}" fill="none" stroke="{pal["keyline"]}" stroke-width="16" stroke-linejoin="miter"/>' if keyline else ""
    tri = lambda a_, b_, c_, f: f'<path d="M{a_[0]:.2f},{a_[1]:.2f} L{b_[0]:.2f},{b_[1]:.2f} L{c_[0]:.2f},{c_[1]:.2f} Z" fill="{f}"/>'
    gem_svg = (
        tri(top, c, l, f"url(#{p}g1)")
        + tri(top, r, c, f"url(#{p}g2)")
        + tri(l, c, bot, f"url(#{p}g2)")
        + tri(c, r, bot, f"url(#{p}g3)")
        + f'<path d="M{top[0]:.2f},{top[1]:.2f} L{r[0]:.2f},{r[1]:.2f} L{bot[0]:.2f},{bot[1]:.2f} L{l[0]:.2f},{l[1]:.2f} Z" fill="none" stroke="#FFF7DF" stroke-opacity="0.35" stroke-width="1.5"/>'
    )
    return f"""
    <g filter="url(#{p}shadow)">
      {hair2}{ring}{hair}
      {key}
      <path d="{a}" fill="url(#{p}gold)"/>
      <path d="{a}" fill="url(#{p}sheen)"/>
      <path d="{a}" fill="none" stroke="#FFF6D8" stroke-opacity="0.35" stroke-width="1.6"/>
      {gem_svg}
    </g>"""


# ------------------------------------------------------------------- icon

def icon_svg(name, pal, size=1024):
    p = name + "_"
    sq = squircle(100, 100, 824)
    inset = squircle(110, 110, 804)
    b = pal["bg"]
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 1024 1024">
  <defs>
    <radialGradient id="{p}bg" cx="0.5" cy="0.28" r="0.82">
      <stop offset="0" stop-color="{b[0]}"/><stop offset="0.58" stop-color="{b[1]}"/><stop offset="1" stop-color="{b[2]}"/>
    </radialGradient>
    <linearGradient id="{p}gloss" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#fff" stop-opacity="0.09"/><stop offset="0.42" stop-color="#fff" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="{p}bezel" x1="0" y1="0" x2="1" y2="1">{stops(GOLD_RING)}</linearGradient>
    <filter id="{p}drop" x="-10%" y="-10%" width="120%" height="125%">
      <feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="#000" flood-opacity="0.35"/>
    </filter>
    {mark_defs(p, pal)}
  </defs>
  <path d="{sq}" fill="url(#{p}bg)" filter="url(#{p}drop)"/>
  <path d="{sq}" fill="url(#{p}gloss)"/>
  <path d="{inset}" fill="none" stroke="url(#{p}bezel)" stroke-width="2.4" stroke-opacity="0.5"/>
  {mark_body(p, pal)}
</svg>"""


def mark_svg(name, pal, size=1024):
    """The mark alone, transparent, cropped to the ring."""
    p = name + "m_"
    pad = R + W / 2 + 40
    x0, y0 = CX - pad, APEX_Y - 30
    h = CY + pad - y0
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size * h / (2 * pad):.0f}" viewBox="{x0:.1f} {y0:.1f} {2 * pad:.1f} {h:.1f}">
  <defs>{mark_defs(p, pal)}</defs>
  {mark_body(p, pal, keyline=False)}
</svg>"""


# --------------------------------------------------------------- logotype

def text_path(text, font_file, size, tracking_em):
    font = TTFont(os.path.join(FONT_DIR, font_file))
    gs = font.getGlyphSet()
    cmap = font.getBestCmap()
    upm = font["head"].unitsPerEm
    scale = size / upm
    x = 0.0
    parts = []
    for i, ch in enumerate(text):
        if ch == " ":
            x += font["hmtx"]["space"][0] * scale + tracking_em * size
            continue
        g = cmap[ord(ch)]
        pen = SVGPathPen(gs)
        gs[g].draw(TransformPen(pen, (scale, 0, 0, -scale, x, 0)))
        parts.append(pen.getCommands())
        adv = font["hmtx"][g][0] * scale
        x += adv + (tracking_em * size if i < len(text) - 1 else 0)
    cap = font["OS/2"].sCapHeight * scale
    return " ".join(parts), x, cap


def lockup_svg(name, pal, theme):
    """Horizontal logo: mark + AZEROTH / CAPITAL."""
    p = name + theme + "_"
    w1, l1, cap1 = text_path("AZEROTH", "cinzel-latin-600-normal.woff2", 120, 0.14)
    w2, l2, cap2 = text_path("CAPITAL", "cinzel-latin-500-normal.woff2", 52, 0.62)
    dark = theme == "dark"
    text_fill = f"url(#{p}gold)" if dark else "#121A2C"
    sub_fill = f"url(#{p}gold)" if dark else "#8A6A2E"
    rule = "#C9A04E" if dark else "#8A6A2E"
    # mark placed at left, scaled to the text block height
    pad = R + W / 2 + 14
    mark_scale = 300 / (2 * pad)
    mx = 40
    tx = mx + 300 + 56
    block_top = 70
    y1 = block_top + cap1
    y2 = y1 + 40 + cap2
    rule_y = y2 - cap2 / 2
    width_text = max(l1, l2)
    l2x = tx + (l1 - l2) / 2 if l2 < l1 else tx
    total_w = tx + width_text + 40
    total_h = 300 + 80
    bg = '' if theme == "transparent" else (f'<rect width="100%" height="100%" fill="{"#0B1020" if dark else "#F6F3EC"}"/>')
    keypal = dict(pal)
    keypal["keyline"] = "#0B1020" if dark else "#F6F3EC"
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{total_w:.0f}" height="{total_h}" viewBox="0 0 {total_w:.0f} {total_h}">
  <defs>{mark_defs(p, pal, 0.55 if dark else 0.16)}</defs>
  {bg}
  <g transform="translate({mx - (CX - pad) * mark_scale:.2f},{40 - (CY - pad) * mark_scale:.2f}) scale({mark_scale:.4f})">{mark_body(p, keypal)}</g>
  <path transform="translate({tx:.2f},{y1:.2f})" d="{w1}" fill="{text_fill}"/>
  <line x1="{tx:.2f}" y1="{rule_y:.2f}" x2="{l2x - 22:.2f}" y2="{rule_y:.2f}" stroke="{rule}" stroke-width="2"/>
  <line x1="{l2x + l2 + 22:.2f}" y1="{rule_y:.2f}" x2="{tx + l1:.2f}" y2="{rule_y:.2f}" stroke="{rule}" stroke-width="2"/>
  <path transform="translate({l2x:.2f},{y2:.2f})" d="{w2}" fill="{sub_fill}"/>
</svg>"""


if __name__ == "__main__":
    for name, pal in PALETTES.items():
        with open(os.path.join(OUT, f"icon-{name}.svg"), "w") as f:
            f.write(icon_svg(name, pal))
        with open(os.path.join(OUT, f"mark-{name}.svg"), "w") as f:
            f.write(mark_svg(name, pal))
        for theme in ("dark", "light"):
            with open(os.path.join(OUT, f"logo-{name}-{theme}.svg"), "w") as f:
                f.write(lockup_svg(name, pal, theme))
    print("ok", sorted(os.listdir(OUT)))
