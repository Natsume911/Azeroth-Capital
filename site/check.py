"""Checks a built site (SITE_DIST, default site/dist) the way a crawler sees
it, and exits with 1 on any problem:

- every internal link, image, stylesheet and icon points at a file, and
  every #anchor at an id on its page;
- each page has one canonical address pointing at itself, and its hreflang
  alternates and Markdown twin exist;
- no two pages share a title or a description;
- every JSON-LD block parses;
- every script written in a page, and every handler (onclick…), is one the
  Content-Security-Policy in _headers names by its hash;
- every picture has the proportions the page gives it (width, height);
- every page's share image (og:image, twitter:image) is a file of the site;
- every sitemap address (sitemap.xml is an index of sitemaps), llms.txt
  link and _redirects target exists;
- the price pages' JSON files parse, and the site stays under the file
  budget (Cloudflare Pages takes 20,000 files).

    python3 site/check.py
    SITE_DIST=/tmp/old python3 site/check.py --stubs   # the redirect pages
"""
import base64
import hashlib
import html.parser
import json
import os
import re
import sys
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
DIST = os.environ.get("SITE_DIST") or os.path.join(HERE, "dist")
SITE = (os.environ.get("SITE_URL") or "https://azerothcapital.com/").rstrip("/") + "/"
ICON_HOST = "https://render.worldofwarcraft.com/"
errors = []
FILE_BUDGET = 19_000
# Pages without a Markdown twin, for the file budget: an item's page and the
# A-to-Z lists of the price pages.
NO_TWIN = re.compile(r"^(?:items/[^/]+|prices/[^/]+)/index\.html$")


class Parsed(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.refs, self.ids, self.ld, self.canonical, self.alternates, self.markdown, self.images = [], set(), [], [], [], [], []
        self.title, self.description, self.noindex = "", "", False
        self.imgs = []
        self.sized = []  # (picture, the width and height the page gives it)
        self.code = []  # what runs and is written in the page
        self._in_title, self._in_ld, self._in_code = False, False, False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.code += [v or "" for k, v in attrs if k.startswith("on")]
        self._in_code = tag == "script" and "src" not in a and a.get("type") not in ("application/ld+json", "application/json")
        if self._in_code:
            self.code.append("")
        if "id" in a:
            self.ids.add(a["id"])
        if tag == "a" and a.get("href"):
            self.refs.append(a["href"])
        elif tag == "link":
            rel = a.get("rel", "")
            if rel == "canonical":
                self.canonical.append(a.get("href", ""))
            elif rel == "alternate" and a.get("hreflang"):
                self.alternates.append(a.get("href", ""))
            elif rel == "alternate" and a.get("type") == "text/markdown":
                self.markdown.append(a.get("href", ""))
            elif a.get("href"):
                self.refs.append(a["href"])
            for part in (a.get("imagesrcset") or "").split(","):
                if part.strip():
                    self.refs.append(part.split()[0])
        elif tag == "img":
            if a.get("src"):
                self.refs.append(a["src"])
                self.imgs.append(a["src"])
            files = [part.split()[0] for part in (a.get("srcset") or "").split(",") if part.strip()]
            self.refs += files
            if a.get("width", "").isdigit() and a.get("height", "").isdigit():
                self.sized += [(x, int(a["width"]), int(a["height"])) for x in {a.get("src"), *files} if x]
        elif tag == "script" and a.get("type") == "application/ld+json":
            self._in_ld = True
            self.ld.append("")
        elif tag == "title":
            self._in_title = True
        elif tag == "meta" and a.get("name") == "description":
            self.description = a.get("content", "")
        elif tag == "meta" and a.get("name") == "robots" and "noindex" in a.get("content", ""):
            self.noindex = True
        elif tag == "meta" and (a.get("property") == "og:image" or a.get("name") == "twitter:image"):
            self.images.append(a.get("content", ""))

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False
        if tag == "script":
            self._in_ld = self._in_code = False

    def handle_data(self, data):
        if self._in_title:
            self.title += data
        if self._in_ld:
            self.ld[-1] += data
        if self._in_code:
            self.code[-1] += data


def page_url(rel):
    """The address a file is served at (folders end with /)."""
    rel = rel.replace(os.sep, "/")
    return SITE + (rel[: -len("index.html")] if rel.endswith("index.html") else rel)


def to_file(link, base):
    """(file in DIST, fragment) for an internal link, or None if external."""
    absolute = urllib.parse.urljoin(base, link)
    if not absolute.startswith(SITE):
        return None
    parts = urllib.parse.urlsplit(absolute)
    path = urllib.parse.unquote(absolute[len(SITE):].split("#")[0].split("?")[0])
    if path == "" or path.endswith("/"):
        path += "index.html"
    return os.path.join(DIST, path), parts.fragment


def picture_size(file):
    """(width, height) of a WebP, PNG or JPEG file; None for the others."""
    with open(file, "rb") as f:
        b = f.read()
    if b[:4] == b"RIFF" and b[8:12] == b"WEBP":
        kind, body = b[12:16], b[20:30]
        if kind == b"VP8 ":
            return int.from_bytes(body[6:8], "little") & 0x3FFF, int.from_bytes(body[8:10], "little") & 0x3FFF
        if kind == b"VP8L":
            bits = int.from_bytes(body[1:5], "little")
            return (bits & 0x3FFF) + 1, (bits >> 14 & 0x3FFF) + 1
        if kind == b"VP8X":
            return int.from_bytes(body[4:7], "little") + 1, int.from_bytes(body[7:10], "little") + 1
    elif b[:8] == b"\x89PNG\r\n\x1a\n":
        return int.from_bytes(b[16:20], "big"), int.from_bytes(b[20:24], "big")
    elif b[:2] == b"\xff\xd8":
        i = 2
        while i + 9 <= len(b) and b[i] == 0xFF:
            if 0xC0 <= b[i + 1] <= 0xCF and b[i + 1] not in (0xC4, 0xC8, 0xCC):
                return int.from_bytes(b[i + 7:i + 9], "big"), int.from_bytes(b[i + 5:i + 7], "big")
            i += 2 + int.from_bytes(b[i + 2:i + 4], "big")
    return None


sizes = {}  # file -> its picture's size
pages = {}
for folder, _dirs, files in os.walk(DIST):
    for name in files:
        if name.endswith(".html"):
            full = os.path.join(folder, name)
            p = Parsed()
            with open(full, encoding="utf-8") as f:
                p.feed(f.read())
            pages[full] = p

stubs = "--stubs" in sys.argv
named = set()  # the scripts the pages may have in them
if not stubs:
    with open(os.path.join(DIST, "_headers"), encoding="utf-8") as f:
        policy = re.search(r"^/\*\n(?:  .+\n)*?  Content-Security-Policy: (.+)$", f.read(), re.M)
    if policy:
        named = set(re.findall(r"'sha256-([^']+)'", policy.group(1)))
    else:
        errors.append("_headers: no Content-Security-Policy for every page")
titles, descriptions = {}, {}
for full, p in sorted(pages.items()):
    rel = os.path.relpath(full, DIST)
    base = page_url(rel)
    if stubs:
        if len(p.canonical) != 1:
            errors.append(f"{rel}: {len(p.canonical)} canonical links")
        continue
    for code in p.code:
        if base64.b64encode(hashlib.sha256(code.encode("utf-8")).digest()).decode("ascii") not in named:
            errors.append(f"{rel}: a script the Content-Security-Policy does not name (build.py, content_policy): {code[:60]}")
    # The one outside host images come from: Blizzard's, for item icons.
    for src in p.imgs:
        if to_file(src, base) is None and not src.startswith(ICON_HOST):
            errors.append(f"{rel}: image from outside the site and Blizzard's icon host: {src}")
    # A picture keeps its own proportions: a new screenshot cut otherwise than
    # the page says would be stretched.
    for src, w, h in p.sized:
        target = to_file(src, base)
        if target is None or not os.path.isfile(target[0]):
            continue
        file = target[0]
        if file not in sizes:
            sizes[file] = picture_size(file)
        if sizes[file] and abs(sizes[file][0] * h / (sizes[file][1] * w) - 1) > 0.02:
            errors.append(f"{rel}: {src} is {sizes[file][0]}x{sizes[file][1]}, the page gives it {w}x{h}")
    for ref in p.refs:
        if ref.startswith(("mailto:", "javascript:")):
            continue
        target = to_file(ref, base)
        if target is None:
            continue
        file, fragment = target
        if not os.path.isfile(file):
            errors.append(f"{rel}: broken link {ref}")
        elif fragment and file.endswith(".html") and fragment not in pages[file].ids:
            errors.append(f"{rel}: no #{fragment} in {os.path.relpath(file, DIST)}")
    if not p.images:
        errors.append(f"{rel}: no share image")
    for image in p.images:
        target = to_file(image, base)
        if target is None or not os.path.isfile(target[0]):
            errors.append(f"{rel}: share image {image} has no file")
    for i, block in enumerate(p.ld):
        try:
            json.loads(block)
        except ValueError as e:
            errors.append(f"{rel}: JSON-LD block {i + 1} does not parse: {e}")
    if p.noindex:
        continue
    if len(p.canonical) != 1 or p.canonical[0] != base:
        errors.append(f"{rel}: canonical {p.canonical} is not {base}")
    for alt in p.alternates + p.markdown:
        target = to_file(alt, base)
        if target is None or not os.path.isfile(target[0]):
            errors.append(f"{rel}: alternate {alt} has no file")
    if not p.markdown and not NO_TWIN.match(rel.replace(os.sep, "/")):
        errors.append(f"{rel}: no Markdown twin")
    for seen, value, what in ((titles, p.title.strip(), "title"), (descriptions, p.description.strip(), "description")):
        if not value:
            errors.append(f"{rel}: no {what}")
        elif value in seen:
            errors.append(f"{rel}: same {what} as {seen[value]}")
        else:
            seen[value] = rel

if not stubs:
    with open(os.path.join(DIST, "sitemap.xml"), encoding="utf-8") as f:
        sitemap = f.read()
    if "<sitemapindex" in sitemap:
        parts = re.findall(r"<loc>([^<]+)</loc>", sitemap)
        if not parts:
            errors.append("sitemap.xml: an index with no sitemap")
        sitemap = ""
        for loc in parts:
            target = to_file(loc, SITE)
            if target is None or not os.path.isfile(target[0]):
                errors.append(f"sitemap.xml: {loc} has no file")
                continue
            with open(target[0], encoding="utf-8") as f:
                part = f.read()
            if "<urlset" not in part:
                errors.append(f"sitemap.xml: {loc} is not a urlset")
            if part.count("<url>") > 50_000:
                errors.append(f"sitemap.xml: {loc} has more than 50,000 addresses")
            sitemap += part
    locs = re.findall(r"<loc>([^<]+)</loc>", sitemap) + re.findall(r'hreflang="[^"]+" href="([^"]+)"', sitemap)
    for loc in locs:
        target = to_file(loc, SITE)
        if target is None or not os.path.isfile(target[0]):
            errors.append(f"sitemap.xml: {loc} has no file")
    indexed = {page_url(os.path.relpath(f, DIST)) for f, p in pages.items() if not p.noindex}
    for missing in sorted(indexed - set(re.findall(r"<loc>([^<]+)</loc>", sitemap))):
        errors.append(f"sitemap.xml: {missing} is missing")
    for name in ("llms.txt", "llms-full.txt"):
        with open(os.path.join(DIST, name), encoding="utf-8") as f:
            for link in re.findall(r"\((https?://[^)\s]+)\)", f.read()):
                target = to_file(link, SITE)
                if target is not None and not os.path.isfile(target[0]):
                    errors.append(f"{name}: {link} has no file")
    with open(os.path.join(DIST, "_redirects"), encoding="utf-8") as f:
        for line in f:
            if line.strip():
                _src, dst, _code = line.split()
                if not os.path.isfile(os.path.join(DIST, dst.lstrip("/"), "index.html")):
                    errors.append(f"_redirects: {dst} has no page")

# An item page's weight: build.py leaves parts out to keep it under the
# budget. A page over it even so is a warning, said well before the limit,
# and never keeps the hour's prices of thousands of others from being
# published; only a page over the limit (something went wrong) does.
ITEM_PAGE_BUDGET = 40_000
ITEM_PAGE_LIMIT = 60_000
heavy = []
for folder, _dirs, names in os.walk(os.path.join(DIST, "items")):
    if "index.html" not in names:
        continue
    size = os.path.getsize(os.path.join(folder, "index.html"))
    if size > ITEM_PAGE_LIMIT:
        errors.append(f"{os.path.relpath(folder, DIST)}/index.html: {size} bytes, over the limit of {ITEM_PAGE_LIMIT}")
    elif size > ITEM_PAGE_BUDGET:
        heavy.append((size, os.path.relpath(folder, DIST)))
if heavy:
    size, worst = max(heavy)
    print(f"{'::warning::' if os.environ.get('GITHUB_ACTIONS') else 'warning: '}{len(heavy)} item pages over their budget of {ITEM_PAGE_BUDGET} bytes, "
          f"the heaviest {worst} at {size}: published, but build.py's leanest level needs slimming")
files = sum(len(names) for _d, _s, names in os.walk(DIST))
if files >= FILE_BUDGET:
    errors.append(f"{files} files: over the budget of {FILE_BUDGET}")
for name in ("prices/search.json", "prices/data.json", "prices/slugs.json", "prices/scorecard.json", "prices/market-index.json", "prices/spots.json", "prices/moves.json"):
    path = os.path.join(DIST, name)
    if os.path.isfile(path):
        try:
            with open(path, encoding="utf-8") as f:
                json.load(f)
        except ValueError as e:
            errors.append(f"{name}: does not parse: {e}")
    elif not stubs and os.path.isdir(os.path.join(DIST, "items")):
        errors.append(f"{name}: missing")

checked = len(pages)
if errors:
    print("\n".join(errors))
    print(f"{len(errors)} problems in {checked} pages")
    sys.exit(1)
print(f"site check: {checked} pages, {files} files, no problems")
