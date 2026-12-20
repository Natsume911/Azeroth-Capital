#!/usr/bin/env python3
"""Draws the apps' illustrations for empty pages, and writes both copies.

  desktop/src/assets/illustrations/<name>.svg                  the window (Windows)
  apple/Sources/AzerothCapital/Views/IllustrationData.swift    the Mac app

One drawing, two copies: thin line art on a 120 x 120 canvas, one stroke
width, round caps and joins, no fill. Each drawing has its main lines and a
few fainter ones (details). The colour is the app's: gold on obsidian, the
darker gold on paper. Everything is drawn here, from numbers: no file of
anyone else's is read.

Only moves, lines and curves (M, L, C, Q, Z) with absolute coordinates are
written, so the Mac app draws the same paths with a few lines of code
(Views/Illustrations.swift) and no image file to bundle.

usage:
  python3 -I scripts/gen-illustrations.py           rewrite both copies
  python3 -I scripts/gen-illustrations.py --check   fail when one is out of date
"""

import argparse
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SVG_DIR = os.path.join(ROOT, "desktop", "src", "assets", "illustrations")
SWIFT = os.path.join(ROOT, "apple", "Sources", "AzerothCapital", "Views", "IllustrationData.swift")
BOX = 120
STROKE = 2
FAINT = 0.45
# A quarter circle as one cubic curve.
K = 0.5522847498


def n(v):
    s = f"{v:.1f}"
    return s[:-2] if s.endswith(".0") else s


def cmd(letter, *values):
    return " ".join([letter] + [n(v) for v in values])


def line(*points):
    """A polyline through (x, y) pairs."""
    out = [cmd("M", *points[0])]
    out += [cmd("L", *p) for p in points[1:]]
    return " ".join(out)


def closed(*points):
    return line(*points) + " Z"


def ellipse(cx, cy, rx, ry=None):
    ry = rx if ry is None else ry
    kx, ky = rx * K, ry * K
    return " ".join(
        [
            cmd("M", cx + rx, cy),
            cmd("C", cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry),
            cmd("C", cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy),
            cmd("C", cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry),
            cmd("C", cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy),
            "Z",
        ]
    )


def rrect(x, y, w, h, r):
    k = r * (1 - K)
    return " ".join(
        [
            cmd("M", x + r, y),
            cmd("L", x + w - r, y),
            cmd("C", x + w - k, y, x + w, y + k, x + w, y + r),
            cmd("L", x + w, y + h - r),
            cmd("C", x + w, y + h - k, x + w - k, y + h, x + w - r, y + h),
            cmd("L", x + r, y + h),
            cmd("C", x + k, y + h, x, y + h - k, x, y + h - r),
            cmd("L", x, y + r),
            cmd("C", x, y + k, x + k, y, x + r, y),
            "Z",
        ]
    )


def star(cx, cy, r):
    """A four-pointed spark."""
    w = r * 0.2
    return " ".join(
        [
            cmd("M", cx, cy - r),
            cmd("Q", cx + w, cy - w, cx + r, cy),
            cmd("Q", cx + w, cy + w, cx, cy + r),
            cmd("Q", cx - w, cy + w, cx - r, cy),
            cmd("Q", cx - w, cy - w, cx, cy - r),
            "Z",
        ]
    )


def raw(text):
    """A path written by hand: numbers checked, spacing made the same."""
    out = []
    for token in text.split():
        out.append(token if token in "MLCQZ" else n(float(token)))
    return " ".join(out)


def rays(cx, cy, r0, r1, degrees):
    out = []
    for d in degrees:
        a = math.radians(d)
        out.append(line((cx + r0 * math.cos(a), cy - r0 * math.sin(a)), (cx + r1 * math.cos(a), cy - r1 * math.sin(a))))
    return " ".join(out)


# name -> (what it is, main lines, fainter lines), in the order both apps list them.
ART = [
    (
        "scale",
        "A coin scale: the market, prices, a trade to weigh.",
        [
            ellipse(60, 20, 3.5),
            line((60, 24), (60, 92)),
            line((26, 39), (94, 31)),
            line((48, 92), (72, 92)),
            line((40, 100), (80, 100)),
            # The left pan, lower: the coins weigh more.
            line((26, 39), (13, 68)),
            line((26, 39), (39, 68)),
            raw("M 10 68 L 42 68 M 11 68 C 13 80 39 80 41 68"),
            # The right pan.
            line((94, 31), (81, 60)),
            line((94, 31), (107, 60)),
            raw("M 78 60 L 110 60 M 79 60 C 81 72 107 72 109 60"),
        ],
        [
            ellipse(26, 63, 8, 2.8),
            raw("M 18 63 L 18 58 M 34 63 L 34 58"),
            ellipse(26, 58, 8, 2.8),
            closed((94, 46), (99, 52), (94, 58), (89, 52)),
            line((48, 92), (40, 100)),
            line((72, 92), (80, 100)),
        ],
    ),
    (
        "flask",
        "A round flask: professions, recipes, what to craft.",
        [
            line((47, 20), (73, 20)),
            raw("M 52 20 L 52 44 C 37 50 28 64 30 79 C 32 94 45 103 60 103 C 75 103 88 94 90 79 C 92 64 83 50 68 44 L 68 20"),
            raw("M 31 72 C 40 66 50 66 60 72 C 70 78 80 78 89 72"),
        ],
        [
            ellipse(48, 88, 3),
            ellipse(66, 90, 4.5),
            ellipse(74, 80, 2),
            ellipse(60, 56, 2.5),
            ellipse(82, 12, 2.5),
            ellipse(90, 24, 1.6),
            line((57, 28), (57, 40)),
        ],
    ),
    (
        "anvil",
        "An anvil: the production plan, crafts, stock to work.",
        [
            raw("M 12 44 L 98 44 L 98 52 C 92 58 85 60 77 60 C 75 67 76 73 81 80 L 41 80 C 46 73 47 67 45 60 C 31 60 18 54 12 44 Z"),
            closed((38, 86), (84, 86), (90, 98), (32, 98)),
            line((41, 80), (38, 86)),
            line((81, 80), (84, 86)),
            star(62, 24, 9),
        ],
        [
            rays(62, 24, 13, 19, [20, 160]),
            star(88, 30, 4),
            star(38, 32, 3),
            line((22, 50), (40, 50)),
        ],
    ),
    (
        "satchel",
        "A satchel: the shopping list, what you carry, your stock.",
        [
            raw("M 30 44 L 90 44 C 94 44 96 46 96.5 50 L 99 90 C 99.5 98 95 102 88 102 L 32 102 C 25 102 20.5 98 21 90 L 23.5 50 C 24 46 26 44 30 44 Z"),
            raw("M 24 52 C 38 74 82 74 96 52"),
            raw("M 42 44 C 42 18 78 18 78 44"),
            rrect(53, 62, 14, 13, 2.5),
        ],
        [
            line((60, 66), (60, 71)),
            raw("M 49 44 C 49 26 71 26 71 44"),
            line((30, 94), (36, 94)),
            line((42, 94), (48, 94)),
            line((72, 94), (78, 94)),
            line((84, 94), (90, 94)),
        ],
    ),
    (
        "atlas",
        "A folded map with a pin: where to farm, routes, places.",
        [
            closed((16, 34), (44, 24), (76, 34), (104, 24), (104, 88), (76, 98), (44, 88), (16, 98)),
            raw("M 60 80 C 53 70 49.5 64.5 49.5 58.5 C 49.5 52.5 54 48 60 48 C 66 48 70.5 52.5 70.5 58.5 C 70.5 64.5 67 70 60 80 Z"),
            ellipse(60, 58.5, 3.5),
        ],
        [
            line((44, 24), (44, 88)),
            line((76, 34), (76, 98)),
            line((23, 86), (27, 81)),
            line((30, 76), (33, 70)),
            line((34, 64), (35, 58)),
            line((84, 56), (94, 66)),
            line((94, 56), (84, 66)),
            raw("M 84 82 C 88 76 92 80 97 74"),
        ],
    ),
    (
        "ledger",
        "A ledger and a quill: accounting, sales, the record.",
        [
            rrect(18, 30, 54, 70, 4),
            line((29, 30), (29, 100)),
            rrect(37, 42, 27, 13, 2),
            # The inkwell and the quill standing in it.
            raw("M 82 84 L 104 84 L 101 100 L 85 100 Z"),
            raw("M 86 84 L 86 78 L 100 78 L 100 84"),
            raw("M 92 74 C 84 58 89 36 106 18 C 112 38 108 60 96 74"),
        ],
        [
            ellipse(50.5, 78, 8),
            line((50.5, 74), (50.5, 82)),
            line((41, 46.5), (60, 46.5)),
            line((41, 50.5), (54, 50.5)),
            line((93, 78), (104, 28)),
        ],
    ),
    (
        "moon",
        "A crescent moon and sparks: nothing yet, come back later.",
        [
            raw("M 68 22 C 44 24 28 43 28 65 C 28 89 48 105 71 101 C 85 98.5 96 89 100 78 C 78 86 58 72 57 51 C 56.5 39 61 28 68 22 Z"),
            star(89, 36, 9),
        ],
        [
            star(104, 58, 4.5),
            star(76, 54, 3),
            ellipse(98, 18, 1.4),
            ellipse(18, 30, 1.4),
            ellipse(14, 88, 1.4),
            raw("M 40 62 C 40 76 49 88 62 91"),
        ],
    ),
    (
        "shield",
        "A shield: your character, gear, what was read in game.",
        [
            raw("M 60 16 L 95 27 L 95 57 C 95 80 81 96 60 105 C 39 96 25 80 25 57 L 25 27 Z"),
            star(60, 56, 13),
        ],
        [
            raw("M 60 26 L 86 34 L 86 57 C 86 75 76 87 60 95 C 44 87 34 75 34 57 L 34 34 Z"),
            ellipse(60, 56, 2),
        ],
    ),
    (
        "lens",
        "A lens over a coin: nothing found, change the search or a filter.",
        [
            ellipse(52, 52, 27),
            line((72, 72), (100, 100)),
            line((84, 78), (78, 84)),
        ],
        [
            ellipse(52, 52, 11),
            raw("M 52 46 L 52 58"),
            raw("M 33 46 C 36 38 42 34 48 33"),
        ],
    ),
]


def svg(main, faint):
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {BOX} {BOX}" fill="none" stroke="currentColor" stroke-width="{STROKE}" stroke-linecap="round" stroke-linejoin="round">'
        f'<path d="{" ".join(main)}"/>'
        f'<path opacity="{FAINT}" d="{" ".join(faint)}"/>'
        "</svg>\n"
    )


def swift():
    names = [a[0] for a in ART]
    out = [
        "// Generated by scripts/gen-illustrations.py: do not edit by hand.",
        "// The same drawings as desktop/src/assets/illustrations/*.svg.",
        "",
        "import CoreGraphics",
        "",
        "/// The illustrations of empty pages (drawn by Views/Illustrations.swift).",
        "enum Illustration: String, CaseIterable {",
    ]
    for name, what, _, _ in ART:
        out.append(f"    /// {what}")
        out.append(f"    case {name}")
    out += [
        "",
        "    /// The side of the square the paths are drawn in.",
        f"    static let box: CGFloat = {BOX}",
        "    /// The lines' width on that square.",
        f"    static let stroke: CGFloat = {STROKE}",
        "    /// How much fainter the details are.",
        f"    static let faintOpacity: Double = {FAINT}",
        "",
        "    /// The main lines: moves, lines and curves (M, L, C, Q, Z), absolute.",
        "    var lines: String {",
        "        switch self {",
    ]
    for name, _, main, _ in ART:
        out.append(f'        case .{name}: return "{" ".join(main)}"')
    out += ["        }", "    }", "", "    /// The fainter details.", "    var details: String {", "        switch self {"]
    for name, _, _, faint in ART:
        out.append(f'        case .{name}: return "{" ".join(faint)}"')
    out += ["        }", "    }", "}", ""]
    assert len(set(names)) == len(names)
    return "\n".join(out)


def outputs():
    files = {os.path.join(SVG_DIR, f"{name}.svg"): svg(main, faint) for name, _, main, faint in ART}
    files[SWIFT] = swift()
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--check", action="store_true", help="fail when a copy is out of date")
    args = parser.parse_args()
    files = outputs()
    for path, text in files.items():
        for token in text.split('d="')[1:] if path.endswith(".svg") else []:
            for value in token.split('"')[0].split():
                if value not in "MLCQZ":
                    v = float(value)
                    assert 0 <= v <= BOX, f"{path}: {v} is off the canvas"
    stale = []
    for path, text in files.items():
        try:
            with open(path, encoding="utf-8") as f:
                current = f.read()
        except FileNotFoundError:
            current = None
        if current != text:
            stale.append(path)
            if not args.check:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "w", encoding="utf-8", newline="\n") as f:
                    f.write(text)
    extra = [f for f in (os.listdir(SVG_DIR) if os.path.isdir(SVG_DIR) else []) if f.endswith(".svg") and os.path.join(SVG_DIR, f) not in files]
    if args.check and (stale or extra):
        for path in stale:
            print(f"out of date: {os.path.relpath(path, ROOT)}", file=sys.stderr)
        for f in extra:
            print(f"not a drawing of this script: desktop/src/assets/illustrations/{f}", file=sys.stderr)
        print("run: python3 -I scripts/gen-illustrations.py", file=sys.stderr)
        return 1
    print(f"{len(ART)} illustrations {'checked' if args.check else 'written'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
