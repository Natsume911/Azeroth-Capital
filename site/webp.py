"""Turns a screenshot into the WebP files the site uses (2000 and 1000
pixels wide). Needs Pillow; run it by hand, the build does not.

The app's window (shot-<name>-<width>.webp):

    python3 site/webp.py ~/Desktop/services.png services       # English pages
    python3 site/webp.py ~/Desktop/servizi.png services-it     # Italian pages

Screenshots show the app on live prices, made with
scripts/screenshots-window.cjs (`live`), dark theme; site/README.md, "App
screenshots", says how and gives their caption.

A picture of the game for the home page (a name that starts with game-,
written as it is: game-<name>[-it]-<width>.webp; site/README.md, "Pictures
of the game"). Cut to 16:10 from the centre first; the large one
(-2000) at the screenshot's own width up to 2000 pixels, never enlarged:

    python3 site/webp.py ~/Desktop/today.png game-today
    python3 site/webp.py ~/Desktop/tooltip-it.png game-tooltip-it
"""
import os
import sys

from PIL import Image

if len(sys.argv) != 3:
    sys.exit(__doc__)
source, name = sys.argv[1], sys.argv[2]
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "assets")
image = Image.open(source).convert("RGB")
game = name.startswith("game-")
if game:
    # 16:10, the frame the home page shows it in.
    w, h = image.size
    if w * 10 > h * 16:
        cut = round(h * 16 / 10)
        image = image.crop(((w - cut) // 2, 0, (w - cut) // 2 + cut, h))
    else:
        cut = round(w * 10 / 16)
        image = image.crop((0, (h - cut) // 2, w, (h - cut) // 2 + cut))
for size in (2000, 1000):
    width = size
    if game and size == 2000:
        # The large one at the screenshot's own width up to 2000 (a
        # 1920 × 1080 screenshot gives 1728 × 1080), never enlarged; none
        # when it would hardly be larger than the 1000 pixel one.
        width = min(size, image.width)
        if width < 1300:
            print(f"{name}-2000.webp: skipped, the screenshot is {image.width} pixels wide")
            continue
    if game and image.width < width:
        sys.exit(f"{name}: the screenshot is {image.width} pixels wide, fewer than {width}")
    height = round(image.height * width / image.width)
    out = os.path.join(here, f"{name}-{size}.webp" if game else f"shot-{name}-{size}.webp")
    image.resize((width, height), Image.LANCZOS).save(out, "WEBP", quality=82, method=6)
    print(out, f"{width}×{height}", f"{os.path.getsize(out) // 1024} KB")
