"""Turns a screenshot of the app's window into the two WebP files the site
uses (2000 and 1000 pixels wide). Needs Pillow; run it by hand, the build
does not.

    python3 site/webp.py ~/Desktop/services.png services       # English pages
    python3 site/webp.py ~/Desktop/servizi.png services-it     # Italian pages

Screenshots show the app on the fictional demo market, made with
scripts/screenshots-window.cjs, dark theme.
"""
import os
import sys

from PIL import Image

if len(sys.argv) != 3:
    sys.exit(__doc__)
source, name = sys.argv[1], sys.argv[2]
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "assets")
image = Image.open(source).convert("RGB")
for width in (2000, 1000):
    height = round(image.height * width / image.width)
    out = os.path.join(here, f"shot-{name}-{width}.webp")
    image.resize((width, height), Image.LANCZOS).save(out, "WEBP", quality=82, method=6)
    print(out, f"{width}×{height}", f"{os.path.getsize(out) // 1024} KB")
