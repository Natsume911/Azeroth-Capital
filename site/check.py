"""Checks a built site (SITE_DIST, default site/dist) the way a crawler sees
it, and exits with 1 on any problem:

- every internal link, image, stylesheet and icon points at a file, and
  every #anchor at an id on its page;
- each page has one canonical address pointing at itself, and its hreflang
  alternates and Markdown twin exist;
- no two pages share a title or a description;
- every JSON-LD block parses;
- every page's share image (og:image, twitter:image) is a file of the site;
- every sitemap address, llms.txt link and _redirects target exists.

    python3 site/check.py
    SITE_DIST=/tmp/old python3 site/check.py --stubs   # the redirect pages
"""
import html.parser
import json
import os
import re
import sys
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
DIST = os.environ.get("SITE_DIST") or os.path.join(HERE, "dist")
SITE = (os.environ.get("SITE_URL") or "https://azerothcapital.com/").rstrip("/") + "/"
errors = []


class Parsed(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.refs, self.ids, self.ld, self.canonical, self.alternates, self.markdown, self.images = [], set(), [], [], [], [], []
        self.title, self.description, self.noindex = "", "", False
        self._in_title, self._in_ld = False, False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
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
            for part in (a.get("srcset") or "").split(","):
                if part.strip():
                    self.refs.append(part.split()[0])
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
            self._in_ld = False

    def handle_data(self, data):
        if self._in_title:
            self.title += data
        if self._in_ld:
            self.ld[-1] += data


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
titles, descriptions = {}, {}
for full, p in sorted(pages.items()):
    rel = os.path.relpath(full, DIST)
    base = page_url(rel)
    if stubs:
        if len(p.canonical) != 1:
            errors.append(f"{rel}: {len(p.canonical)} canonical links")
        continue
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
    if not p.markdown:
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

checked = len(pages)
if errors:
    print("\n".join(errors))
    print(f"{len(errors)} problems in {checked} pages")
    sys.exit(1)
print(f"site check: {checked} pages, no problems")
