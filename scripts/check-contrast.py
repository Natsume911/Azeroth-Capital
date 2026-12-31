#!/usr/bin/env python3
"""The apps' text colours against their surfaces: WCAG AA (4.5:1) for the
secondary, faint, caution, gold and item-quality text of both themes, measured on the values
the apps use (desktop/src/theme.css, apple/Sources/.../Theme.swift). A
colour with an alpha is blended over each surface first, as the screen
shows it.

    python3 -I scripts/check-contrast.py          print every ratio, fail under 4.5
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CSS = os.path.join(ROOT, "desktop", "src", "theme.css")
SWIFT = os.path.join(ROOT, "apple", "Sources", "AzerothCapital", "Support", "Theme.swift")
AA = 4.5
SURFACES = ("canvas", "surface", "well", "sidebar")
TEXT = ("secondary", "faint-text", "caution", "loss", "profit", "gold", "q0", "q2", "q3", "q4", "q5")


def lin(c):
    c /= 255
    return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4


def luminance(rgb):
    r, g, b = (lin(x) for x in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def ratio(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def blend(rgba, bg):
    r, g, b, a = rgba
    return tuple(round(f * a + k * (1 - a)) for f, k in zip((r, g, b), bg))


def css_colour(v):
    v = v.strip()
    m = re.fullmatch(r"#([0-9a-fA-F]{6})", v)
    if m:
        h = m.group(1)
        return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 1.0)
    m = re.fullmatch(r"rgba\((\d+),\s*(\d+),\s*(\d+),\s*([0-9.]+)\)", v)
    if m:
        return (int(m.group(1)), int(m.group(2)), int(m.group(3)), float(m.group(4)))
    return None


def css_tokens():
    text = open(CSS, encoding="utf-8").read()
    blocks = {"light": re.search(r":root\s*\{(.*?)\n\}", text, re.S).group(1), "dark": re.search(r':root\[data-theme="dark"\]\s*\{(.*?)\n\}', text, re.S).group(1)}
    out = {}
    for theme, body in blocks.items():
        vals = {k: v for k, v in re.findall(r"--([\w-]+):\s*([^;]+);", body)}
        out[theme] = vals
    # The dark theme inherits what it does not set.
    for k, v in out["light"].items():
        out["dark"].setdefault(k, v)
    return out


def swift_tokens():
    text = open(SWIFT, encoding="utf-8").read()
    out = {"light": {}, "dark": {}}
    pat = re.compile(r"static let (\w+) = adaptive\(light: NSColor\(hex: 0x([0-9A-Fa-f]{6})(?:, alpha: ([0-9.]+))?\), dark: NSColor\(hex: 0x([0-9A-Fa-f]{6})(?:, alpha: ([0-9.]+))?\)\)")
    for name, lh, la, dh, da in pat.findall(text):
        for theme, h, a in (("light", lh, la), ("dark", dh, da)):
            out[theme][name] = (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), float(a) if a else 1.0)
    return out


def main():
    failures = []
    css = css_tokens()
    def value(theme, name):
        v = css[theme][name].strip()
        while v.startswith("var(--"):
            v = css[theme][v[len("var(--"):-1]].strip()
        return css_colour(v)

    for theme in ("light", "dark"):
        bgs = {s: value(theme, s)[:3] for s in SURFACES}
        for t in TEXT:
            c = value(theme, t)
            worst = min((ratio(blend(c, bg), bg), s) for s, bg in bgs.items())
            line = f"desktop {theme:5s} {t:11s} {worst[0]:.2f}:1 at worst (on {worst[1]})"
            print(line)
            if worst[0] < AA:
                failures.append(line)
    sw = swift_tokens()
    for theme in ("light", "dark"):
        # The Mac's surfaces: its own canvas, surface and well, and the
        # desktop's sidebar value standing for the system sidebar.
        bgs = {s: sw[theme][s][:3] for s in ("canvas", "surface", "well")}
        bgs["sidebar"] = value(theme, "sidebar")[:3]
        for t in ("muted", "faint", "caution", "loss", "profit", "gold", "quality0", "quality2", "quality3", "quality4", "quality5"):
            c = sw[theme][t if t != "profit" else "emerald"]
            worst = min((ratio(blend(c, bg), bg), s) for s, bg in bgs.items())
            line = f"mac     {theme:5s} {t:11s} {worst[0]:.2f}:1 at worst (on {worst[1]})"
            print(line)
            if worst[0] < AA:
                failures.append(line)
    if failures:
        print("Under WCAG AA (4.5:1):\n  " + "\n  ".join(failures), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
