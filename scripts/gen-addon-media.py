#!/usr/bin/env python3
"""The addon's own drawing material (addon/AzerothCapital/Media): the round
corners its windows are made of, the soft shadow under them, the small line
icons, and its two typefaces. Everything is drawn or cut here, from numbers;
nothing comes from the game or from another addon.

    python3 scripts/gen-addon-media.py                 textures
    python3 scripts/gen-addon-media.py --fonts FOLDER  typefaces too
    python3 scripts/gen-addon-media.py --check         what is there is whole

Textures are 32-bit TGA files, white with an alpha (the addon gives them
their colour), sides a power of two, corners meant for the client's
nine-slice drawing with a margin as wide as the radius in the name.

Typefaces (SIL Open Font License 1.1, Media/Fonts/OFL.txt): Inter Tight for
the words and the figures, cut to the Latin, Greek and Cyrillic letters the
addon can meet and with figures of one width by default (the game cannot ask
a typeface for them); Cinzel for the name of the addon only. FOLDER holds
InterTight_500Medium.ttf, InterTight_600SemiBold.ttf and
Cinzel_600SemiBold.ttf, found anywhere under it."""
import math
import pathlib
import struct
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MEDIA = ROOT / "addon" / "AzerothCapital" / "Media"
SS = 8  # each texel worked out from 8 × 8 samples

# --------------------------------------------------------------- textures


def write(name, size, alpha):
    """A white picture whose alpha is `alpha(x, y)` (0 to 1), y down."""
    w, h = size
    rows = bytearray()
    for y in range(h):
        for x in range(w):
            a = max(0, min(255, round(alpha[y][x] * 255)))
            rows += bytes((255, 255, 255, a))
    head = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28)
    (MEDIA / f"{name}.tga").write_bytes(head + bytes(rows))
    print(f"{name}.tga {w}x{h}")


def sampled(w, h, inside):
    """The share of each texel `inside` covers."""
    out = []
    for y in range(h):
        row = []
        for x in range(w):
            n = 0
            for j in range(SS):
                for i in range(SS):
                    n += 1 if inside(x + (i + 0.5) / SS, y + (j + 0.5) / SS) else 0
            row.append(n / (SS * SS))
        out.append(row)
    return out


def distance(x, y, w, h, r):
    """How far a point is outside the rounded rectangle (negative inside)."""
    dx = abs(x - w / 2) - (w / 2 - r)
    dy = abs(y - h / 2) - (h / 2 - r)
    return math.hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - r


def shapes():
    for r, side in ((10, 32), (6, 16), (3, 8)):
        write(f"Round{r}", (side, side), sampled(side, side, lambda x, y: distance(x, y, side, side, r) <= 0))
        if r > 3:
            write(f"Ring{r}", (side, side), sampled(side, side, lambda x, y: -1 <= distance(x, y, side, side, r) <= 0))
    # What an item's icon is seen through: a square with round corners.
    write("IconMask", (64, 64), sampled(64, 64, lambda x, y: distance(x, y, 64, 64, 11) <= 0))
    # The soft shadow of a window: 24 texels of fall-off around a rounded
    # rectangle, nothing under the window itself (the window lets some of
    # the world through, and a shadow under it would only make it dirty).
    side, soft = 64, 20
    grid = []
    for y in range(side):
        row = []
        for x in range(side):
            d = distance(x + 0.5 - soft, y + 0.5 - soft, side - 2 * soft, side - 2 * soft, 10)
            t = max(0.0, 1 - max(d, 0) / soft)
            row.append(0 if d <= -1 else 0.62 * t * t * t)
        grid.append(row)
    write("Shadow", (side, side), grid)


# ------------------------------------------------------------------ icons
# Line drawings on a 24-unit square, one stroke width, round ends, in the
# spirit of the apps' illustrations. Each is a list of strokes: a polyline,
# or an arc (centre, radius, from, to in degrees, clockwise from the right).

STROKE = 1.9


def arc(cx, cy, r, a, b, n=40):
    return [(cx + r * math.cos(math.radians(a + (b - a) * k / n)), cy + r * math.sin(math.radians(a + (b - a) * k / n))) for k in range(n + 1)]


def box(x, y, w, h, r=2):
    return (arc(x + w - r, y + r, r, -90, 0, 8) + arc(x + w - r, y + h - r, r, 0, 90, 8) + arc(x + r, y + h - r, r, 90, 180, 8)
            + arc(x + r, y + r, r, 180, 270, 8) + [(x + w - r, y)])


def gear():
    pts = []
    teeth = 8
    for k in range(teeth):
        a = 360 / teeth * k
        for da, r in ((-14, 6.6), (-9.5, 9.2), (9.5, 9.2), (14, 6.6)):
            pts.append((12 + r * math.cos(math.radians(a + da)), 12 + r * math.sin(math.radians(a + da))))
    return [pts + [pts[0]], arc(12, 12, 2.9, 0, 360)]


ICONS = [
    ("options", gear()),
    ("minus", [[(6, 12), (18, 12)]]),
    ("close", [[(6.5, 6.5), (17.5, 17.5)], [(17.5, 6.5), (6.5, 17.5)]]),
    ("sync", [arc(12, 12, 7.5, 200, 340), [(19.6, 4.6), (19.2, 9.4), (14.6, 8.6)], arc(12, 12, 7.5, 20, 160), [(4.4, 19.4), (4.8, 14.6), (9.4, 15.4)]]),
    ("search", [arc(10.6, 10.6, 5.9, 0, 360), [(15, 15), (19.6, 19.6)]]),
    ("arrow", [[(5, 12), (19, 12)], [(13.2, 6.2), (19, 12), (13.2, 17.8)]]),
    ("tick", [[(5, 12.6), (10, 17.4), (19, 7.2)]]),
    ("coin", [arc(12, 12, 7.8, 0, 360), arc(12, 12, 4.4, 210, 330), arc(12, 12, 4.4, 30, 150)]),
    ("clock", [arc(12, 12, 7.8, 0, 360), [(12, 7.4), (12, 12), (15.4, 14)]]),
    ("rise", [[(4, 16.5), (9.6, 10.9), (13.2, 14.2), (20, 7.2)], [(15.2, 7), (20.1, 7), (20.1, 11.9)]]),
    ("fall", [[(4, 7.5), (9.6, 13.1), (13.2, 9.8), (20, 16.8)], [(15.2, 17), (20.1, 17), (20.1, 12.1)]]),
    ("bag", [box(4.8, 8.4, 14.4, 11.4, 2.6), arc(12, 8.4, 3.6, 180, 360)]),
    ("hammer", [[(4.6, 9.4), (4.6, 5.4), (13.6, 5.4), (17.6, 9.4)], [(4.6, 9.4), (17.6, 9.4)], [(10.8, 9.4), (10.8, 19.6)]]),
    ("list", [[(9, 7), (19.4, 7)], [(9, 12), (19.4, 12)], [(9, 17), (19.4, 17)], [(4.8, 7), (4.9, 7)], [(4.8, 12), (4.9, 12)], [(4.8, 17), (4.9, 17)]]),
    ("people", [arc(9, 8.4, 3.2, 0, 360), arc(9, 19.6, 5.6, 188, 352), arc(16.4, 9.2, 2.5, -110, 130), arc(15.4, 19.4, 5, 285, 352)]),
    ("bell", [arc(12, 10.6, 5.2, 180, 360) + [(17.2, 14.2), (18.8, 16.8), (5.2, 16.8), (6.8, 14.2), (6.8, 10.6)], arc(12, 17.6, 2.2, 25, 155)]),
    ("goal", [[(6, 20), (6, 4.8)], [(6, 5.4), (17.8, 5.4), (15, 9.4), (17.8, 13.4), (6, 13.4)]]),
    ("shield", [[(12, 4), (18.6, 6.4), (18.6, 11.6)] + arc(10.4, 11.6, 8.2, 0, 62, 14) + [(12, 20.2)] + arc(13.6, 11.6, 8.2, 118, 180, 14) + [(5.4, 6.4), (12, 4)]]),
    ("cart", [[(3.6, 5.2), (6, 5.2), (8, 15.4), (17.8, 15.4), (19.8, 8.2), (6.7, 8.2)], arc(9.4, 18.8, 1, 0, 360), arc(16.6, 18.8, 1, 0, 360)]),
    ("pin", [arc(12, 10, 5.8, 150, 390) + [(12, 20.2)] + [arc(12, 10, 5.8, 150, 390)[0]], arc(12, 10, 1.9, 0, 360)]),
    ("tag", [[(4.6, 4.8), (11.8, 4.8), (19.6, 12.6), (12.6, 19.6), (4.6, 11.8), (4.6, 4.8)], arc(8.6, 8.7, 1, 0, 360)]),
    ("chart", [[(4.8, 4.6), (4.8, 19.2), (19.6, 19.2)], [(8.8, 15.4), (8.8, 11.8)], [(13, 15.4), (13, 7.8)], [(17.2, 15.4), (17.2, 10)]]),
    ("more", [[(6, 12), (6.1, 12)], [(12, 12), (12.1, 12)], [(18, 12), (18.1, 12)]]),
    ("down", [[(6.4, 9.6), (12, 15.2), (17.6, 9.6)]]),
    ("up", [[(6.4, 14.6), (12, 9), (17.6, 14.6)]]),
    ("mail", [box(4, 6.2, 16, 11.8, 2.2), [(4.8, 7.6), (12, 13.2), (19.2, 7.6)]]),
    ("chat", [box(4, 5, 16, 11, 2.6), [(8, 16), (8, 20), (12.4, 16)]]),
    ("lab", [[(9.4, 4.4), (14.6, 4.4)], [(10.4, 4.4), (10.4, 9.6), (5.6, 17.4)] + arc(7.4, 18.2, 1.9, 205, 90, 8) + arc(16.6, 18.2, 1.9, 90, -25, 8) + [(13.6, 9.6), (13.6, 4.4)], [(8, 14.6), (16, 14.6)]]),
]
CELL, COLS = 32, 8
STROKES = {"list": 1.9, "more": 2.9}


def icons():
    rows = 4
    w, h = CELL * COLS, CELL * rows
    grid = [[0.0] * w for _ in range(h)]
    pad = 2
    unit = (CELL - 2 * pad) / 24
    for n, (name, strokes) in enumerate(ICONS):
        ox, oy = (n % COLS) * CELL + pad, (n // COLS) * CELL + pad
        half = STROKES.get(name, STROKE) / 2
        segs = [(a, b) for s in strokes for a, b in zip(s, s[1:])]
        for y in range(CELL):
            for x in range(CELL):
                best = 9e9
                px, py = (x + 0.5 - pad) / unit, (y + 0.5 - pad) / unit
                for (ax, ay), (bx, by) in segs:
                    vx, vy = bx - ax, by - ay
                    q = vx * vx + vy * vy
                    t = 0 if q == 0 else max(0, min(1, ((px - ax) * vx + (py - ay) * vy) / q))
                    best = min(best, math.hypot(px - ax - t * vx, py - ay - t * vy))
                # (The stroke's edge, softened over one texel.)
                a = (half - best) * unit + 0.5
                if a > 0:
                    grid[oy - pad + y][ox - pad + x] = min(1.0, a)
    write("Icons", (w, h), grid)
    print("icons:", " ".join(f"{name}={i}" for i, (name, _) in enumerate(ICONS)))


# ------------------------------------------------------------------ fonts


def fonts(folder):
    from fontTools import subset
    from fontTools.ttLib import TTFont

    out = MEDIA / "Fonts"
    out.mkdir(exist_ok=True)
    letters = (list(range(0x20, 0x7F)) + list(range(0xA0, 0x180)) + list(range(0x370, 0x400)) + list(range(0x400, 0x460))
               + list(range(0x2010, 0x2027)) + [0x2030, 0x2032, 0x2033, 0x2039, 0x203A, 0x20AC, 0x2116, 0x2122, 0x2212, 0x00D7])

    def find(name):
        return next(pathlib.Path(folder).rglob(name))

    def cut(src, dst, chars, family, style):
        font = TTFont(find(src))
        order = {}
        # The figures of one width take the place of the others.
        if "GSUB" in font:
            for rec in font["GSUB"].table.FeatureList.FeatureRecord:
                if rec.FeatureTag == "tnum":
                    for i in rec.Feature.LookupListIndex:
                        for st in font["GSUB"].table.LookupList.Lookup[i].SubTable:
                            st = getattr(st, "ExtSubTable", st)
                            order.update(getattr(st, "mapping", {}))
        digits = {ord(c) for c in "0123456789"}
        for table in font["cmap"].tables:
            for cp in list(table.cmap):
                if cp in digits and table.cmap[cp] in order:
                    table.cmap[cp] = order[table.cmap[cp]]
        o = subset.Options()
        o.layout_features = []
        o.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]
        o.hinting = True
        o.notdef_outline = True
        s = subset.Subsetter(o)
        s.populate(unicodes=[c for c in chars if c in font.getBestCmap()])
        s.subset(font)
        for tag in ("GDEF", "GPOS", "GSUB", "STAT"):
            if tag in font:
                del font[tag]
        for rec in font["name"].names:
            if rec.nameID == 1:
                rec.string = family
            if rec.nameID == 2:
                rec.string = style
            if rec.nameID == 4:
                rec.string = f"{family} {style}"
            if rec.nameID == 6:
                rec.string = f"{family.replace(' ', '')}-{style}"
        # (A figure a unit narrower than the others, from the source.)
        cm, hm = font.getBestCmap(), font["hmtx"].metrics
        wide = max((hm[cm[d]][0] for d in digits if d in cm), default=0)
        for d in digits:
            if d in cm:
                hm[cm[d]] = (wide, hm[cm[d]][1])
        font["head"].modified = font["head"].created
        font.recalcTimestamp = False
        font.save(out / dst)
        widths = {font["hmtx"][font.getBestCmap()[d]][0] for d in digits if d in font.getBestCmap()}
        print(f"Fonts/{dst} {(out / dst).stat().st_size} bytes, {len(font.getBestCmap())} letters, figures of {len(widths)} width(s)")

    cut("InterTight_500Medium.ttf", "Text.ttf", letters, "Azeroth Capital Text", "Medium")
    cut("InterTight_600SemiBold.ttf", "Strong.ttf", letters, "Azeroth Capital Text", "SemiBold")
    cut("Cinzel_600SemiBold.ttf", "Name.ttf", [ord(c) for c in " ABCDEFGHIJKLMNOPQRSTUVWXYZ"], "Azeroth Capital Name", "SemiBold")


def check():
    bad = []
    for name, size in (("Round10", (32, 32)), ("Ring10", (32, 32)), ("Round6", (16, 16)), ("Ring6", (16, 16)), ("Round3", (8, 8)), ("IconMask", (64, 64)),
                       ("Shadow", (64, 64)), ("Icons", (256, 128)), ("Logo", (64, 64)), ("LogoRound", (64, 64))):
        path = MEDIA / f"{name}.tga"
        if not path.exists():
            bad.append(f"{name}.tga is missing")
            continue
        b = path.read_bytes()
        w, h, bits = struct.unpack("<HHB", b[12:17])
        if (w, h) != size or bits != 32 or b[2] != 2 or len(b) < 18 + w * h * 4:
            bad.append(f"{name}.tga is not a whole {size[0]}x{size[1]} picture of 32 bits")
    for name in ("Text", "Strong", "Name"):
        path = MEDIA / "Fonts" / f"{name}.ttf"
        if not path.exists() or path.read_bytes()[:4] != b"\x00\x01\x00\x00":
            bad.append(f"Fonts/{name}.ttf is missing or not a TrueType file")
    if not (MEDIA / "Fonts" / "OFL.txt").exists():
        bad.append("Fonts/OFL.txt, the typefaces' licence, is missing")
    theme = (ROOT / "addon" / "AzerothCapital" / "Theme.lua").read_text(encoding="utf-8")
    for i, (name, _) in enumerate(ICONS):
        if f"{name} = {i}," not in theme:
            bad.append(f"Theme.lua's list of icons does not say {name} = {i}")
    for line in bad:
        print("ERROR:", line)
    print("The addon's drawing material is whole." if not bad else f"{len(bad)} problem(s).")
    return 1 if bad else 0


def main():
    if "--check" in sys.argv:
        sys.exit(check())
    shapes()
    icons()
    if "--fonts" in sys.argv:
        fonts(sys.argv[sys.argv.index("--fonts") + 1])


if __name__ == "__main__":
    main()
