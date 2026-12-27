#!/usr/bin/env python3
"""The widths of the letters that frames.lua lays texts out with, and the
fonts draw.cjs paints them in: our own (the addon's Media folder) and free
stand-ins for the game's, which is not here.

    python3 -I prepare.py <folder with the stand-in fonts>

The folder holds Marcellus_400Regular.ttf (for the game's text font) and
ArchivoNarrow_500Medium.ttf (for its number font), both SIL Open Font
License, found anywhere under it."""
import pathlib
import shutil
import sys

from fontTools.ttLib import TTFont

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "out"
MEDIA = HERE.parent.parent / "addon" / "AzerothCapital" / "Media"


def widths(path):
    font = TTFont(path)
    upm = font["head"].unitsPerEm
    hmtx = font["hmtx"].metrics
    return {cp: hmtx[name][0] / upm for cp, name in font.getBestCmap().items() if cp < 0x2600}


def main():
    stand = pathlib.Path(sys.argv[1])
    OUT.mkdir(exist_ok=True)
    fonts = {
        "game": next(stand.rglob("Marcellus_400Regular.ttf")),
        "game-narrow": next(stand.rglob("ArchivoNarrow_500Medium.ttf")),
    }
    for path in sorted(MEDIA.rglob("*.ttf")):
        fonts[path.stem.lower()] = path
    for path in sorted(stand.glob("try/*.ttf")):
        fonts[path.stem.lower()] = path
    with open(OUT / "metrics.lua", "w") as f:
        f.write("return {\n")
        for key, path in fonts.items():
            w = widths(path)
            shutil.copyfile(path, OUT / f"{key}.ttf")
            f.write(f'["{key}"] = {{ w = {{ ' + ", ".join(f"[{cp}]={v:.4f}" for cp, v in sorted(w.items())) + " } },\n")
        f.write("}\n")
    print("fonts:", ", ".join(fonts))


if __name__ == "__main__":
    main()
