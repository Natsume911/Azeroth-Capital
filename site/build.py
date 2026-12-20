"""Builds the Azeroth Capital website (static: HTML and CSS, no framework, no
trackers, no external requests) into site/dist: English at the root,
Italian under it/, each page a folder (/addon/, /it/addon/).

    python3 site/build.py                       # the site, for azerothcapital.com
    SITE_URL=https://example.org/ python3 site/build.py
    REDIRECT_TO=https://azerothcapital.com/ SITE_DIST=/tmp/old python3 site/build.py

Besides the pages it writes what search engines and language models read:
absolute canonical and hreflang links, Open Graph tags, schema.org data,
sitemap.xml, robots.txt, llms.txt / llms-full.txt and a Markdown twin of
every page (<page>/index.html.md); and for Cloudflare Pages _headers,
_redirects (the old .html addresses) and 404.html.

REDIRECT_TO builds only small pages that send the old addresses (the
GitHub Pages site) to the same page on the new address.

MARKET_DATA (the hourly collector's folder) adds the price pages: /prices/,
one page per item (/items/<slug>/), per auction house (/markets/<house>/)
and per profession (/professions/<profession>/), the Blackwater arbitrage
page and the daily reports. SLUG_REGISTRY is the slug registry's file
(slugs.json.gz): read when it exists, and written back brought up to date
(to SLUG_REGISTRY_OUT instead, when set); see market.assign_slugs().
SCORECARD (scorecard.json.gz) is the bargain scorecard's record, read and
written back the same way (SCORECARD_OUT); see scorecard.py.

The texts are in content.py; the guides are Markdown files in
content/guides/<lang>/<slug>.md. Python's standard library only.
"""
import datetime
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from content import DUNGEON_LORE, ICONS, MARKET_TEXT, T  # noqa: E402
import freshness  # noqa: E402
import market  # noqa: E402
import scorecard  # noqa: E402

DIST = os.environ.get("SITE_DIST") or os.path.join(HERE, "dist")
# Where the site is served (absolute links need it).
SITE = (os.environ.get("SITE_URL") or "https://azerothcapital.com/").rstrip("/") + "/"
REDIRECT_TO = (os.environ.get("REDIRECT_TO") or "").strip()
REPO = "https://github.com/Natsume911/Azeroth-Capital"
RAW = "https://raw.githubusercontent.com/Natsume911/Azeroth-Capital/main"
DOWNLOAD = REPO + "/releases/latest"
ISSUES = REPO + "/issues"
CURSEFORGE = "https://www.curseforge.com/wow/addons/azeroth-capital"
DISCORD = "https://discord.gg/Mbw7CKqhy"
# Ownership codes from Google Search Console and Bing Webmaster Tools, when
# set (repository variables of the same names): they go in every page.
VERIFY = [("google-site-verification", os.environ.get("GOOGLE_SITE_VERIFICATION", "")), ("msvalidate.01", os.environ.get("BING_SITE_VERIFICATION", ""))]
GUIDES_DIR = os.path.join(HERE, "content", "guides")

# Output folder of each language. English is the default (the root, and the
# x-default alternate).
LANGS = ("en", "it")
DIRS = {"en": "", "it": "it/"}
DEFAULT = "en"

# The old addresses (one page each, .html) and where each lives now.
OLD = {"": "", "addon.html": "addon/", "bait-listings.html": "guides/bait-listings/", "privacy.html": "privacy/"}


def release():
    """The latest release's files, by kind: {"tag", "mac", "mac_intel",
    "win", "addon"}, each file a (url, megabytes) pair; "mac" is the Apple
    silicon disk image, "mac_intel" the Intel one (None for a release that
    has none: 0.14.3 was the first).

    The site workflow writes site/release.json from GitHub's API before the
    build, so every button points at a file that exists. Without it (a local
    build) the two fixed names are linked through /releases/latest/download
    and the macOS button, whose file name carries the version, goes to the
    releases page.

    "mac_signed" and "win_signed" say whether the release's own files are
    signed: the Release workflow labels each file it signed and notarized
    (docs/SIGNING.md), and the download page tells how to get past macOS's
    or Windows' warning only for a file that is not."""
    out = {
        "tag": "",
        "published": "",
        "mac": (DOWNLOAD, 0),
        "mac_intel": (DOWNLOAD, 0),
        "win": (DOWNLOAD + "/download/AzerothCapital-Windows-Setup.exe", 0),
        "addon": (DOWNLOAD + "/download/AzerothCapital-addon.zip", 0),
        "mac_signed": False,
        "win_signed": False,
    }
    try:
        with open(os.path.join(HERE, "release.json"), encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return out
    if not isinstance(data, dict):
        return out
    found, signed = {}, {}
    for a in data.get("assets") or []:
        name, url = str(a.get("name", "")), str(a.get("url", ""))
        if not url.startswith(REPO + "/releases/download/"):
            continue
        kind = ("mac_intel" if name.endswith("-intel.dmg") else "mac") if name.endswith(".dmg") else {
            "AzerothCapital-Windows-Setup.exe": "win",
            "AzerothCapital-addon.zip": "addon",
        }.get(name)
        if kind:
            found[kind] = (url, round(float(a.get("size") or 0) / 1_048_576))
            signed[kind] = signed_label(str(a.get("label") or ""), kind)
    # A release still being built has some files and not others: until it
    # has them all, every button goes to the releases page, where what
    # exists is listed.
    if all(k in found for k in ("mac", "win", "addon")):
        out["mac_intel"] = None
        out.update(found)
        out["mac_signed"] = all(signed.get(k, True) for k in ("mac", "mac_intel") if k in found)
        out["win_signed"] = signed.get("win", False)
        out["tag"] = str(data.get("tag") or "")
        published = str(data.get("published") or "")[:10]
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", published):
            out["published"] = published
    elif found:
        out.update({k: (DOWNLOAD, 0) for k in ("mac", "mac_intel", "win", "addon")})
    return out


def signed_label(label, kind):
    """Whether a release file's label says it was signed: the Release
    workflow uploads a Mac disk image Apple notarized as "<name> (signed
    and notarized)" and a signed Windows installer as "<name> (signed)"
    (a disk image only signed would still be stopped by macOS)."""
    if kind in ("mac", "mac_intel"):
        return label.endswith("(signed and notarized)")
    return label.endswith("(signed)")


def version():
    """The version the download buttons give: the latest release's tag
    when release.json names it, else the one in Cargo.toml (the app's and
    the addon's; a local build)."""
    tag = str(release().get("tag") or "")
    m = re.fullmatch(r"v?(\d+\.\d+\.\d+)", tag)
    if m:
        return m.group(1)
    with open(os.path.join(HERE, "..", "Cargo.toml"), encoding="utf-8") as f:
        m = re.search(r'^version = "([^"]+)"', f.read(), re.M)
    return m.group(1) if m else ""


# ------------------------------------------------------------ Markdown

def slugify(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-") or "section"


def inline(text, up=""):
    """A line of the Markdown subset as HTML: `code`, **bold**, *italic*,
    [text](url). A link starting with / is made relative to the page (`up`:
    its way back to the site's root), so the site works in any folder."""
    out = []
    for part in re.split(r"(`[^`]+`)", text):
        if len(part) >= 2 and part[0] == part[-1] == "`":
            out.append("<code>" + html.escape(part[1:-1]) + "</code>")
            continue
        s = html.escape(part, quote=False)

        def link(m):
            target = m.group(2).replace('"', "&quot;")
            if target.startswith("/") and not target.startswith("//"):
                target = (up + target[1:]) or "./"
            return f'<a href="{target}">{m.group(1)}</a>'

        s = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, s)
        s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
        s = re.sub(r"(?<![\w*])\*(?![\s*])(.+?)(?<![\s*])\*(?![\w*])", r"<em>\1</em>", s)
        out.append(s)
    return "".join(out)


MARK = re.compile(r"^([-*]|\d+\.)\s+(.*)$")
SUBMARK = re.compile(r"^\s{2,}([-*]|\d+\.)\s+(.*)$")


def _list(lines, i, up):
    """A list from line i: (html, next line). Items may wrap onto indented
    lines, hold one level of sub-items, and be split by blank lines."""
    ordered = lines[i][0].isdigit()
    items = []  # [text lines, [sub-item text lines], sub-list ordered]
    n = len(lines)
    while i < n:
        line = lines[i]
        if not line.strip():
            j = i + 1
            while j < n and not lines[j].strip():
                j += 1
            m = MARK.match(lines[j]) if j < n else None
            if (m and m.group(1)[0].isdigit() == ordered) or (j < n and SUBMARK.match(lines[j]) and items):
                i = j
                continue
            break
        if line.startswith("#") or line.startswith(">"):
            break
        m = MARK.match(line)
        if m:
            if m.group(1)[0].isdigit() != ordered:
                break
            items.append([[m.group(2)], [], False])
        elif SUBMARK.match(line) and items:
            m = SUBMARK.match(line)
            items[-1][1].append([m.group(2)])
            items[-1][2] = m.group(1)[0].isdigit()
        elif items:
            (items[-1][1][-1] if items[-1][1] else items[-1][0]).append(line.strip())
        else:
            break
        i += 1
    tag = "ol" if ordered else "ul"
    body = ""
    for text, subs, sub_ordered in items:
        sub = ""
        if subs:
            st = "ol" if sub_ordered else "ul"
            sub = f"<{st}>" + "".join(f"<li>{inline(' '.join(s), up)}</li>" for s in subs) + f"</{st}>"
        body += f"<li>{inline(' '.join(text), up)}{sub}</li>"
    return f"<{tag}>{body}</{tag}>", i


def markdown(text, up="", anchors=False):
    """The Markdown subset the guides and the changelog use, as HTML:
    ## and ### headings (with ids when `anchors`), paragraphs, - and 1.
    lists with one level of sub-items, > quotes, and the inline marks."""
    lines = text.replace("\r\n", "\n").split("\n")
    out, para, i = [], [], 0

    def flush():
        if para:
            out.append("<p>" + inline(" ".join(x.strip() for x in para), up) + "</p>")
            para.clear()

    while i < len(lines):
        line = lines[i]
        if not line.strip():
            flush()
            i += 1
            continue
        m = re.match(r"^(#{1,4})\s+(.*?)\s*#*$", line)
        if m:
            flush()
            level = max(2, len(m.group(1)))
            title = m.group(2)
            ident = f' id="{slugify(title)}"' if anchors else ""
            out.append(f"<h{level}{ident}>{inline(title, up)}</h{level}>")
            i += 1
            continue
        if line.startswith(">"):
            flush()
            quote = []
            while i < len(lines) and lines[i].startswith(">"):
                quote.append(lines[i][1:].lstrip())
                i += 1
            out.append("<blockquote>" + markdown("\n".join(quote), up) + "</blockquote>")
            continue
        if MARK.match(line):
            flush()
            block, i = _list(lines, i, up)
            out.append(block)
            continue
        para.append(line)
        i += 1
    flush()
    return "\n".join(out)


def front_matter(text):
    """(fields, body) of a Markdown file opening with --- key: value ---."""
    text = text.replace("\r\n", "\n")
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---", 4)
    if end < 0:
        return {}, text
    fields = {}
    for line in text[4:end].split("\n"):
        if ":" in line:
            key, value = line.split(":", 1)
            fields[key.strip()] = value.strip().strip('"').strip("'")
    return fields, text[end + 4:].lstrip("\n")


def load_guides():
    """{lang: [guide, …]} by their order; a guide is a dict with slug,
    title, description, date, updated, order, cta ("none": no line about
    the addon after its opening) and body."""
    out = {lang: [] for lang in LANGS}
    for lang in LANGS:
        folder = os.path.join(GUIDES_DIR, lang)
        if not os.path.isdir(folder):
            continue
        for name in sorted(os.listdir(folder)):
            slug = name[:-3]
            if not name.endswith(".md") or not re.fullmatch(r"[a-z0-9][a-z0-9-]*", slug):
                continue
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                fields, body = front_matter(f.read())
            if not fields.get("title"):
                continue
            date = fields.get("date", "")
            try:
                order = int(fields.get("order", "99"))
            except ValueError:
                order = 99
            out[lang].append({
                "slug": slug, "title": fields["title"], "description": fields.get("description", ""),
                "date": date, "updated": fields.get("updated") or date, "order": order, "cta": fields.get("cta", ""), "body": body,
            })
        out[lang].sort(key=lambda g: (g["order"], g["slug"]))
    return out


def changelog(count=6):
    """The latest `count` versions of CHANGELOG.md: [(version, Markdown)]."""
    try:
        with open(os.path.join(ROOT, "CHANGELOG.md"), encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return []
    parts = re.split(r"(?m)^## +(.+?)\s*$", text)
    versions = []
    for k in range(1, len(parts) - 1, 2):
        name = parts[k].strip()
        if name.lower() == "unreleased":
            continue
        # A link to a file of the repository (docs/VENDOR_FLIPPING.md) is
        # relative to CHANGELOG.md on GitHub: on the site it points there.
        body = re.sub(r"\]\((?!https?://|/|#|mailto:)([^)\s]+)\)", lambda m: f"]({REPO}/blob/main/{m.group(1)})", parts[k + 1].strip())
        versions.append((name, body))
        if len(versions) == count:
            break
    return versions


def git_date(path):
    """The date (YYYY-MM-DD) of the last commit touching `path`, or ""."""
    try:
        out = subprocess.run(["git", "log", "-1", "--format=%cs", "--", path], cwd=ROOT, capture_output=True, text=True, timeout=10)
        return out.stdout.strip() if re.fullmatch(r"\d{4}-\d{2}-\d{2}", out.stdout.strip()) else ""
    except (OSError, subprocess.SubprocessError):
        return ""


# ------------------------------------------------------------ addresses

def url(lang, key=""):
    """Absolute address of page `key` ("" = home, "addon/", …) in `lang`."""
    return SITE + DIRS[lang] + key


def twin(lang, key=""):
    """Absolute address of a page's Markdown twin (llmstxt.org convention)."""
    return url(lang, key) + "index.html.md"


# The motion's hidden starting states apply only when the script runs.
MOTION_HEAD = '<script>document.documentElement.classList.add("js")</script>\n'
MOTION_KEYS = {"app/"}  # the video stops when it is scrolled away


class Page:
    """One page: where it is, what it says, and what goes in its head."""

    def __init__(self, lang, key, title, description, **kw):
        self.lang, self.key, self.title, self.description = lang, key, title, description
        self.body = kw.get("body", "")
        self.md = kw.get("md", "")
        self.ld = kw.get("ld", [])
        self.crumbs = kw.get("crumbs", [])
        self.lastmod = kw.get("lastmod", "")
        self.noindex = kw.get("noindex", False)
        self.absolute = kw.get("absolute", False)  # links from the site's root
        self.og_type = kw.get("og_type", "website")
        self.preload = kw.get("preload", "")
        self.nav = kw.get("nav", "")
        self.script = kw.get("script", "")
        # Only the app's page has a script of its own (motion.js); every
        # other page stays still.
        self.motion = kw.get("motion", key in MOTION_KEYS)
        # Its share image (site/og.js draws it): a title, a line under it,
        # and the screenshot beside them, if any.
        self.og_title = kw.get("og_title", "")
        self.og_shot = kw.get("og_shot", "")
        # A Markdown twin (pages that have none: the item and A-to-Z price
        # pages, for the file budget), and a share image shared by a kind of
        # page (the price pages').
        self.twin = kw.get("twin", True)
        self.og_name = kw.get("og_name", "")

    @property
    def up(self):
        """The way back to the site's root from this page's folder."""
        return "/" if self.absolute else "../" * (DIRS[self.lang] + self.key).count("/")

    def href(self, lang, key="", anchor=""):
        """A link from this page to page `key` in `lang`."""
        if self.absolute:
            return "/" + DIRS[lang] + key + anchor
        if lang == self.lang and key == self.key and anchor:
            return anchor
        return ((self.up + DIRS[lang] + key) or "./") + anchor

    def asset(self, name):
        return self.up + "assets/" + name


EXISTS = set()  # (lang, key) of every page built
OG_DIR = os.path.join(HERE, "assets", "og")


def og_file(lang, key):
    """The share image's file name for page `key` in `lang` (site/og.js)."""
    return f"{lang}-{key.strip('/').replace('/', '-') or 'home'}.png"


def og_image(p):
    """The absolute address of a page's share image: its own when drawn."""
    name = p.og_name or og_file(p.lang, p.key)
    return SITE + "assets/og/" + name if not p.noindex and os.path.isfile(os.path.join(OG_DIR, name)) else SITE + "assets/og.png"
CSS = ""  # the stylesheet's file name under assets/, with its hash
MJS = ""  # the price pages' script, the same way
HJS = ""  # the app page's script (motion.js), the same way
MARKET = None  # the market data (market.Market) when MARKET_DATA is set
SCORE = None  # the bargain scorecard's numbers (scorecard.summary), with MARKET
SCORE_DOC = None  # and its record (scorecard.json.gz), brought up to date



# ------------------------------------------------------------ pieces

def esc(s):
    return html.escape(s)


def icon(name):
    return f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{ICONS[name]}</svg>'


SHOT_H = {"farm": 1118}


def shot(p, key, alt, eager=False, sizes="(max-width: 980px) 94vw, 1100px"):
    """A screenshot of the app (WebP, two widths); the Italian pages show
    the app in Italian."""
    name = f"shot-{key}{'-it' if p.lang == 'it' else ''}"
    h = SHOT_H.get(key, 1250)
    load = 'fetchpriority="high"' if eager else 'loading="lazy"'
    return (f'<img src="{p.asset(name + "-2000.webp")}" srcset="{p.asset(name + "-1000.webp")} 1000w, {p.asset(name + "-2000.webp")} 2000w" '
            f'sizes="{sizes}" width="2000" height="{h}" alt="{esc(alt)}" {load} decoding="async">')


def md_list(items):
    return "\n".join(f"- {x}" for x in items)


def section_head(title, sub="", kicker="", tag="h2"):
    k = f'<p class="kicker">{esc(kicker)}</p>' if kicker else ""
    s = f'<p class="sub">{esc(sub)}</p>' if sub else ""
    return f'<header class="section-head" data-reveal>{k}<{tag}>{esc(title)}</{tag}>{s}</header>'


def faq_html(pairs):
    return '<div class="faq-list">' + "".join(
        f'<details><summary><span>{esc(q)}</span>{icon("plus")}</summary><div class="answer"><p>{esc(a)}</p></div></details>' for q, a in pairs
    ) + "</div>"


def faq_md(pairs):
    return "\n\n".join(f"### {q}\n\n{a}" for q, a in pairs)


def world_credit(t):
    text = esc(t["footer_world"])
    text = text.replace("Efficient Games", '<a href="https://efficient.games">Efficient Games</a>', 1)
    return text.replace("CC BY 4.0", '<a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>', 1)


def ctas(*buttons):
    return '<div class="ctas">' + "".join(f'<a class="btn{(" " + cls) if cls else ""}" href="{href}">{esc(text)}</a>' for cls, href, text in buttons) + "</div>"


def cta_band(p):
    """The closing band: the addon from CurseForge, the optional app beside
    it, and one line to the Discord and the feedback page."""
    t = T[p.lang]
    ask = (f'<p class="talk">{esc(t["cta_band_ask"])} <a href="{DISCORD}">{esc(t["community_discord"])}</a> · '
           f'<a href="{p.href(p.lang, "feedback/")}">{esc(t["community_feedback"])}</a></p>')
    return (f'<section class="band cta-band"><div class="wrap"><h2>{esc(t["cta_band_title"])}</h2><p class="sub">{esc(t["cta_band_text"])}</p>'
            + ctas(("primary big", CURSEFORGE, t["cta_addon"]), ("big", p.href(p.lang, "app/"), t["cta_app"])) + ask + "</div></section>")


def breadcrumbs(p):
    if not p.crumbs:
        return ""
    t = T[p.lang]
    items = [f'<li><a href="{p.href(p.lang, "")}">{esc(t["home"])}</a></li>']
    for name, key in p.crumbs:
        if key == p.key:
            items.append(f'<li aria-current="page">{esc(name)}</li>')
        else:
            items.append(f'<li><a href="{p.href(p.lang, key)}">{esc(name)}</a></li>')
    return f'<nav class="crumbs" aria-label="Breadcrumb"><ol>{"".join(items)}</ol></nav>'


def page_hero(p, kicker, h1, lead, buttons=(), extra="", narrow=False):
    k = f'<p class="kicker">{esc(kicker)}</p>' if kicker else ""
    return (f'<section class="page-hero"><div class="wrap{" narrow" if narrow else ""}">{breadcrumbs(p)}{k}<h1>{esc(h1)}</h1>'
            f'<p class="lead">{esc(lead)}</p>{ctas(*buttons) if buttons else ""}{extra}</div></section>')


MONTHS = {
    "en": ("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"),
    "it": ("gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"),
}


def day(iso, lang):
    """2026-12-14 as "14 December 2026" / "14 dicembre 2026"."""
    m = re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", iso or "")
    if not m or not 1 <= int(m.group(2)) <= 12:
        return iso
    return f"{int(m.group(3))} {MONTHS[lang][int(m.group(2)) - 1]} {m.group(1)}"


# ------------------------------------------------------------ structured data

def org():
    return {
        "@type": "Organization", "@id": SITE + "#organization", "name": "Azeroth Capital", "url": SITE,
        "logo": {"@type": "ImageObject", "url": SITE + "assets/icon-1024.png", "width": 1024, "height": 1024},
        "sameAs": [REPO, CURSEFORGE, DISCORD],
    }


def website():
    return {"@type": "WebSite", "@id": SITE + "#website", "name": "Azeroth Capital", "url": SITE, "inLanguage": list(LANGS), "publisher": {"@id": SITE + "#organization"}}


def app_ld(lang):
    t = T[lang]
    return {
        "@type": "SoftwareApplication", "@id": url(lang) + "#app", "name": "Azeroth Capital", "alternateName": "AzerothCapital",
        "description": t["description"], "applicationCategory": "GameApplication", "applicationSubCategory": "World of Warcraft addon",
        "operatingSystem": "macOS 14, Windows 10, Windows 11", "softwareVersion": version(), "url": url(lang), "downloadUrl": url(lang, "download/"),
        "installUrl": CURSEFORGE,
        "image": SITE + "assets/og.png", "screenshot": SITE + "assets/shot-today-2000.webp", "inLanguage": list(LANGS),
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"}, "publisher": {"@id": SITE + "#organization"},
    }


# The promotional video (site/assets/video): one cut per language, its
# poster, its length.
VIDEO_SECONDS = {"en": 44, "it": 44}


def video_ld(lang):
    t = T[lang]
    return {
        "@type": "VideoObject", "@id": url(lang) + "#video", "name": t["video_title"], "description": t["video_sub"],
        "thumbnailUrl": SITE + f"assets/video/promo-{lang}-poster.webp", "contentUrl": SITE + f"assets/video/promo-{lang}.mp4",
        "uploadDate": "2026-12-14", "duration": f"PT{VIDEO_SECONDS[lang]}S", "inLanguage": lang, "publisher": {"@id": SITE + "#organization"},
    }


def video_src(p, name):
    """A video's address with its content's hash, so a browser that kept
    an earlier cut asks for the new one."""
    with open(os.path.join(HERE, "assets", "video", name), "rb") as f:
        return p.asset("video/" + name) + "?v=" + hashlib.sha256(f.read()).hexdigest()[:10]


def video_html(p, lang):
    t = T[lang]
    return (f'<section class="section video-band"><div class="wrap">{section_head(t["video_title"], t["video_sub"])}'
            f'<div class="frame promo"><video controls playsinline preload="metadata" width="1920" height="1080" '
            f'poster="{video_src(p, f"promo-{lang}-poster.webp")}" aria-label="{esc(t["video_title"])}">'
            f'<source src="{video_src(p, f"promo-{lang}.mp4")}" type="video/mp4"></video></div></div></section>')


def faq_ld(pairs):
    return {"@type": "FAQPage", "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in pairs]}


def graph(p):
    canonical = url(p.lang, p.key)
    nodes = [org(), website()]
    webpage = {"@type": "WebPage", "@id": canonical + "#webpage", "url": canonical, "name": p.title, "description": p.description,
               "inLanguage": p.lang, "isPartOf": {"@id": SITE + "#website"}}
    if p.crumbs:
        t = T[p.lang]
        trail = [(t["home"], "")] + list(p.crumbs)
        nodes.append({"@type": "BreadcrumbList", "@id": canonical + "#breadcrumb", "itemListElement": [
            {"@type": "ListItem", "position": i + 1, "name": name, "item": url(p.lang, key)} for i, (name, key) in enumerate(trail)]})
        webpage["breadcrumb"] = {"@id": canonical + "#breadcrumb"}
    nodes.append(webpage)
    nodes += p.ld
    data = json.dumps({"@context": "https://schema.org", "@graph": nodes}, ensure_ascii=False)
    return '<script type="application/ld+json">' + data.replace("</", "<\\/") + "</script>\n"


# ------------------------------------------------------------ layout

NAV = (("addon/", "nav_addon"), ("app/", "nav_app"), ("enchanting/", "nav_enchanting"), ("guides/", "nav_guides"), ("faq/", "nav_faq"))


def head(p):
    t = T[p.lang]
    canonical = url(p.lang, p.key)
    langs = [lang for lang in LANGS if (lang, p.key) in EXISTS]
    alternates = ""
    if len(langs) > 1 and not p.noindex:
        alternates = "".join(f'<link rel="alternate" hreflang="{lang}" href="{url(lang, p.key)}">\n' for lang in langs)
        if (DEFAULT, p.key) in EXISTS:
            alternates += f'<link rel="alternate" hreflang="x-default" href="{url(DEFAULT, p.key)}">\n'
    locale = {"en": "en_US", "it": "it_IT"}[p.lang]
    verify = "".join(f'<meta name="{name}" content="{esc(code)}">\n' for name, code in VERIFY if re.fullmatch(r"[A-Za-z0-9_-]{8,128}", code or ""))
    robots = "noindex, follow" if p.noindex else "index, follow, max-image-preview:large, max-snippet:-1"
    canon = "" if p.noindex else f'<link rel="canonical" href="{canonical}">\n' + (f'<link rel="alternate" type="text/markdown" href="{twin(p.lang, p.key)}">\n' if p.twin else "")
    return f"""<!doctype html>
<html lang="{p.lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(p.title)}</title>
<meta name="description" content="{esc(p.description)}">
<meta name="robots" content="{robots}">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#0F0E0C">
<meta property="og:type" content="{p.og_type}">
<meta property="og:site_name" content="Azeroth Capital">
<meta property="og:locale" content="{locale}">
<meta property="og:url" content="{canonical}">
<meta property="og:title" content="{esc(p.title)}">
<meta property="og:description" content="{esc(p.description)}">
<meta property="og:image" content="{og_image(p)}">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{esc(p.title)}">
<meta name="twitter:description" content="{esc(p.description)}">
<meta name="twitter:image" content="{og_image(p)}">
<meta property="og:image:alt" content="{esc(p.og_title or p.title)}">
{verify}<link rel="icon" type="image/png" href="{p.asset('favicon.png')}">
<link rel="apple-touch-icon" href="{p.asset('apple-touch-icon.png')}">
{canon}{alternates}<link rel="preload" href="{p.asset('fonts/cinzel-latin-600-normal.woff2')}" as="font" type="font/woff2" crossorigin>
{p.preload}{MOTION_HEAD if p.motion else ""}<link rel="stylesheet" href="{p.asset(CSS)}">
{"" if p.noindex else graph(p)}</head>
"""


def header(p):
    t = T[p.lang]
    other = next(lang for lang in LANGS if lang != p.lang)
    switch_key = p.key if (other, p.key) in EXISTS else ""
    links = "".join(
        f'<a href="{p.href(p.lang, key)}"{" aria-current=\"page\"" if p.nav == key else ""}>{esc(t[label])}</a>' for key, label in NAV
    )
    if MARKET:
        # The price pages are in English: the Italian pages link to them.
        links = (f'<a href="{p.href("en", "prices/")}"{" aria-current=\"page\"" if p.nav == "prices/" else ""}'
                 f'{"" if p.lang == "en" else " hreflang=\"en\""}>{esc(t["nav_prices"])}</a>') + links
    lang_link = f'<a class="lang" href="{p.href(other, switch_key)}" hreflang="{other}" lang="{other}">{esc(t["other_lang"])}</a>'
    discord = f'<a class="lang discord" href="{DISCORD}" title="{esc(t["discord_label"])}">{icon("chat")}<span>Discord</span></a>'
    download = f'<a class="btn primary small" href="{p.href(p.lang, "download/", "#dl-addon")}">{esc(t["nav_get"])}</a>'
    return f"""<body>
<a class="skip" href="#main">{esc(t['skip'])}</a>
<header class="top">
  <div class="top-in">
    <a class="brand" href="{p.href(p.lang, '')}"><img src="{p.asset('mark.svg')}" alt="" width="28" height="29"><span>AZEROTH <em>CAPITAL</em></span></a>
    <nav class="nav" aria-label="{esc(t['menu'])}">{links}</nav>
    <div class="top-actions">{discord}{lang_link}{download}
      <details class="mnav"><summary aria-label="{esc(t['menu'])}">{icon('menu')}</summary>
        <nav aria-label="{esc(t['menu'])}">{links}<a href="{p.href(p.lang, 'download/', '#dl-addon')}">{esc(t['nav_get'])}</a><a href="{DISCORD}">Discord</a>{lang_link}</nav>
      </details>
    </div>
  </div>
</header>
"""


def footer(p):
    t = T[p.lang]
    L = p.lang

    def col(title, items):
        return f'<div class="foot-col"><h2>{esc(title)}</h2><ul>' + "".join(f'<li><a href="{h}">{esc(x)}</a></li>' for x, h in items) + "</ul></div>"

    cols = (
        col(t["foot_product"], [(t["nav_addon"], p.href(L, "addon/")), (t["nav_app"], p.href(L, "app/")), (t["nav_enchanting"], p.href(L, "enchanting/")), (t["nav_download"], p.href(L, "download/"))])
        + col(t["foot_resources"], ([(t["nav_prices"], p.href("en", "prices/")), (t["nav_reports"], p.href("en", "reports/"))] if MARKET else [])
              + ([(MT["live_title"], p.href(L, "guides/", "#live"))] if MARKET and live_hubs() else []) + [(t["nav_guides"], p.href(L, "guides/")), (t["nav_faq"], p.href(L, "faq/")), (t["nav_changelog"], p.href(L, "changelog/"))])
        + col(t["foot_project"], [(t["nav_about"], p.href(L, "about/")), ("Discord", DISCORD), (t["nav_feedback"], p.href(L, "feedback/")), (t["nav_press"], p.href(L, "press/")), ("GitHub", REPO), ("CurseForge", CURSEFORGE)])
        + col(t["foot_legal"], [(t["nav_privacy"], p.href(L, "privacy/"))])
    )
    script = f"<script>{p.script}</script>\n" if p.script else ""
    if p.motion:
        script += f'<script src="{p.asset(HJS)}" defer></script>\n'
    if 'class="dg-' in p.body:
        # A dungeon picture Blizzard's image service does not serve is taken
        # away, leaving the card or banner plain, never a broken image.
        script += ("<script>document.querySelectorAll('img.dg-art,img.dg-banner-img').forEach(function(i){"
                   "function gone(){i.remove()}if(i.complete&&!i.naturalWidth)gone();else i.addEventListener('error',gone)})</script>\n")
    return f"""<footer class="foot">
  <div class="wrap">
    <div class="foot-grid">
      <div class="foot-brand"><a class="brand" href="{p.href(L, '')}"><img src="{p.asset('mark.svg')}" alt="" width="24" height="25"><span>AZEROTH <em>CAPITAL</em></span></a><p>{esc(t['tagline'])}</p></div>
      {cols}
    </div>
    <div class="foot-base">
      <p>{esc(t['footer_disclaimer'])}{(" " + esc(t["footer_icons"])) if "https://render.worldofwarcraft.com/" in p.body else ""}</p>
      <p class="credits"><a href="https://umbralmarket.com/forever">{esc(t['footer_data'])}</a> · <a href="https://auctionhouse.tk.gg">{esc(t['footer_tk'])}</a> · {world_credit(t)}</p>
    </div>
  </div>
</footer>
{script}</body>
</html>
"""


def render(p):
    return head(p) + header(p) + f'<main id="main">\n{p.body}\n</main>\n' + footer(p)


# ------------------------------------------------------------ pages

def signing_note(t, rel, kind):
    """What to expect when the file opens, as lines: while the latest
    release's file is not signed, why macOS or Windows asks to confirm and
    what to click; else that it is signed."""
    if kind not in ("mac", "win"):
        return ()
    if rel[kind + "_signed"]:
        return (t["dl_signed"][kind],)
    return t["dl_unsigned"][kind]


def download_cards(p, compact=False):
    """One card per download: the addon first (CurseForge its main button,
    the .zip beside it), then the optional apps, each with a direct link to
    the latest file. The Mac card offers Apple silicon first and Intel
    beside it, with how to tell them apart; the page's script marks the
    app of the visitor's system, and picks the Mac's processor where the
    browser says it (OS_SCRIPT)."""
    t = T[p.lang]
    rel = release()
    cards = ""
    for i, (kind, system, name, needs, how) in enumerate(t["dl_items"]):
        link, size = rel[kind]
        file = link.rsplit("/", 1)[-1] if "/download/" in link else ""
        meta = " · ".join(x for x in (file, f"{size} MB" if size else "") if x)
        extra = f'<a class="btn" href="{esc(link)}">{esc(t["dl_zip"])}</a>' if kind == "addon" else ""
        which = ""
        # The Mac: Apple silicon (the main button) and Intel beside it; the
        # script swaps them on an Intel Mac whose browser says so.
        intel = rel.get("mac_intel") if kind == "mac" else None
        if intel:
            extra = (f'<a class="btn" href="{esc(intel[0])}" data-mac="intel" data-main="{esc(t["dl_mac_intel_main"])}" data-alt="{esc(t["dl_mac_intel"])}">{esc(t["dl_mac_intel"])}</a>')
            ifile = intel[0].rsplit("/", 1)[-1] if "/download/" in intel[0] else ""
            if ifile:
                meta = " · ".join(x for x in (meta, ifile, f"{intel[1]} MB" if intel[1] else "") if x)
            which = f'<p class="which">{esc(t["dl_which_mac"])}</p>'
        main = (f'<a class="btn primary" href="{esc(link)}" data-mac="arm" data-main="{esc(t["dl_mac_arm"])}" data-alt="{esc(t["dl_mac_arm_alt"])}">{esc(t["dl_mac_arm"])}</a>'
                if intel else f'<a class="btn primary" href="{esc(link)}">{esc(t["dl_button"])}</a>')
        if kind == "addon":
            main = f'<a class="btn primary" href="{CURSEFORGE}">{esc(t["dl_cf"])}</a>'
        note = "<br>".join(esc(x) for x in signing_note(t, rel, kind))
        badge = t["dl_start"] if kind == "addon" else t["dl_for_you"]
        cards += (f'<article class="dl{" main" if kind == "addon" else ""}" id="dl-{kind}"><p class="badge">{esc(badge)}</p><p class="kicker">{esc(system)}</p><h2>{esc(name)}</h2>'
                  f'<p class="needs">{esc(needs)}</p><div class="btns">{main}{extra}</div>{which}'
                  + (f'<p class="file">{esc(meta)}</p>' if meta else "")
                  + ("" if compact else f'<p class="how">{esc(how)}</p>' + (f'<p class="sign">{note}</p>' if note else "")) + "</article>")
    return f'<div class="dl-grid">{cards}</div>'


def guide_cards(p, guides, limit=None):
    t = T[p.lang]
    items = guides[:limit] if limit else guides
    return '<div class="guide-grid">' + "".join(
        f'<a class="guide-card" href="{p.href(p.lang, "guides/" + g["slug"] + "/")}" data-reveal style="--d:{i % 3}"><h3>{esc(g["title"])}</h3><p>{esc(g["description"])}</p>'
        f'<span class="more">{esc(t["read_guide"])} {icon("arrow")}</span></a>' for i, g in enumerate(items)
    ) + "</div>"


def showcase_md(items):
    return "\n\n".join(f"### {title}\n\n{text}\n\n{md_list(points)}" for _key, _k, title, text, points in items)


def app_rows(p, items, links):
    """The app's pages one under the other: what each does, and its
    screenshot beside it (a click opens it full size)."""
    rows = ""
    for key, kicker, title, text, points in items:
        full = p.asset(f"shot-{key}{'-it' if p.lang == 'it' else ''}-2000.webp")
        rows += (f'<article class="feat shot-row"><div class="feat-text"><p class="kicker">{esc(kicker)}</p><h3>{esc(title)}</h3>'
                 f'<p>{esc(text)}</p>{plain_list(points)}{ctas(("", *links[key])) if key in links else ""}</div>'
                 f'<a class="frame" href="{full}">{shot(p, key, title, sizes=HALF)}</a></article>')
    return f'<div class="feats">{rows}</div>'


def plain_list(items):
    return '<ul class="plain">' + "".join(f"<li>{esc(x)}</li>" for x in items) + "</ul>"


def facts_list(pairs):
    """Name and what it is, one under the other: a list, not cards."""
    return '<dl class="facts">' + "".join(f"<div><dt>{esc(a)}</dt><dd>{esc(b)}</dd></div>" for a, b in pairs) + "</dl>"


# ---------------------------------------------------- pictures of the game
# A picture of the addon in the game is a file the owner adds:
# assets/game-<name>[-it]-1000.webp (and -2000), listed in site/README.md.
# While a file is missing its block has no picture: the app's screenshots
# (a demo market, made-up items) never stand in for the game.
WIDE = "(max-width: 980px) 94vw, 1100px"  # a picture across the page
HALF = "(max-width: 900px) 94vw, 540px"  # a picture beside its text


def webp_size(path):
    """(width, height) of a WebP file, from its header (lossy, lossless or
    extended), or None."""
    with open(path, "rb") as f:
        head = f.read(30)
    if len(head) < 30 or head[:4] != b"RIFF" or head[8:12] != b"WEBP":
        return None
    kind = head[12:16]
    if kind == b"VP8 " and head[23:26] == b"\x9d\x01\x2a":
        return int.from_bytes(head[26:28], "little") & 0x3FFF, int.from_bytes(head[28:30], "little") & 0x3FFF
    if kind == b"VP8L" and head[20] == 0x2F:
        b = int.from_bytes(head[21:25], "little")
        return (b & 0x3FFF) + 1, ((b >> 14) & 0x3FFF) + 1
    if kind == b"VP8X":
        return int.from_bytes(head[24:27], "little") + 1, int.from_bytes(head[27:30], "little") + 1
    return None


def game_files(lang, name):
    """The files of a picture of the game as [(width, file name)], the
    largest last, each with the width it really has: the Italian one on the
    Italian pages when there is one, else the English one; [] while none
    was added."""
    for base in ([f"game-{name}-it"] if lang == "it" else []) + [f"game-{name}"]:
        found = []
        for w in (1000, 2000):
            path = os.path.join(HERE, "assets", f"{base}-{w}.webp")
            if os.path.isfile(path):
                found.append(((webp_size(path) or (w, 0))[0], f"{base}-{w}.webp"))
        if found:
            return sorted(found)
    return []


def game_pic(p, name, sizes=HALF, eager=False):
    """A picture of the game in its frame, captioned, or "" while its file
    is missing. Its description and caption are content.py's `game_pics`."""
    files = game_files(p.lang, name)
    if not files:
        return ""
    alt, caption = T[p.lang]["game_pics"][name]
    size = webp_size(os.path.join(HERE, "assets", files[-1][1])) or (files[-1][0], round(files[-1][0] * 10 / 16))
    load = 'fetchpriority="high"' if eager else 'loading="lazy"'
    srcset = ", ".join(f"{p.asset(f)} {w}w" for w, f in files)
    return (f'<figure class="game-pic"><div class="frame"><img src="{p.asset(files[-1][1])}" srcset="{srcset}" sizes="{sizes}" width="{size[0]}" height="{size[1]}" '
            f'alt="{esc(alt)}" {load} decoding="async"></div><figcaption>{esc(caption)}</figcaption></figure>')


def says(t, lines):
    """Lines the addon writes in the game, word for word."""
    if not lines:
        return ""
    return (f'<div class="says"><p class="says-h">{esc(t["says"])}</p><ul>' + "".join(f"<li>{esc(x)}</li>" for x in lines) + "</ul></div>")


# ---------------------------------------------------- the home's price table
# Materials most players know, in this order, when the default house sells
# them now; the most traded fill the table when few of them are there.
LEDGER_NAMES = ("Arcane Crystal", "Thorium Bar", "Runecloth", "Dreamfoil", "Black Lotus", "Large Brilliant Shard", "Illusion Dust",
                "Rugged Leather", "Mooncloth", "Arcanite Bar", "Essence of Undeath", "Major Mana Potion")
LEDGER_ROWS = 7


def spark_svg(points):
    """The market value's last days as a small line (no axis: the row's
    numbers say the level and the change)."""
    if len(points) < 3:
        return ""
    W, H, pad = 72, 22, 2
    d0, d1 = points[0][0], points[-1][0]
    lo, hi = min(v for _d, v in points), max(v for _d, v in points)
    span = (hi - lo) or 1
    path = " ".join(("L" if i else "M") + f"{pad + (W - 2 * pad) * (d - d0) / ((d1 - d0) or 1):.1f} {pad + (H - 2 * pad) * (1 - (v - lo) / span):.1f}"
                    for i, (d, v) in enumerate(points))
    return f'<svg class="spark" viewBox="0 0 {W} {H}" width="{W}" height="{H}" aria-hidden="true"><path d="{path}"/></svg>'


def ledger_items():
    m = MARKET
    on_sale = [i for i in m.published if (m.stats(m.default, i) or {}).get("now")]
    by_name = {}
    for i in on_sale:
        by_name.setdefault(m.items[i]["name"], i)
    picked = [by_name[n] for n in LEDGER_NAMES if n in by_name][:LEDGER_ROWS]
    if len(picked) < LEDGER_ROWS:
        lists = m.lists(m.default)
        for i, _a, _b in lists["traded"] + lists["listed"]:
            if i in m.slugs and i not in picked:
                picked.append(i)
            if len(picked) == LEDGER_ROWS:
                break
    return picked


def home_ledger(p):
    """Beside the home's title: what a few known materials sell for at the
    default house, with their sales a day, the week's change and the last
    30 days, and how much was read in this collection."""
    t = T[p.lang]
    m = MARKET
    rows = ""
    for i in ledger_items():
        s = m.stats(m.default, i)
        ch = s["change7"]
        change = f'<b class="{"up" if ch >= 0 else "down"}">{pct(ch)}</b>' if ch is not None else "—"
        sold = s["words"][0] if s["words"] else "—"
        rows += (f'<tr><th scope="row">{item_link(p, i)}</th><td>{money(s["market"])}</td><td>{esc(t["ledger_words"].get(sold, sold))}</td>'
                 f'<td>{change}</td><td class="sp">{spark_svg(m.series(m.default, i, 30))}</td></tr>')
    cols = "".join(f'<th scope="col"{" class=\"sp\"" if n == 4 else ""}>{esc(c)}</th>' for n, c in enumerate(t["ledger_cols"]))
    sep = "." if p.lang == "it" else ","
    num = lambda n: f"{n:,}".replace(",", sep)
    auctions = sum(r[3] for h in m.current.values() for r in h.values())
    total = t["ledger_total"].format(auctions=num(auctions), items=num(len(m.published)), houses=len(m.houses))
    return (f'<aside class="ledger" aria-label="{esc(t["ledger_label"])}"><header><h2>{esc(t["ledger_title"].format(house=m.label(m.default)))}</h2>{updated_html(p.lang, "hint")}</header>'
            f'<div class="table-wrap"><table class="ledger-table"><thead><tr>{cols}</tr></thead><tbody>{rows}</tbody></table></div>'
            f'<p class="ledger-foot">{esc(total)} <a href="{p.href("en", "prices/")}"{"" if p.lang == "en" else " hreflang=\"en\""}>{esc(t["prices_band_all"])}</a></p></aside>')


def home_market(p, guides):
    """The week's movers at the default house, the price search, how the
    bargains shown turned out, and the way to the guides and live pages."""
    t = T[p.lang]
    links = []
    if MARKET:
        hl = "" if p.lang == "en" else ' hreflang="en"'
        links.append(f'<a href="{p.href("en", "prices/")}"{hl}>{esc(MT["hub_h1"])}</a>')
        links += [f'<a href="{p.href("en", k)}"{hl}>{esc(a)}</a>' for a, k, _b in live_hubs()]
    wanted = ("how-to-make-gold-in-wow-forever", "best-gold-making-addon", "auction-house-basics")
    links += [f'<a href="{p.href(p.lang, "guides/" + g["slug"] + "/")}">{esc(g["title"])}</a>' for s in wanted for g in guides if g["slug"] == s]
    links.append(f'<a href="{p.href(p.lang, "guides/")}">{esc(t["see_guides"])}</a>')
    more = f'<div class="read-more"><h3>{esc(t["market_links_title"])}</h3><ul>{"".join(f"<li>{x}</li>" for x in links)}</ul></div>'
    if not MARKET:
        return f'<section class="section alt"><div class="wrap">{more}</div></section>'
    m = MARKET
    lists = m.lists(m.default)
    house = m.label(m.default)
    if lists["risers"] or lists["fallers"]:
        cols = "".join(f'<div class="plist"><h3>{esc(t[k].format(house=house))}</h3><ol>{list_rows(p, kind, lists[kind][:5])}</ol></div>'
                       for k, kind in (("market_up", "risers"), ("market_down", "fallers")))
    else:
        kind = "traded" if lists["traded"] else "listed"
        cols = f'<div class="plist"><h3>{esc(t["prices_band_" + kind].format(house=house))}</h3><ol>{list_rows(p, kind, lists[kind][:6])}</ol></div>'
    since = t["market_text"].format(date=day(m.days[0], p.lang))
    return f"""<section class="section alt market-band"><div class="wrap">
  {section_head(t['market_title'], since)}
  <div class="movers">{cols}</div>
  {score_line(p) if p.lang == 'en' else ''}
  {search_html(p, big=True, label=t['prices_search_label'], placeholder=t['prices_search_ph'])}
  {more}
</div></section>
{market_cfg(p, "home")}"""


def home(lang, guides):
    """The addon first: what it is, beside what the auction house sells for
    this hour; where it shows up in the game; the week's market; the
    optional desktop app; the questions before installing; the closing
    band. The rest lives on the addon, app, guides and FAQ pages."""
    t = T[lang]
    p = Page(lang, "", t["title"], t["description"], ld=[app_ld(lang)], nav="")
    places = ""
    for key, label, title, text, lines in t["places"]:
        pic = game_pic(p, key)
        more = (f' <a href="{p.href(lang, "enchanting/")}">{esc(t["see_enchanting"])}</a>' if key == "enchant" else "")
        places += (f'<article class="place{" with-pic" if pic else ""}"><p class="place-where">{esc(label)}</p>'
                   f'<div class="place-text"><h3>{esc(title)}</h3><p>{esc(text)}{more}</p></div>{pic or says(t, lines)}</article>')
    hero_pic = game_pic(p, "today", WIDE, eager=True)
    if hero_pic:
        files = game_files(lang, "today")
        p.preload = (f'<link rel="preload" as="image" href="{p.asset(files[-1][1])}" imagesrcset="{", ".join(f"{p.asset(f)} {w}w" for w, f in files)}" '
                     f'imagesizes="{WIDE}" fetchpriority="high">\n')
    home_faq = [t["faq"][i] for i in t["faq_home"]]
    p.body = f"""<section class="hero">
  <div class="wrap">
    <p class="kicker">{esc(t['hero_kicker'])}</p>
    <h1>{t['hero_title'].replace('<br>', ' <br>')}</h1>
  </div>
  <div class="wrap hero-grid{"" if MARKET else " alone"}">
    <div class="hero-text">
      <p class="lead">{esc(t['definition'])}</p>
      <div class="ctas"><a class="btn primary big" href="{CURSEFORGE}">{esc(t["cta_addon"])}</a><a class="btn big" href="{p.href(lang, "app/")}">{esc(t["cta_app"])}</a></div>
      <p class="hero-note">{esc(t['hero_note'])}</p>
    </div>
    {home_ledger(p) if MARKET else ""}
  </div>
  {f'<div class="wrap hero-pic">{hero_pic}</div>' if hero_pic else ""}
</section>
<section id="how" class="section">
  <div class="wrap">
    {section_head(t['how_title'], t['how_sub'])}
    <div class="places">{places}</div>
    <p class="also">{esc(t['also'])} <a href="{p.href(lang, "addon/")}">{esc(t['see_addon'])}</a></p>
  </div>
</section>
{home_market(p, guides[lang])}
<section class="section">
  <div class="wrap split">
    <div class="split-text"><p class="kicker">{esc(t['home_app_kicker'])}</p><h2>{esc(t['home_app_title'])}</h2><p>{esc(t['home_app_text'])}</p>
      <div class="ctas"><a class="btn" href="{p.href(lang, "app/")}">{esc(t["see_app"])}</a><a class="quiet" href="{p.href(lang, "download/")}">{esc(t["nav_download"])}</a></div></div>
    {plain_list(t['home_app_points'])}
  </div>
</section>
<section class="section alt">
  <div class="wrap col">
    {section_head(t['faq_home_title'])}
    {faq_html(home_faq)}
    {ctas(("", p.href(lang, "faq/"), t["more_faq"]))}
  </div>
</section>
{cta_band(p)}"""
    p.md = "\n\n".join([
        f"# Azeroth Capital\n\n> {t['description']}",
        re.sub(r"<br>", " ", t["hero_title"]) + "\n\n" + t["definition"] + "\n\n" + t["hero_note"],
        f"## {t['how_title']}\n\n{t['how_sub']}\n\n" + "\n".join(
            f"- **{label}: {title}**. {text}" + ("".join(f"\n  - `{x}`" for x in lines)) for _k, label, title, text, lines in t["places"])
        + f"\n\n{t['also']} {url(lang, 'addon/')}",
        f"## {t['home_app_title']}\n\n{t['home_app_text']}\n\n{md_list(t['home_app_points'])}\n\nMore: {url(lang, 'app/')}",
        f"## {t['faq_home_title']}\n\n{faq_md(home_faq)}\n\nMore: {url(lang, 'faq/')}",
        f"## {t['dl_title']}\n\n{t['cta_band_text']}\n\n- {t['cta_addon']}: {CURSEFORGE}\n- {t['cta_app']}: {url(lang, 'download/')}",
        f"{t['cta_band_ask']}\n\n- Discord: {DISCORD}\n- {t['nav_feedback']}: {url(lang, 'feedback/')}",
    ])
    return p


def addon_page(lang, guides):
    t = T[lang]
    key = "addon/"
    title, _ = t["page"][key]
    p = Page(lang, key, title, t["addon_description"], crumbs=[(t["nav_addon"], key)], nav=key)
    # The addon's features in groups: two sentences, the lines it writes
    # (or its picture, once added), and each feature's own text to open.
    groups = ""
    for name, head, intro, lines, members in t["addon_groups"]:
        pic = game_pic(p, name)
        details = "".join(f"<div><dt>{esc(a)}</dt><dd>{esc(b)}</dd></div>" for a, b in (t["addon_features"][i] for i in members))
        groups += (f'<article class="feat{" with-pic" if pic else ""}" id="{name}"><div class="feat-text"><h3>{esc(head)}</h3><p>{esc(intro)}</p>'
                   f'<details><summary>{esc(t["addon_details"])}</summary><dl class="facts">{details}</dl></details></div>{pic or says(t, lines)}</article>')
    commands = "".join(f"<tr><td><code>{esc(c)}</code></td><td>{esc(d)}</td></tr>" for c, d in t["addon_commands"])
    alone, with_app = t["alone"]
    compare = "".join(f"<tr><td>{esc(a)}</td><td>{esc(b)}</td></tr>" for a, b in zip(alone[1], with_app[1]))
    how = "".join(f'<li><span class="n">{i + 1}</span><h3>{esc(a)}</h3><p>{esc(b)}</p></li>' for i, (a, b) in enumerate(t["how"]))
    buttons = [("primary big", CURSEFORGE, t["cta_addon"]), ("big", "#features", t["addon_features_title"])]
    p.body = page_hero(p, t["addon_kicker"], t["addon_h1"], t["definition"], buttons) + f"""
<section class="section tight">
  <div class="wrap col prose">
    <p>{esc(t['addon_intro'])}</p>
    <h2>{esc(t['addon_new_title'])}</h2>
    {plain_list(t['addon_new'])}
  </div>
</section>
<section class="section alt">
  <div class="wrap">
    {section_head(t['addon_how_title'], t['addon_how_sub'])}
    <ol class="steps-grid">{how}</ol>
  </div>
</section>
<section class="section" id="features">
  <div class="wrap">
    {section_head(t['addon_features_title'])}
    <div class="feats">{groups}</div>
  </div>
</section>
<section class="section alt">
  <div class="wrap col">
    {section_head(t['alone_title'])}
    <div class="table-wrap"><table class="compare-table"><thead><tr><th scope="col">{esc(alone[0])}</th><th scope="col">{esc(with_app[0])}</th></tr></thead><tbody>{compare}</tbody></table></div>
  </div>
</section>
<section class="section">
  <div class="wrap col prose">
    <h2>{esc(t['addon_rules_title'])}</h2>
    {plain_list(t['addon_rules'])}
    <h2>{esc(t['addon_commands_title'])}</h2>
    <div class="table-wrap"><table class="commands">{commands}</table></div>
    <h2>{esc(t['addon_install_title'])}</h2>
    <p>{esc(t['addon_install'])}</p>
    {ctas(("primary", CURSEFORGE, t["cta_addon"]), ("", p.href(lang, "download/"), t["nav_download"]))}
  </div>
</section>
{cta_band(p)}"""
    p.md = "\n\n".join([
        f"# {t['addon_h1']}", t["definition"], t["addon_intro"],
        f"## {t['addon_new_title']}\n\n{md_list(t['addon_new'])}",
        f"## {t['addon_how_title']}\n\n{t['addon_how_sub']}\n\n" + "\n".join(f"{i + 1}. **{a}**: {b}" for i, (a, b) in enumerate(t["how"])),
        f"## {t['addon_features_title']}\n\n" + "\n\n".join(
            f"### {head}\n\n{intro}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in (t["addon_features"][i] for i in members))
            for _n, head, intro, _l, members in t["addon_groups"]),
        f"## {t['alone_title']}\n\n" + "\n\n".join(f"### {a}\n\n{md_list(items)}" for a, items in t["alone"]),
        f"## {t['addon_rules_title']}\n\n{md_list(t['addon_rules'])}",
        f"## {t['addon_commands_title']}\n\n" + "\n".join(f"- `{c}`: {d}" for c, d in t["addon_commands"]),
        f"## {t['addon_install_title']}\n\n{t['addon_install']}\n\n- CurseForge: {CURSEFORGE}\n- {t['nav_download']}: {url(lang, 'download/')}",
    ])
    return p


def app_page(lang):
    t = T[lang]
    key = "app/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_app"], key)], nav=key, ld=[app_ld(lang), video_ld(lang)])
    order = ("production", "market", "path", "farm", "cross", "services")
    items = sorted(t["showcase"], key=lambda x: order.index(x[0]))
    plats = "".join(f'<tr><th scope="row">{esc(a)}</th><td>{esc(b)}</td></tr>' for a, b in t["platforms"])
    rows = app_rows(p, items, {"services": (p.href(lang, "enchanting/"), t["see_enchanting"])})
    # The app's own screenshots, on its page only and said as what they
    # are: the demo market, with made-up items and prices.
    stage = (f'<figure class="app-shot"><div class="frame">{shot(p, "today", t["app_shot_alt"], eager=True)}</div>'
             f'<figcaption>{esc(t["app_shot_caption"])}</figcaption></figure>')
    p.preload = (f'<link rel="preload" as="image" href="{p.asset("shot-today" + ("-it" if lang == "it" else "") + "-2000.webp")}" '
                 f'imagesrcset="{p.asset("shot-today" + ("-it" if lang == "it" else "") + "-1000.webp")} 1000w, {p.asset("shot-today" + ("-it" if lang == "it" else "") + "-2000.webp")} 2000w" imagesizes="{WIDE}" fetchpriority="high">\n')
    p.body = page_hero(p, t["app_kicker"], t["app_h1"], t["app_lead"], [("primary big", p.href(lang, "download/"), t["cta"]), ("big", p.href(lang, "addon/"), t["app_addon_first"])], extra=stage) + f"""
<section id="features" class="section">
  <div class="wrap">
    {section_head(t['story_title'], t['showcase_sub'])}
    {rows}
    {ctas(("primary", p.href(lang, "download/"), t["cta"]))}
  </div>
</section>
{video_html(p, lang)}
<section class="section alt">
  <div class="wrap col">
    {section_head(t['app_more_title'])}
    {facts_list(t['app_more'])}
  </div>
</section>
<section class="section">
  <div class="wrap col prose">
    <h2>{esc(t['platforms_title'])}</h2>
    <div class="table-wrap"><table class="req">{plats}</table></div>
    <h2>{esc(t['never_title'])}</h2>
    {plain_list(t['app_never'])}
  </div>
</section>
{cta_band(p)}"""
    p.md = "\n\n".join([
        f"# {t['app_h1']}", t["app_lead"], f"## {t['story_title']}\n\n{t['showcase_sub']}", showcase_md(items),
        f"## {t['video_title']}\n\n{t['video_sub']}\n\n{SITE}assets/video/promo-{lang}.mp4",
        f"## {t['app_more_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in t["app_more"]),
        f"## {t['platforms_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in t["platforms"]),
        f"## {t['never_title']}\n\n{md_list(t['app_never'])}",
        f"## {t['dl_title']}\n\n{url(lang, 'download/')}",
    ])
    return p


def enchanting_page(lang):
    t = T[lang]
    key = "enchanting/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_enchanting"], key)], nav=key)
    steps = "".join(f'<li><span class="n">{i + 1}</span><h3>{esc(a)}</h3><p>{esc(b)}</p></li>' for i, (a, b) in enumerate(t["ench_steps"]))
    reads = "".join(f'<tr><th scope="row">{esc(a)}</th><td>{esc(b)}</td></tr>' for a, b in t["ench_reads"])
    cmds = "".join(f"<tr><td><code>{esc(c)}</code></td><td>{esc(d)}</td></tr>" for c, d in t["ench_cmds"])
    # The feature is the addon's: its button goes where the addon is
    # installed. The picture is the game's, once added.
    p.body = page_hero(p, t["ench_kicker"], t["ench_h1"], t["ench_lead"], [("primary big", CURSEFORGE, t["cta_addon"]), ("big", "#how", t["cta2"])],
                       extra=game_pic(p, "enchant", WIDE, eager=True)) + f"""
<section id="how" class="section">
  <div class="wrap">
    {section_head(t['ench_steps_title'])}
    <ol class="steps-grid four">{steps}</ol>
  </div>
</section>
<section class="section alt">
  <div class="wrap col">
    {section_head(t['ench_reads_title'], t['ench_reads_text'])}
    <div class="table-wrap"><table class="req">{reads}</table></div>
  </div>
</section>
<section class="section">
  <div class="wrap split">
    <div class="split-text">
      <h2>{esc(t['ench_log_title'])}</h2>
      {plain_list(t['ench_log'])}
    </div>
    <div class="split-text">
      <h2>{esc(t['ench_fee_title'])}</h2>
      <p>{esc(t['ench_fee_text'])}</p>
      <h2>{esc(t['ench_buyer_title'])}</h2>
      <p>{esc(t['ench_buyer_text'])}</p>
    </div>
  </div>
</section>
<section class="band">
  <div class="wrap split">
    <div class="split-text">
      <p class="kicker">{esc(t['home_app_kicker'])}</p>
      <h2>{esc(t['ench_app_title'])}</h2>
      <p>{esc(t['ench_app_text'])}</p>
    </div>
    <div class="split-text">{plain_list(t['ench_app_points'])}{ctas(("", p.href(lang, "app/"), t["see_app"]))}</div>
  </div>
</section>
<section class="section">
  <div class="wrap col prose">
    <h2>{esc(t['never_title'])}</h2>
    {facts_list(t['ench_never'])}
    <h2>{esc(t['ench_cmds_title'])}</h2>
    <div class="table-wrap"><table class="commands">{cmds}</table></div>
    <h2>{esc(t['faq_title'])}</h2>
    {faq_html(t['ench_faq'])}
  </div>
</section>
{cta_band(p)}"""
    p.md = "\n\n".join([
        f"# {t['ench_h1']}", t["ench_lead"],
        f"## {t['ench_steps_title']}\n\n" + "\n".join(f"{i + 1}. **{a}**: {b}" for i, (a, b) in enumerate(t["ench_steps"])),
        f"## {t['ench_reads_title']}\n\n{t['ench_reads_text']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in t["ench_reads"]),
        f"## {t['ench_log_title']}\n\n{md_list(t['ench_log'])}",
        f"## {t['ench_fee_title']}\n\n{t['ench_fee_text']}",
        f"## {t['ench_buyer_title']}\n\n{t['ench_buyer_text']}",
        f"## {t['ench_app_title']}\n\n{t['ench_app_text']}\n\n{md_list(t['ench_app_points'])}",
        f"## {t['never_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in t["ench_never"]),
        f"## {t['ench_cmds_title']}\n\n" + "\n".join(f"- `{c}`: {d}" for c, d in t["ench_cmds"]),
        f"## {t['faq_title']}\n\n{faq_md(t['ench_faq'])}",
    ])
    return p


# The system's card is marked. On a Mac, the browsers built on Chromium say
# the processor (Safari and Firefox do not: there the two buttons stay, with
# how to tell): an Intel Mac gets the Intel disk image as the main button,
# and either way the hint goes.
OS_SCRIPT = ("(function(){var u=navigator.userAgent,k=/Windows/.test(u)?'win':/Macintosh|Mac OS X/.test(u)?'mac':'';"
             "var c=k&&document.getElementById('dl-'+k);if(c){c.classList.add('recommended');}"
             "var d=navigator.userAgentData;if(k!=='mac'||!c||!d||!d.getHighEntropyValues)return;"
             "d.getHighEntropyValues(['architecture']).then(function(v){var a=v.architecture==='x86'?'intel':v.architecture==='arm'?'arm':'';if(!a)return;"
             "var b=c.querySelectorAll('[data-mac]');if(b.length<2)return;c.classList.add('known');"
             "for(var i=0;i<b.length;i++){var m=b[i].getAttribute('data-mac')===a;b[i].classList.toggle('primary',m);b[i].textContent=b[i].getAttribute(m?'data-main':'data-alt');if(m)b[i].parentNode.insertBefore(b[i],b[i].parentNode.firstChild);}"
             "}).catch(function(){});})();")


def download_page(lang):
    t = T[lang]
    key = "download/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_download"], key)], nav=key, ld=[app_ld(lang)], script=OS_SCRIPT)
    rel = release()
    tag = rel["tag"].lstrip("v") or version()
    req = "".join(f"<tr><th scope=\"row\">{esc(a)}</th><td>{esc(b)}</td></tr>" for a, b in t["dl_req"])
    steps = "".join(f'<li><span class="n">{i + 1}</span><h3>{esc(a)}</h3><p>{esc(b)}</p></li>' for i, (a, b) in enumerate(t["steps"]))
    lead = t["dl_lead"] + (f" {t['dl_version']} {tag}." if tag else "")
    p.body = page_hero(p, "", t["dl_h1"], lead) + f"""
<section class="section tight">
  <div class="wrap">
    {download_cards(p)}
    <p class="note"><a href="{DOWNLOAD}">{esc(t['dl_all'])}</a></p>
  </div>
</section>
<section class="section alt">
  <div class="wrap">
    {section_head(t['dl_after_title'])}
    <ol class="steps-grid">{steps}</ol>
    <p class="note">{esc(t['dl_help'])} <a href="{DISCORD}">Discord</a> · <a href="{p.href(lang, 'feedback/')}">{esc(t['nav_feedback'])}</a></p>
  </div>
</section>
<section class="section">
  <div class="wrap col prose">
    <h2>{esc(t['dl_req_title'])}</h2>
    <div class="table-wrap"><table class="req">{req}</table></div>
    <h2>{esc(t['dl_verify_title'])}</h2>
    <p>{esc(t['dl_verify_text'])}</p>
    <pre><code>shasum -a 256 AzerothCapital-*.dmg
Get-FileHash .\\AzerothCapital-Windows-Setup.exe -Algorithm SHA256</code></pre>
    {ctas(("", DOWNLOAD, "GitHub"), ("", CURSEFORGE, t["cf_button"]))}
  </div>
</section>"""
    cards_md = "\n\n".join(f"### {name} ({system})\n\n{needs}. {how}" + "".join(f" {x}" for x in signing_note(t, rel, kind))
                             + (f"\n\n- CurseForge: {CURSEFORGE}\n- .zip: {rel[kind][0]}" if kind == "addon" else f"\n\n- {rel[kind][0]}")
                             + (f"\n- {t['dl_mac_intel']}: {rel['mac_intel'][0]}\n\n{t['dl_which_mac']}" if kind == "mac" and rel.get("mac_intel") else "")
                             for kind, system, name, needs, how in t["dl_items"])
    p.md = "\n\n".join([
        f"# {t['dl_h1']}", lead, cards_md, f"- CurseForge: {CURSEFORGE}\n- {t['dl_all']}: {DOWNLOAD}",
        f"## {t['dl_after_title']}\n\n" + "\n".join(f"{i + 1}. **{a}**: {b}" for i, (a, b) in enumerate(t["steps"])) + f"\n\n{t['dl_help']} Discord: {DISCORD} · {t['nav_feedback']}: {url(lang, 'feedback/')}",
        f"## {t['dl_req_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in t["dl_req"]),
        f"## {t['dl_verify_title']}\n\n{t['dl_verify_text']}\n\n- macOS: `shasum -a 256 AzerothCapital-*.dmg`\n- Windows: `Get-FileHash .\\AzerothCapital-Windows-Setup.exe -Algorithm SHA256`",
    ])
    return p


def guides_page(lang, guides):
    t = T[lang]
    key = "guides/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_guides"], key)], nav=key)
    g = guides[lang]
    p.ld = [{"@type": "ItemList", "itemListElement": [{"@type": "ListItem", "position": i + 1, "url": url(lang, "guides/" + x["slug"] + "/"), "name": x["title"]} for i, x in enumerate(g)]}] if g else []
    hubs = live_hubs() if MARKET else []
    live = ""
    if hubs:
        hl = "" if lang == "en" else ' hreflang="en"'
        cards = "".join(f'<a class="guide-card live-card" href="{p.href("en", k)}"{hl}><p class="kicker">{esc(MT["live_kicker"])}</p><h3>{esc(a)}</h3><p>{esc(b)}</p></a>' for a, k, b in hubs)
        live = f'<section class="section tight" id="live"><div class="wrap">{section_head(MT["live_title"], MT["live_sub"])}<div class="guide-grid">{cards}</div></div></section>'
    p.body = page_hero(p, "", t["guides_h1"], t["guides_lead"]) + live + f'<section class="section tight"><div class="wrap">{guide_cards(p, g)}</div></section>' + cta_band(p)
    p.md = f"# {t['guides_h1']}\n\n{t['guides_lead']}\n\n" + "".join(f"- [{a}]({twin('en', k)}): {b}\n" for a, k, b in hubs) + "\n".join(f"- [{x['title']}]({twin(lang, 'guides/' + x['slug'] + '/')}): {x['description']}" for x in g)
    return p


def guide_faq(body):
    """A guide's questions as [(question, answer)]: the ### headings under its
    "## Questions" ("## Domande") section, each answer as plain text."""
    m = re.search(r"^## (?:Questions|Domande)[ \t]*\n(.*?)(?=^## |\Z)", body, re.M | re.S)
    if not m:
        return []
    pairs = []
    for block in re.split(r"^### ", m.group(1), flags=re.M)[1:]:
        q, _, a = block.partition("\n")
        a = re.sub(r"\[([^\]]+)\]\([^)\s]+\)", r"\1", " ".join(a.split()))
        a = re.sub(r"\*\*(.+?)\*\*|\*(.+?)\*|`([^`]+)`", lambda x: next(g for g in x.groups() if g), a)
        if q.strip() and a:
            pairs.append((q.strip(), a))
    return pairs


# A guide's links to the market pages (prices, items, houses, professions,
# reports, farming, dungeons, the live hubs) exist only in a build with the
# market data: without it they read as plain text, never as broken links.
MARKET_LINK = re.compile(r"\[([^\]]+)\]\(/(?:prices|items|markets|professions|reports|farming|dungeons)/[^)\s]*\)"
                         r"|\[([^\]]+)\]\((/(?:it/)?guides/)#live\)")


# The live leveling guides exist only with their own file (leveling.json).
LEVELING_LINK = re.compile(r"\[([^\]]+)\]\(/professions/(?:[a-z0-9-]+/)?leveling/[^)\s]*\)")


def market_links(body):
    if MARKET:
        return body if LEVELING_PAGES else LEVELING_LINK.sub(r"\1", body)
    return MARKET_LINK.sub(lambda m: m.group(1) or f"[{m.group(2)}]({m.group(3)})", body)


def guide_page(lang, guide, guides):
    t = T[lang]
    key = "guides/" + guide["slug"] + "/"
    body = market_links(guide["body"])
    p = Page(lang, key, guide["title"] + " · Azeroth Capital", guide["description"], crumbs=[(t["nav_guides"], "guides/"), (guide["title"], key)],
             nav="guides/", og_type="article", lastmod=guide["updated"])
    p.ld = [{
        "@type": "Article", "@id": url(lang, key) + "#article", "headline": guide["title"], "description": guide["description"], "inLanguage": lang,
        "datePublished": guide["date"], "dateModified": guide["updated"], "mainEntityOfPage": {"@id": url(lang, key) + "#webpage"},
        "image": og_image(p), "author": {"@id": SITE + "#organization"}, "publisher": {"@id": SITE + "#organization"},
        "about": "World of Warcraft: Forever",
    }]
    faq = guide_faq(guide["body"])
    if faq:
        p.ld.append(faq_ld(faq))
    others = [g for g in guides[lang] if g["slug"] != guide["slug"]]
    updated = f'<p class="meta">{esc(t["updated"])} <time datetime="{esc(guide["updated"])}">{esc(day(guide["updated"], lang))}</time></p>' if guide["updated"] else ""
    related = (f'<section class="section alt"><div class="wrap">{section_head(t["related"])}{guide_cards(p, others, 3)}</div></section>') if others else ""
    # One quiet line after the opening paragraphs (before the first ##),
    # unless the guide says `cta: none` (a comparison that weighs the addon
    # among others).
    intro, rest = body, ""
    m = re.search(r"^## ", body, re.M)
    if m and guide.get("cta") != "none":
        intro, rest = body[:m.start()], body[m.start():]
    nudge = (f'<p class="guide-nudge">{esc(t["guide_top_text"])} <a href="{CURSEFORGE}">{esc(t["cta_addon"])}</a>'
             f' · <a href="{p.href(lang, "addon/")}">{esc(t["guide_top_what"])}</a></p>') if rest else ""
    p.body = f"""<article class="article">
  <div class="wrap narrow">
    {breadcrumbs(p)}
    <h1>{esc(guide['title'])}</h1>
    <p class="lead">{esc(guide['description'])}</p>
    {updated}
    <div class="prose">{markdown(intro, p.up)}{nudge}{markdown(rest, p.up)}</div>
    <aside class="callout"><h2>{esc(t['guide_cta_title'])}</h2><p>{esc(t['guide_cta_text'])}</p>{ctas(("primary", CURSEFORGE, t["cta_addon"]), ("", p.href(lang, "download/"), t["cta_app"]))}</aside>
  </div>
</article>
{related}"""
    p.md = f"# {guide['title']}\n\n> {guide['description']}\n\n{body.strip()}\n"
    return p


def faq_page(lang):
    t = T[lang]
    key = "faq/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_faq"], key)], nav=key, ld=[faq_ld(t["faq"])])
    p.body = page_hero(p, "", t["faq_h1"], t["faq_lead"], narrow=True) + f'<section class="section tight"><div class="wrap narrow">{faq_html(t["faq"])}</div></section>' + cta_band(p)
    p.md = f"# {t['faq_h1']}\n\n{t['faq_lead']}\n\n{faq_md(t['faq'])}"
    return p


def changelog_page(lang, versions, date):
    t = T[lang]
    key = "changelog/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_changelog"], key)], lastmod=date)
    toc = "".join(f'<li><a href="#v{slugify(name)}">{esc(name)}</a></li>' for name, _ in versions)
    body = "".join(
        f'<section class="release" id="v{slugify(name)}"><h2><a href="#v{slugify(name)}">{esc(name)}</a></h2><div class="prose">{markdown(text, p.up)}</div></section>'
        for name, text in versions
    )
    note = f'<p class="note">{esc(t["chg_note"])}</p>' if t["chg_note"] else ""
    p.body = page_hero(p, "", t["chg_h1"], t["chg_lead"], [("", REPO + "/blob/main/CHANGELOG.md", t["chg_full"])]) + f"""
<section class="section tight">
  <div class="wrap changelog">
    <nav class="toc" aria-label="{esc(t['chg_h1'])}"><ol>{toc}</ol></nav>
    <div class="releases">{note}{body}</div>
  </div>
</section>"""
    p.md = f"# {t['chg_h1']}\n\n{t['chg_lead']} {REPO}/blob/main/CHANGELOG.md\n\n" + "\n\n".join(f"## {name}\n\n{text}" for name, text in versions)
    return p


def about_page(lang):
    t = T[lang]
    key = "about/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_about"], key)])
    sections = "".join(f"<h2>{esc(a)}</h2><p>{esc(b)}</p>" for a, b in t["about_sections"])
    data = "".join(f'<li><a href="{esc(h)}">{esc(a)}</a>: {esc(b)}</li>' for a, h, b in t["about_data"])
    # Where the project can be checked: the scorecard of its own bargains
    # (with the price data), every version's changes, what the app talks to.
    proof = [(t["about_proof_changelog"], p.href(lang, "changelog/")), (t["about_proof_privacy"], p.href(lang, "privacy/"))]
    if MARKET and SCORE:
        proof.insert(0, (t["about_proof_score"], p.href("en", SCORE_KEY)))
    proof_html = "".join(f'<li><a href="{h}">{esc(a)}</a></li>' for a, h in proof)
    p.body = page_hero(p, "", t["about_h1"], t["definition"], narrow=True) + f"""
<section class="section tight">
  <div class="wrap narrow prose">
    {sections}
    <h2>{esc(t['about_rules_title'])}</h2>
    {facts_list(t['about_rules'])}
    <h2>{esc(t['about_proof_title'])}</h2>
    <ul>{proof_html}</ul>
    <h2>{esc(t['about_data_title'])}</h2>
    <ul>{data}</ul>
    <p>{esc(t['footer_disclaimer'])}</p>
    <h2>{esc(t['about_community_title'])}</h2>
    <p>{esc(t['about_community'])}</p>
    <h2>{esc(t['about_contact_title'])}</h2>
    <p>{esc(t['about_contact'])}</p>
    {ctas(("primary", DISCORD, "Discord"), ("", p.href(lang, "feedback/"), t["nav_feedback"]), ("", ISSUES, t["about_issues"]), ("", CURSEFORGE, "CurseForge"))}
  </div>
</section>"""
    p.md = "\n\n".join([
        f"# {t['about_h1']}", t["definition"], "\n\n".join(f"## {a}\n\n{b}" for a, b in t["about_sections"]),
        f"## {t['about_rules_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in t["about_rules"]),
        f"## {t['about_proof_title']}\n\n" + "\n".join(f"- {a}: {url('en', SCORE_KEY) if h.endswith(SCORE_KEY) else url(lang, 'changelog/' if 'changelog' in h else 'privacy/')}" for a, h in proof),
        f"## {t['about_data_title']}\n\n" + "\n".join(f"- [{a}]({h}): {b}" for a, h, b in t["about_data"]) + f"\n\n{t['footer_disclaimer']}",
        f"## {t['about_community_title']}\n\n{t['about_community']}\n\n- Discord: {DISCORD}",
        f"## {t['about_contact_title']}\n\n{t['about_contact']}\n\n- Discord: {DISCORD}\n- {t['nav_feedback']}: {url(lang, 'feedback/')}\n- GitHub: {ISSUES}\n- CurseForge: {CURSEFORGE}",
    ])
    return p


# The feedback form: fills the version, platform and client from the link
# that opened the page (?v=0.12.1&p=addon&c=1.60), stamps the time the page
# loaded, and sends without leaving the page. Without JavaScript the form
# posts as it is and the function answers with a page.
FEEDBACK_SCRIPT = (
    "(function(){var f=document.getElementById('fb-form');if(!f)return;"
    "var q=new URLSearchParams(location.search),k=function(x,n){return (x||'').replace(/[^A-Za-z0-9 ._()+-]/g,'').slice(0,n)};"
    "var v=k(q.get('v'),40),c=k(q.get('c'),40),p=(q.get('p')||'').toLowerCase();"
    "if(['addon','mac','windows','site'].indexOf(p)<0)p='site';"
    "f.elements.v.value=v;f.elements.c.value=c;f.elements.p.value=p;f.elements.t.value=String(Date.now());"
    "var parts=[p];if(v)parts.push('v'+v.replace(/^v/i,''));if(c)parts.push(f.dataset.client+' '+c);"
    "document.getElementById('fb-meta-value').textContent=parts.join(' · ');"
    "f.addEventListener('submit',function(e){e.preventDefault();"
    "var s=document.getElementById('fb-status'),b=f.querySelector('button[type=submit]'),label=b.textContent;"
    "b.disabled=true;b.textContent=f.dataset.sending;s.className='fb-status';s.textContent='';"
    "fetch(f.action,{method:'POST',headers:{'Accept':'application/json','Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams(new FormData(f)).toString()})"
    ".then(function(r){return r.json().catch(function(){return {};}).then(function(j){return {ok:r.ok&&j.ok,j:j};});})"
    ".then(function(x){if(x.ok){s.className='fb-status ok';s.textContent=f.dataset.ok;f.elements.message.value='';f.elements.contact.value='';f.elements.t.value=String(Date.now());}"
    "else{s.className='fb-status err';s.textContent=x.j.error||f.dataset.error;}})"
    ".catch(function(){s.className='fb-status err';s.textContent=f.dataset.error;})"
    ".then(function(){b.disabled=false;b.textContent=label;});});})();"
)


def feedback_page(lang):
    t = T[lang]
    key = "feedback/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_feedback"], key)], script=FEEDBACK_SCRIPT)
    types = "".join(
        f'<label class="chip"><input type="radio" name="type" value="{v}"{" checked" if i == 0 else ""}><span>{esc(name)}</span></label>'
        for i, (v, name) in enumerate(t["fb_types"])
    )
    other_links = {"discord": DISCORD, "issues": ISSUES, "curseforge": CURSEFORGE}
    other = "".join(f'<a class="guide-card" href="{other_links[k]}"><h3>{esc(a)}</h3><p>{esc(b)}</p><span class="more">{esc(a)} {icon("arrow")}</span></a>' for a, b, k in t["fb_other"])
    client = {"en": "client", "it": "client"}[lang]
    p.body = page_hero(p, "", t["fb_h1"], t["fb_lead"], narrow=True) + f"""
<section class="section tight">
  <div class="wrap narrow">
    <form id="fb-form" class="fb-form" method="post" action="/api/feedback" data-ok="{esc(t['fb_ok'])}" data-error="{esc(t['fb_error'])}" data-sending="{esc(t['fb_sending'])}" data-client="{client}">
      <fieldset class="fb-types"><legend>{esc(t['fb_type'])}</legend>{types}</fieldset>
      <div class="field">
        <label for="fb-message">{esc(t['fb_message'])}</label>
        <textarea id="fb-message" name="message" rows="7" minlength="10" maxlength="2000" required aria-describedby="fb-message-hint"></textarea>
        <p class="hint" id="fb-message-hint">{esc(t['fb_message_hint'])}</p>
      </div>
      <div class="field">
        <label for="fb-contact">{esc(t['fb_contact'])}</label>
        <input id="fb-contact" name="contact" type="text" maxlength="100" autocomplete="nickname" aria-describedby="fb-contact-hint">
        <p class="hint" id="fb-contact-hint">{esc(t['fb_contact_hint'])}</p>
      </div>
      <div class="hp" aria-hidden="true"><label for="fb-website">{esc(t['fb_hp'])}</label><input id="fb-website" name="website" type="text" tabindex="-1" autocomplete="off"></div>
      <input type="hidden" name="v" value=""><input type="hidden" name="p" value="site"><input type="hidden" name="c" value=""><input type="hidden" name="t" value=""><input type="hidden" name="lang" value="{lang}">
      <p class="fb-meta">{esc(t['fb_sent_with'])}: <span id="fb-meta-value">site</span></p>
      <p class="hint">{esc(t['fb_public'])}</p>
      <div class="fb-actions"><button class="btn primary" type="submit">{icon('send')}{esc(t['fb_send'])}</button></div>
      <p id="fb-status" class="fb-status" role="status" aria-live="polite"></p>
    </form>
    <p class="note">{esc(t['fb_tip'])}</p>
  </div>
</section>
<section class="section alt">
  <div class="wrap">
    {section_head(t['fb_other_title'])}
    <div class="guide-grid">{other}</div>
  </div>
</section>"""
    p.md = "\n\n".join([
        f"# {t['fb_h1']}", t["fb_lead"],
        f"- {t['fb_h1']}: {url(lang, key)} ({', '.join(n for _v, n in t['fb_types'])})",
        t["fb_public"], t["fb_tip"],
        f"## {t['fb_other_title']}\n\n" + "\n".join(f"- **{a}**: {b} {other_links[k]}" for a, b, k in t["fb_other"]),
    ])
    return p


def png_size(path):
    """(width, height) of a PNG file, from its header."""
    with open(path, "rb") as f:
        head = f.read(24)
    return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")


PRESS_DIR = os.path.join(HERE, "assets", "press")


def press_page(lang):
    t = T[lang]
    key = "press/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_press"], key)])
    facts = list(t["press_facts"]) + [(t["press_version"], version())]
    facts_html = "".join(f'<tr><th scope="row">{esc(a)}</th><td>{esc(b)}</td></tr>' for a, b in facts)
    links = [(t["home"], url(lang)), (t["nav_download"], url(lang, "download/")), ("Discord", DISCORD), ("GitHub", REPO), ("CurseForge", CURSEFORGE), ("llms.txt", SITE + "llms.txt")]
    links_html = "".join(f'<li><a href="{esc(h)}">{esc(a)}</a></li>' for a, h in links)

    def logo(name, label, tone):
        w, h = png_size(os.path.join(PRESS_DIR, name + ".png"))
        files = f'<a href="{p.asset("press/" + name + ".png")}" download>PNG</a> · <a href="{p.asset("press/" + name + ".svg")}" download>SVG</a>'
        return (f'<article class="asset"><div class="asset-preview {tone}"><img src="{p.asset("press/" + name + ".png")}" width="{w}" height="{h}" alt="{esc(label)}" loading="lazy" decoding="async"></div>'
                f'<h3>{esc(label)}</h3><p class="files">{files}</p></article>')

    icon_card = (f'<article class="asset"><div class="asset-preview dark"><img class="icon" src="{p.asset("icon-1024.png")}" width="1024" height="1024" alt="{esc(t["press_icon"])}" loading="lazy" decoding="async"></div>'
                 f'<h3>{esc(t["press_icon"])}</h3><p class="files"><a href="{p.asset("icon-1024.png")}" download>PNG 1024</a> · <a href="{p.asset("press/icon.svg")}" download>SVG</a></p></article>')
    shots = ""
    for k, label in t["press_shots"]:
        extra = f' · <a href="{p.asset("shot-" + k + "-it-2000.webp")}" download>WebP (italiano)</a>' if lang == "it" else ""
        shots += (f'<article class="asset wide"><div class="asset-preview shot">{shot(p, k, label)}</div><h3>{esc(label)}</h3>'
                  f'<p class="files"><a href="{p.asset("press/" + k + ".jpg")}" download>JPEG</a> · <a href="{p.asset("shot-" + k + "-2000.webp")}" download>WebP</a>{extra}</p></article>')
    # The promotional video: the wide cut and the vertical one (Shorts,
    # Reels, TikTok), in both languages.
    video_card = (f'<article class="asset wide"><div class="asset-preview shot"><img src="{video_src(p, f"promo-{lang}-poster.webp")}" width="1920" height="1080" '
                  f'alt="{esc(t["video_title"])}" loading="lazy" decoding="async"></div><h3>{esc(t["video_title"])}</h3><p class="files">'
                  + " · ".join(f'<a href="{p.asset("video/" + f)}" download>{esc(label)}</a>' for f, label in (
                      ("promo-en.mp4", "MP4 16:9 (English)"), ("promo-it.mp4", "MP4 16:9 (italiano)"),
                      ("promo-vertical-en.mp4", "MP4 9:16 (English)"), ("promo-vertical-it.mp4", "MP4 9:16 (italiano)")))
                  + '</p></article>')
    long_html = "".join(f"<p>{esc(x)}</p>" for x in t["press_long"])
    p.body = page_hero(p, "", t["press_h1"], t["press_lead"], [("primary", "#assets", t["press_assets_title"]), ("", DISCORD, "Discord")], narrow=True) + f"""
<section class="section tight">
  <div class="wrap narrow prose">
    <h2>{esc(t['press_oneliner_title'])}</h2>
    <blockquote><p>{esc(t['tagline'])}</p></blockquote>
    <h2>{esc(t['press_short_title'])}</h2>
    <p>{esc(t['definition'])}</p>
    <h2>{esc(t['press_long_title'])}</h2>
    {long_html}
    <h2>{esc(t['press_facts_title'])}</h2>
    <div class="table-wrap"><table class="req">{facts_html}</table></div>
    <h2>{esc(t['press_links_title'])}</h2>
    <ul>{links_html}</ul>
  </div>
</section>
<section class="section alt" id="assets">
  <div class="wrap">
    {section_head(t['press_assets_title'], t['press_assets_text'])}
    <div class="asset-grid">{logo("logo-dark", t["press_logo_dark"], "dark")}{logo("logo-light", t["press_logo_light"], "light")}{icon_card}</div>
    <div class="asset-grid shots">{video_card}{shots}</div>
  </div>
</section>
<section class="section">
  <div class="wrap narrow prose">
    <h2>{esc(t['press_contact_title'])}</h2>
    <p>{esc(t['press_contact'])}</p>
    {ctas(("primary", DISCORD, "Discord"), ("", ISSUES, t["about_issues"]))}
    <p class="note">{esc(t['footer_disclaimer'])}</p>
  </div>
</section>"""
    assets_md = "\n".join([
        f"- {t['press_logo_dark']}: {SITE}assets/press/logo-dark.png ({SITE}assets/press/logo-dark.svg)",
        f"- {t['press_logo_light']}: {SITE}assets/press/logo-light.png ({SITE}assets/press/logo-light.svg)",
        f"- {t['press_icon']}: {SITE}assets/icon-1024.png ({SITE}assets/press/icon.svg)",
    ] + [f"- {label}: {SITE}assets/press/{k}.jpg" for k, label in t["press_shots"]])
    p.md = "\n\n".join([
        f"# {t['press_h1']}", t["press_lead"],
        f"## {t['press_oneliner_title']}\n\n> {t['tagline']}",
        f"## {t['press_short_title']}\n\n{t['definition']}",
        f"## {t['press_long_title']}\n\n" + "\n\n".join(t["press_long"]),
        f"## {t['press_facts_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in facts),
        f"## {t['press_links_title']}\n\n" + "\n".join(f"- {a}: {h}" for a, h in links),
        f"## {t['press_assets_title']}\n\n{t['press_assets_text']}\n\n{assets_md}",
        f"## {t['press_contact_title']}\n\n{t['press_contact']}\n\n- Discord: {DISCORD}\n- GitHub: {ISSUES}\n\n{t['footer_disclaimer']}",
    ])
    return p


def privacy_page(lang):
    t = T[lang]
    key = "privacy/"
    title, description = t["page"][key]
    p = Page(lang, key, title, description, crumbs=[(t["nav_privacy"], key)])
    body = "".join(f"<h2>{esc(a)}</h2><p>{esc(b)}</p>" for a, b in t["privacy"])
    p.body = page_hero(p, "", t["privacy_title"], t["privacy_updated"], narrow=True) + f'<section class="section tight"><div class="wrap narrow prose">{body}</div></section>'
    p.md = f"# {t['privacy_title']}\n\n{t['privacy_updated']}\n\n" + "\n\n".join(f"## {a}\n\n{b}" for a, b in t["privacy"])
    return p


def not_found():
    """404.html: one page for every missing address, in both languages; its
    links start from the site's root, since it is served at any depth."""
    t, ti = T["en"], T["it"]
    p = Page("en", "", t["nf_title"] + " · Azeroth Capital", t["nf_text"], noindex=True, absolute=True)
    links = [(t["home"], ""), (t["nav_download"], "download/"), (t["nav_addon"], "addon/"), (t["nav_guides"], "guides/"), (t["nav_faq"], "faq/")]
    links_it = [(ti["home"], ""), (ti["nav_download"], "download/"), (ti["nav_guides"], "guides/")]
    p.body = f"""<section class="page-hero notfound"><div class="wrap narrow center">
  <p class="kicker">404</p>
  <h1>{esc(t['nf_title'])}</h1>
  <p class="lead">{esc(t['nf_text'])}</p>
  <div class="ctas">{"".join(f'<a class="btn{" primary" if i == 0 else ""}" href="{p.href("en", k)}">{esc(n)}</a>' for i, (n, k) in enumerate(links))}</div>
  <p class="lead it" lang="it">{esc(ti['nf_title'])}. {esc(ti['nf_text'])}</p>
  <div class="ctas">{"".join(f'<a class="btn" href="{p.href("it", k)}" lang="it">{esc(n)}</a>' for n, k in links_it)}</div>
</div></section>"""
    return p



# ------------------------------------------------------------ price pages

MT = MARKET_TEXT
QUALITY_NAMES = ("Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary")
# An item page's HTML stays under this; the other houses' charts lose their
# oldest days first.
ITEM_PAGE_BUDGET = 40_000
FILE_BUDGET = 19_000


def money(c):
    """Copper as the game writes it (1g 20s, 35s 4c, 1,240g), coloured; the
    same as market.js's money()."""
    c = int(round(c))
    g, rest = divmod(c, 10000)
    s, k = divmod(rest, 100)
    if g >= 100:
        return f'<span class="mg">{g:,}g</span>'
    if g:
        return f'<span class="mg">{g}g</span>' + (f' <span class="ms">{s}s</span>' if s else "")
    if s:
        return f'<span class="ms">{s}s</span>' + (f' <span class="mc">{k}c</span>' if k else "")
    return f'<span class="mc">{k}c</span>'


def money_text(c):
    return re.sub(r"<[^>]+>", "", money(c))


def pct(v):
    return ("+" if v > 0 else "−" if v < 0 else "") + f"{abs(v):.1f}%"


def plural(n, one, many):
    return f"{n:,} {one if n == 1 else many}"


# The first day after the history's first that a 7-day change (a point 7
# days earlier: market.stats) and a 30-day median (3 days) can exist.
FROM_CHANGE7 = 7
FROM_MEDIAN = 2


def history_start():
    return day(MARKET.days[0], "en")


def trends_pending():
    """Fewer than 8 days of history: no 7-day change, no usual price yet."""
    return len(MARKET.days) < 8


def short_day(iso):
    """2026-12-14 as "14 Dec 2026"; the same as market.js's shortDay()."""
    t = datetime.date.fromisoformat(iso)
    return f"{t.day} {MONTHS['en'][t.month - 1][:3]} {t.year}"


def last_html(s):
    """A house with no auctions of an item now: said so, with the last price
    seen there and its day (never shown as a current price)."""
    when = short_day(MARKET.days[s["seen"]])
    return (f'<span class="no-auc">{esc(MT["no_auctions"])}</span> '
            f'<span class="last">{esc(MT["last_price"]).replace("{price}", money(s["market"])).replace("{date}", esc(when))}</span>')


def house_page_key(key):
    return "markets/" + key + "/"


def house_link(p, key):
    return f'<a href="{p.href("en", house_page_key(key))}">{esc(MARKET.label(key))}</a>'


def roi_html(gain, base):
    """+66s · +29.7%: a gain a unit and its return on `base`."""
    return f'<b class="up">+{money(gain)}</b> <span class="vs">·</span> <b class="up">{pct(gain / base * 100)}</b>'


def updated_text(lang="en"):
    m = re.match(r"(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})", MARKET.updated or "")
    return T[lang]["prices_updated"].format(time=f"{day(m.group(1), lang)}, {m.group(2)}") if m else ""


def updated_html(lang="en", cls="updated"):
    """When the prices were collected, in UTC; the collection's time goes in
    data-collected for market.js, which says it in the visitor's own time,
    how long ago, and whether the hourly collection is late."""
    when = f' data-collected="{esc(MARKET.updated)}"' if MARKET.updated else ""
    return f'<p class="{cls}"{when}>{esc(updated_text(lang))}</p>'


def market_cfg(p, page, extra=None):
    """The script's settings (houses, names, texts) and the script itself;
    `extra`: more settings for the page (a guide's pages by house)."""
    names = {"regions": market.REGIONS, "rulesets": market.RULESETS, "factions": market.FACTIONS}
    texts = {
        "noHistory": MT["no_history"], "chartLabel": MT["chart_label"], "vsMerchant": MT["vs_merchant"],
        "merchantPays": MT["merchant_pays"], "usual": MT["usual"], "none": MT["none"], "notHere": MT["not_here"], "market": MT["market"],
        "lowest": MT["lowest"], "onSale": MT["on_sale"], "soldDay": MT["sold_day"], "change7": MT["change7"], "median30": MT["median30"],
        "sellsFor": MT["sells_for"].replace("{price}", "{price}"), "salesUnknown": MT["sales_unknown"],
        "atMedian": MT["at_median"], "vsMedian": MT["vs_median"], "above": MT["above"], "below": MT["below"], "notNow": MT["not_now"],
        "vendorNone": MT["vendor_none"], "vendorAuction": MT["vendor_auction"], "vendorAuctionText": esc(MT["vendor_auction_text"]),
        "vendorMerchant": MT["vendor_merchant"], "vendorMerchantText": esc(MT["vendor_merchant_text"]), "spread": esc(MT["spread"]),
        "historyStarts": MT["history_starts"].format(date=history_start()), "salesPending": MT["sales_pending"],
        "from7": from_date(FROM_CHANGE7), "fromMed": from_date(FROM_MEDIAN),
        "listTraded": MT["list_traded"], "listTradedSub": MT["list_traded_sub"], "listListed": MT["list_listed"], "listListedSub": MT["list_listed_sub"],
        "unitsOnSale": MT["units_on_sale"], "noAuctions": MT["no_auctions"], "lastPrice": esc(MT["last_price"]),
        "vendorNoAuctions": esc(MT["vendor_no_auctions"]), "buy": MT["buy"], "auction": MT["auction"],
        "bestLine": esc(MT["best_line"]), "bestVolume": esc(MT["best_volume"]), "bestStale": esc(MT["best_stale"]), "bestNote": market.FLIP_NOTE, "profNone": MT["prof_none"],
    }
    t = T[p.lang]
    fresh = {k: t["fresh_" + k] for k in ("line", "at", "on", "now", "min", "hour", "hours", "days", "late", "stale")}
    fresh.update({"lateAfter": freshness.LATE_AFTER, "staleAfter": freshness.STALE_AFTER})
    cfg = {"root": p.up, "page": page, "def": MARKET.default, "names": names, "texts": texts, "months": MONTHS[p.lang], "icons": ICON_HOST,
           "houses": [[h["key"], h["region"], h["ruleset"], h["faction"]] for h in MARKET.houses], "fresh": fresh}
    cfg.update(extra or {})
    data = json.dumps(cfg, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")
    return f'<script type="application/json" id="ac-market">{data}</script>\n<script src="{p.asset(MJS)}" defer></script>'


def picker_html():
    """The house picker: filled and shown by the script (without it the page
    shows the default house, named beside it)."""
    return (f'<form class="house-picker" hidden aria-label="{esc(MT["picker_label"])}">'
            f'<label><span>{esc(MT["region"])}</span><select name="region"></select></label>'
            f'<label><span>{esc(MT["ruleset"])}</span><select name="ruleset"></select></label>'
            f'<label><span>{esc(MT["faction"])}</span><select name="faction"></select></label></form>')


def search_html(p, big=False, from_url=False, label=None, placeholder=None):
    label = label or MT["search_label"]
    placeholder = placeholder or MT["search_ph"]
    return (f'<form class="price-search{" big" if big else ""}" role="search" action="{p.href("en", "prices/")}"{" data-from-url" if from_url else ""}>'
            f'<label class="sr" for="ps-{"big" if big else "s"}">{esc(label)}</label>'
            f'{icon("search")}<input id="ps-{"big" if big else "s"}" name="q" type="search" autocomplete="off" spellcheck="false" placeholder="{esc(placeholder)}" '
            f'role="combobox" aria-autocomplete="list" aria-expanded="false" aria-controls="ps-list-{"big" if big else "s"}">'
            f'<ul id="ps-list-{"big" if big else "s"}" role="listbox" hidden></ul></form>')


# Item icons: shown from Blizzard's image service (never copied here), by
# the file name the market data gives (index.json's "icon").
ICON_HOST = "https://render.worldofwarcraft.com/us/icons/56/"


def icon_img(item, size=18):
    """An item's icon, or "" when it has none (no broken image)."""
    name = (MARKET.items.get(item) or {}).get("icon") if MARKET else None
    if not name:
        return ""
    cls = "ic" if size <= 24 else "ic big"
    return (f'<img class="{cls}" src="{ICON_HOST}{name}.jpg" width="{size}" height="{size}" alt="" '
            f'loading="lazy" decoding="async" referrerpolicy="no-referrer">')


def item_link(p, item):
    meta = MARKET.items[item]
    return f'<a class="q{meta["quality"]}" href="{p.href("en", "items/" + MARKET.slugs[item] + "/")}">{icon_img(item)}{esc(meta["name"])}</a>'


def item_ref(p, item):
    """An item's link when it has a page, else its name (or its number)."""
    if item in MARKET.slugs:
        return item_link(p, item)
    meta = MARKET.items.get(item)
    if meta:
        return f'<span class="q{meta["quality"]}">{icon_img(item)}{esc(meta["name"])}</span>'
    name = MARKET.relations.item.get(item) if MARKET.relations else None
    return esc(name) if name else f"Item #{item}"


# ------------------------------------------------- what links the items

# How much of them an item page shows: the first level that keeps the page
# within its budget (with the other houses' charts cut first). "live": the
# house picker works the recipes out again; without it they are said to be
# for the default house. The last level leaves them out.
RELATION_LEVELS = (
    {"made": 2, "used": 10, "drops": 8, "sold": 5, "live": True},
    {"made": 1, "used": 5, "drops": 5, "sold": 3, "live": True},
    {"made": 1, "used": 3, "drops": 3, "sold": 2, "live": False},
    None,
)


def reagent_unit(key, item):
    """What one unit of a material costs on house `key`: the cheaper of its
    market value there (on sale now) and a merchant's price; None unpriced."""
    s = MARKET.stats(key, item)
    prices = [s["market"]] if s and s["now"] else []
    v = MARKET.relations.merchant_unit_price(item)
    if v:
        prices.append(v)
    return min(prices) if prices else None


def craft_numbers(key, item, r):
    """(cost a craft or None, value after the cut or None, units made)."""
    costs = [reagent_unit(key, i) for i, _n in r["reagents"]]
    cost = None if any(c is None for c in costs) else sum(c * n for c, (_i, n) in zip(costs, r["reagents"]))
    units = (r["made"][0] + r["made"][1]) / 2
    s = MARKET.stats(key, item)
    value = round(s["market"] * units * (1 - market.cut(MARKET.house[key]["faction"]))) if s and s["now"] else None
    return cost, value, units


def units_text(units):
    if units == 1:
        return MT["make_units_one"]
    return MT["make_units_many"].format(n=f"{units:g}")


def craft_block(p, item, lv):
    rel = MARKET.relations
    recipes = (rel.made_by.get(item) or [])[:lv["made"]] if rel else []
    if not recipes:
        return ""
    key = MARKET.default
    cut = round(market.cut(MARKET.house[key]["faction"]) * 100)
    cards = []
    for n, r in enumerate(recipes):
        rows = []
        for i, units in r["reagents"]:
            each = reagent_unit(key, i)
            rows.append(f'<tr><th scope="row">{item_ref(p, i)}</th><td>{units}</td><td data-craft="{n}-e-{i}">{money(each) if each else "—"}</td>'
                        f'<td data-craft="{n}-c-{i}">{money(each * units) if each else "—"}</td></tr>')
        cost, value, made = craft_numbers(key, item, r)
        pk = PROFESSION_PAGES.get(r["profession"])
        prof = (f'<a href="{p.href("en", pk)}">{esc(r["profession"])}</a>' if pk else esc(r["profession"])) + (f' · {esc(r["category"])}' if r["category"] else "")
        if cost is None:
            result = f'<p class="craft-result" data-craft="{n}-result">{esc(MT["make_unpriced"])}</p>'
        else:
            gain = (value or 0) - cost
            word = MT["make_profit"] if gain >= 0 else MT["make_loss"]
            value_line = esc(MT["make_value"]).replace("{units}", esc(units_text(made))).replace("{value}", money(value)).replace("{cut}", str(cut)) if value else ""
            result = (f'<p class="craft-result" data-craft="{n}-result">{value_line}{"<br>" if value_line else ""}'
                      f'<strong class="{"up" if gain >= 0 else "down"}">{esc(word)}: {money(abs(gain))}</strong></p>') if value else f'<p class="craft-result" data-craft="{n}-result"></p>'
        cards.append(f"""<article class="card craft"><h3>{esc(r['name'])}</h3><p class="kicker">{prof}</p>
  <div class="table-wrap"><table class="houses craft-table"><thead><tr><th scope="col">{esc(MT['make_reagent'])}</th><th scope="col">{esc(MT['make_units'])}</th><th scope="col">{esc(MT['make_each'])}</th><th scope="col">{esc(MT['make_cost'])}</th></tr></thead>
  <tbody>{"".join(rows)}</tbody><tfoot><tr><th scope="row" colspan="3">{esc(MT['make_total'])}</th><td data-craft="{n}-total">{money(cost) if cost is not None else "—"}</td></tr></tfoot></table></div>
  {result}</article>""")
    more = len(rel.made_by.get(item) or []) - len(recipes)
    more_html = f'<p class="note">{esc(MT["make_more"].format(n=more))}</p>' if more > 0 else ""
    sub = MT["make_sub"] if lv["live"] else MT["make_sub_fixed"].format(house=MARKET.label(key))
    return (f'<section class="section tight"><div class="wrap">{section_head(MT["make_title"], sub)}'
            f'<div class="craft-grid">{"".join(cards)}</div>{more_html}</div></section>')


def craft_payload(item, lv):
    """What market.js needs to work a recipe out on another house:
    [[units made, [[material, units, merchant price or 0], …], {house: [market or 0, …]}], …]."""
    rel = MARKET.relations
    out = []
    for r in ((rel.made_by.get(item) or [])[:lv["made"]] if rel else []):
        mats = [[i, n, rel.merchant_unit_price(i) or 0] for i, n in r["reagents"]]
        prices = {}
        for h in MARKET.houses:
            row = []
            for i, _n in r["reagents"]:
                st = MARKET.stats(h["key"], i)
                row.append(st["market"] if st and st["now"] else 0)
            if any(row):
                prices[h["key"]] = row
        out.append([(r["made"][0] + r["made"][1]) / 2, mats, prices])
    return out


def used_block(p, item, lv):
    rel = MARKET.relations
    recipes = rel.used_in.get(item) if rel else None
    if not recipes:
        return ""

    def weight(r):
        st = MARKET.stats(MARKET.default, r["item"]) if r["item"] else None
        return (0 if r["item"] in MARKET.slugs else 1, -(st["market"] if st else 0), r["name"])

    shown = sorted(recipes, key=weight)[:lv["used"]]
    rows = []
    for r in shown:
        units = next(n for i, n in r["reagents"] if i == item)
        what = item_link(p, r["item"]) if r["item"] in MARKET.slugs else esc(r["name"])
        st = MARKET.stats(MARKET.default, r["item"]) if r["item"] else None
        val = money(st["market"]) if st and st["now"] else ""
        rows.append(f'<li><span>{what} <span class="dim">· {esc(r["profession"])} · {esc(MT["used_per"].format(n=units))}</span></span><span class="val">{val}</span></li>')
    more = len(recipes) - len(shown)
    more_html = f'<p class="note">{esc(MT["used_more"].format(n=more))}</p>' if more > 0 else ""
    return (f'<section class="section tight"><div class="wrap">{section_head(MT["used_title"], MT["used_sub"])}'
            f'<ul class="related used">{"".join(rows)}</ul>{more_html}</div></section>')


def chance_text(chance, drops, windows):
    if chance is not None:
        p = chance * 100
        return "<1%" if p < 0.5 else f"{min(p, 100):.0f}%"
    return (MT["seen_once"] if drops == 1 else MT["seen"]).format(n=drops, m=windows)


def get_block(p, item, lv):
    rel = MARKET.relations
    if not rel:
        return ""
    sold = rel.merchants(item)[:lv["sold"]]
    sources = rel.sources(item)[:lv["drops"]]
    zones = rel.zones(item)
    if not (sold or sources or zones):
        return ""
    cols = []
    if sold:
        rows = []
        for name, zone, side, price, units in sold:
            where = " · ".join(x for x in (zone, MT["side_" + side] if side else None) if x)
            each = money(price) + (f' <span class="dim">/ {units}</span>' if units > 1 else "")
            where = f' <span class="dim">· {esc(where)}</span>' if where else ""
            rows.append(f'<li><span>{esc(name)}{where}</span><span class="val">{each}</span></li>')
        cols.append(f'<div class="plist"><h3>{esc(MT["sold_title"])}</h3><ol>{"".join(rows)}</ol></div>')
    if sources:
        rows = []
        for kind, name, zone, chance, drops, windows, gathering, sid in sources:
            if kind == "item":
                label = esc(MT["container"]) + ": " + item_ref(p, sid)
            elif kind == "fishing":
                label = esc(MT["fishing"]) + ": " + esc(name)
            elif gathering:
                label = esc(MT["gather_" + gathering]) + ": " + esc(name)
            else:
                label = esc(name)
            where = f' <span class="dim">· {esc(zone)}</span>' if zone else ""
            rows.append(f'<li><span>{label}{where}</span><span class="val">{esc(chance_text(chance, drops, windows))}</span></li>')
        cols.append(f'<div class="plist"><h3>{esc(MT["drops_title"])}</h3><ol>{"".join(rows)}</ol></div>')
    if zones:
        rows = "".join(f"<li><span>{esc(z)}</span></li>" for z in zones)
        cols.append(f'<div class="plist"><h3>{esc(MT["farm_title"])}</h3><p class="hint">{esc(MT["farm_sub"])}</p><ol>{rows}</ol></div>')
    credit = f'<p class="note attribution">{esc(rel.credit)}</p>' if rel.credit and (sold or sources or zones) else ""
    return (f'<section class="section tight"><div class="wrap">{section_head(MT["get_title"])}'
            f'<div class="plist-grid get-grid">{"".join(cols)}</div>{credit}</div></section>')


def relation_fact(item):
    """One fact for the meta description, the most telling first."""
    rel = MARKET.relations
    if not rel:
        return ""
    made = rel.made_by.get(item)
    if made:
        return MT["desc_made"].format(profession=made[0]["profession"])
    sources = rel.sources(item)
    gathered = next((g for _k, _n, _z, _c, _d, _w, g, _s in sources if g), None)
    if gathered:
        return MT["desc_gathered"].format(profession=MT["gather_" + gathered])
    npc = next((n for k, n, *_rest in sources if k == "npc" and n), None)
    if npc:
        return MT["desc_drops"].format(name=npc)
    if rel.merchants(item):
        return MT["desc_sold"]
    return ""


def list_rows(p, kind, rows, key=None):
    """One of the hub's lists, as market.js writes it for another house
    (`key`: the house, for the merchant lists' gain after its cut)."""
    out = []
    net = 1 - market.cut(MARKET.house[key or MARKET.default]["faction"])
    for item, a, b in rows:
        if kind == "traded":
            v = f'{esc(a)} · {money(b)}'
        elif kind == "listed":
            v = f'{a:,} {esc(MT["units_on_sale"])} · {money(b)}'
        elif kind in ("risers", "fallers"):
            v = f'<b class="{"up" if a >= 0 else "down"}">{pct(a)}</b> · {money(b)}'
        elif kind == "vendor":
            # The gain a unit only: a return on a merchant's few coppers says nothing.
            v = (f'<span class="vs">{esc(MT["auction"])}</span> {money(a)} <span class="vs">{esc(MT["vs_merchant"])}</span> {money(b)} <span class="vs">·</span> '
                 f'<b class="up">+{money(a * net - b)}</b>')
        elif kind == "under":
            v = f'<span class="vs">{esc(MT["buy"])}</span> {money(a)} <span class="vs">{esc(MT["merchant_pays"])}</span> {money(b)} <span class="vs">·</span> {roi_html(b - a, a)}'
        else:
            v = f'{money(a)} <span class="vs">{esc(MT["usual"])} {money(b)}</span>'
        out.append(f'<li>{item_link(p, item)}<span class="val">{v}</span></li>')
    return "".join(out) or f'<li class="none">{esc(MT["none"])}</li>'


def chart_svg(points, last, first, d0):
    """Market value a day as an SVG line; the same drawing as market.js's
    chart()."""
    W, H, L, R, T_, B = 720, 240, 12, 88, 16, 30
    if len(points) < 2:
        return f'<p class="chart-empty">{esc(MT["no_history"])}<br>{esc(MT["history_starts"].format(date=history_start()))}</p>'
    lo = min(v for _d, v in points)
    hi = max(v for _d, v in points)
    span = max(hi - lo, hi * 0.04, 1)
    lo, hi = max(0, lo - span * 0.12), hi + span * 0.12
    x0 = min(first, points[0][0])

    def x(d):
        return L + (W - L - R) * (1 if last == x0 else (d - x0) / (last - x0))

    def y(v):
        return T_ + (H - T_ - B) * (1 - (v - lo) / (hi - lo))

    def f(v):
        return f"{v:.1f}"

    line = " ".join(("L" if i else "M") + f(x(d)) + " " + f(y(v)) for i, (d, v) in enumerate(points))
    area = line + f" L{f(x(points[-1][0]))} {H - B} L{f(x(points[0][0]))} {H - B} Z"
    grid = ""
    for i in range(3):
        v = lo + (hi - lo) * (i + 0.5) / 3
        yy = f(y(v))
        grid += f'<line class="grid" x1="{L}" x2="{W - R}" y1="{yy}" y2="{yy}"/><text class="ylab" x="{W - R + 8}" y="{float(yy) + 4:g}">{money_text(v)}</text>'
    import datetime
    start = datetime.date.fromisoformat(d0)

    def date(d):
        t = start + datetime.timedelta(days=d)
        return f"{t.day} {MONTHS['en'][t.month - 1][:3]}"

    ld, lv = points[-1]
    return (f'<svg class="chart" viewBox="0 0 {W} {H}" role="img" aria-label="{esc(MT["chart_label"])}">{grid}'
            f'<path class="area" d="{area}"/><path class="line" d="{line}"/><circle class="dot" cx="{f(x(ld))}" cy="{f(y(lv))}" r="4"/>'
            f'<text class="xlab" x="{L}" y="{H - 8}">{date(x0)}</text><text class="xlab end" x="{W - R}" y="{H - 8}">{date(last)}</text></svg>')


def bars_rows(item):
    """The houses that list `item` now, by region in the site's order:
    [(region, [(house key, market value), …]), …]."""
    groups = {}
    for h in MARKET.houses:
        s = MARKET.stats(h["key"], item)
        if s and s["now"] and s["market"] > 0:
            groups.setdefault(h["region"], []).append((h["key"], s["market"]))
    return [(r, groups[r]) for r in market.ORDER_REGION if r in groups]


def bars_svg(item, key):
    """The item's market value now at every house that lists it, one bar a
    house, grouped by region in two columns (EU and Korea, US and Taiwan
    when all four are there); the chosen house's row is highlighted, the
    cheapest and the dearest coloured. market.js only moves the highlight
    (the bars are the same for every house)."""
    groups = bars_rows(item)
    rows = [r for _g, rs in groups for r in rs]
    if not rows:
        return ""
    lo_key = min(rows, key=lambda r: (r[1], r[0]))[0]
    hi_key = max(rows, key=lambda r: (r[1], r[0]))[0]
    top = max(v for _k, v in rows)
    two = len(rows) + len(groups) > 12 and len(groups) > 1
    cols = [[], []] if two else [[]]
    if two:
        # The bigger regions first, each into the shorter column.
        size = [0, 0]
        for g in sorted(groups, key=lambda g: (-len(g[1]), market.ORDER_REGION.index(g[0]))):
            c = 0 if size[0] <= size[1] else 1
            cols[c].append(g)
            size[c] += len(g[1]) + 1
        for c in cols:
            c.sort(key=lambda g: market.ORDER_REGION.index(g[0]))
    # One SVG a column, side by side on a wide screen and one under the
    # other on a narrow one (the stylesheet), so the labels stay readable.
    W, GAP, ROW, HEAD, LABEL, VALUE = 720, 28, 17, 22, 136, 70
    col_w = round((W - GAP * (len(cols) - 1)) / len(cols))
    bar_w = col_w - LABEL - VALUE
    svgs = []
    for col in cols:
        parts, y = [], 0
        for region, rs in col:
            y += HEAD
            parts.append(f'<text class="rh" y="{y - 7}">{esc(market.REGIONS.get(region, region.upper()))}</text>')
            for hk, v in rs:
                h = MARKET.house[hk]
                name = f'{market.RULESETS.get(h["ruleset"], h["ruleset"])} · {market.FACTIONS.get(h["faction"], h["faction"])}'
                w = max(2, round(bar_w * v / top))
                cls = "b" + (" on" if hk == key else "") + (" lo" if hk == lo_key else "") + (" hi" if hk == hi_key else "")
                # Lean markup (the page has a 40 KB budget): the label and the
                # bar's look come from the stylesheet (.bars text, .bars rect).
                parts.append(f'<g class="{cls}" data-house="{hk}"><text y="{y + 12}">{esc(name)}</text>'
                             f'<rect x="{LABEL}" y="{y + 3}" width="{w}" height="10"/>'
                             f'<text class="v" x="{LABEL + w + 6}" y="{y + 12}">{esc(money_text(v))}</text></g>')
                y += ROW
        svgs.append(f'<svg viewBox="0 0 {col_w} {y + 4}" role="img" aria-label="{esc(MT["bars_label"])}">{"".join(parts)}</svg>')
    lo_v = dict(rows)[lo_key]
    hi_v = dict(rows)[hi_key]
    legend = (f'<p class="bars-legend"><span class="lo-key">{esc(MT["bars_cheapest"])}: {esc(MARKET.label(lo_key))} {money(lo_v)}</span>'
              + (f' <span class="vs">·</span> <span class="hi-key">{esc(MT["bars_dearest"])}: {esc(MARKET.label(hi_key))} {money(hi_v)}</span>' if hi_key != lo_key else "")
              + "</p>")
    return f'<div class="bars{" two" if two else ""}">{"".join(svgs)}</div>' + legend


def from_date(days_after):
    """The first day a figure that needs `days_after` days of history after
    the first can exist ("from 21 Dec 2026"), or "" once it can."""
    if len(MARKET.days) > days_after:
        return ""
    first = datetime.date.fromisoformat(MARKET.days[0])
    return MT["from_date"].format(date=short_day((first + datetime.timedelta(days=days_after)).isoformat()))


def pending_or_dash(text):
    return f'<span class="pending">{esc(text)}</span>' if text else "—"


def summary(item, key):
    """The sentence under an item's name for one house; the same as
    market.js's."""
    s = MARKET.stats(key, item)
    label = MARKET.label(key)
    if not s:
        return MT["not_here"]
    if not s["now"]:
        return MT["not_now"].format(house=label, price=money_text(s["market"]), date=day(MARKET.days[s["seen"]], "en"))
    text = MT["sells_for"].format(price=money_text(s["market"]), house=label)
    text += MT["sales_unknown"] if not s["words"] else s["words"][2]
    if s["median"]:
        d = (s["market"] / s["median"] - 1) * 100
        text += MT["at_median"] if abs(d) < 0.5 else MT["vs_median"].format(pct=f"{abs(d):.0f}", dir=MT["above"] if d > 0 else MT["below"])
    else:
        text += "."
    return text


def glance(item, key):
    s = MARKET.stats(key, item)
    if not s:
        return f'<p class="none">{esc(MT["not_here"])}</p>'
    ch = (pending_or_dash(from_date(FROM_CHANGE7)) if s["change7"] is None
          else f'<b class="{"up" if s["change7"] >= 0 else "down"}">{pct(s["change7"])}</b>')
    if s["now"]:
        sold = f'<span class="pending">{esc(MT["sales_pending"])}</span>' if not s["words"] else esc(s["words"][0])
        cells = [(MT["market"], money(s["market"])), (MT["lowest"], money(s["low"])), (MT["on_sale"], f'{s["qty"]:,}'), (MT["sold_day"], sold)]
    else:
        cells = [(MT["market"], last_html(s).replace('"last"', '"pending"', 1)), (MT["lowest"], "—"), (MT["on_sale"], "—"), (MT["sold_day"], "—")]
    med = pending_or_dash(from_date(FROM_MEDIAN)) if s["median"] is None else money(s["median"])
    cells += [(MT["change7"], ch), (MT["median30"], med)]
    return "".join(f"<div><dt>{esc(a)}</dt><dd>{b}</dd></div>" for a, b in cells)


def verdict(item, key):
    s = MARKET.stats(key, item)
    v = MARKET.items[item]["vendor"]
    if not s:
        return ""
    if not v:
        return f'<strong>{esc(MT["vendor_none"])}</strong>'
    if not s["now"]:
        return esc(MT["vendor_no_auctions"]).replace("{v}", money(v))
    c = market.cut(MARKET.house[key]["faction"])
    net = s["market"] * (1 - c)
    if net > v:
        return f'<strong>{esc(MT["vendor_auction"])}</strong> ' + esc(MT["vendor_auction_text"]).replace("{net}", money(net)).replace("{v}", money(v)).replace("{cut}", str(round(c * 100)))
    return f'<strong>{esc(MT["vendor_merchant"])}</strong> ' + esc(MT["vendor_merchant_text"]).replace("{net}", money(net)).replace("{v}", money(v)).replace("{cut}", str(round(c * 100)))


def spread_text(sp):
    buy, sell, gain = sp
    return esc(MT["spread"]).replace("{buy}", esc(MARKET.label(buy))).replace("{sell}", esc(MARKET.label(sell))).replace("{gain}", money(gain))


def attribution():
    return f'<p class="note attribution">{esc(MT["attribution"])}</p>'


def market_cta(p):
    """The addon from CurseForge first, the free app second."""
    return (f'<aside class="callout"><h2>{esc(MT["cta_title"])}</h2><p>{esc(MT["cta_text"])}</p>'
            + ctas(("primary", CURSEFORGE, MT["cta_button"]), ("", p.href("en", "download/"), MT["cta_app"])) + "</aside>")


LIST_KINDS = ("traded", "risers", "fallers", "cheap", "vendor", "under")


def prices_page():
    key = "prices/"
    m = MARKET
    p = Page("en", key, MT["hub_title"], MT["hub_description"], crumbs=[(T["en"]["nav_prices"], key)], nav=key,
             lastmod=(m.updated or "")[:10], og_title=MT["hub_h1"])
    lists = m.lists(m.default)
    has_sales = bool(lists["traded"])
    cards = ""
    for kind in LIST_KINDS:
        # Most traded, or most listed while sales a day are not measured.
        shown = kind if kind != "traded" or has_sales else "listed"
        rows = lists[shown]
        cards += (f'<article class="plist" data-card="{kind}"{"" if rows else " hidden"}><h3>{esc(MT["list_" + shown])}</h3><p class="hint">{esc(MT["list_" + shown + "_sub"])}</p>'
                  f'<ol data-list="{kind}">{list_rows(p, shown, rows, m.default) if rows else ""}</ol>{score_line(p) if kind == "cheap" else ""}</article>')
    notes = ""
    if trends_pending():
        notes += f'<p class="list-note">{esc(MT["note_trends"].format(date=history_start()))}</p>'
    notes += f'<p class="list-note" data-note="sales"{" hidden" if has_sales else ""}>{esc(MT["note_sales"])}</p>'
    letters = sorted({letter_of(m.items[i]["name"]) for i in m.published}, key=lambda x: (x == "0", x))
    az = "".join(f'<a href="{p.href("en", "prices/" + letter_key(x) + "/")}">{"0–9" if x == "0" else x}</a>' for x in letters)
    how = "".join(f'<div class="trust-item"><h3>{esc(a)}</h3><p>{esc(b)}</p></div>' for a, b in MT["how"])
    p.body = f"""<section class="page-hero prices-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['hub_kicker'])}</p>
  <h1>{esc(MT['hub_h1'])}</h1><p class="lead">{esc(MT['hub_lead'])}</p>
  {search_html(p, big=True, from_url=True)}
  <div class="house-line">{updated_html()}{picker_html()}</div>
  {best_card(p, m.default, live=True)}
</div></section>
<section class="section tight"><div class="wrap">
  <h2 class="lists-title">{esc(MT['lists_title']).replace('{house}', f'<span data-house-label>{esc(m.label(m.default))}</span>')}</h2>
  {notes}<div class="plist-grid">{cards}</div>
</div></section>
{opportunities_band(p)}
{reports_band(p)}
{houses_grid(p)}
<section class="section alt"><div class="wrap">{section_head(MT['browse_title'])}<nav class="az" aria-label="{esc(MT['browse_title'])}">{az}</nav></div></section>
<section class="section"><div class="wrap">{section_head(MT['how_title'])}<div class="trust-grid three">{how}</div>{attribution()}</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>
{market_cfg(p, "hub")}"""
    p.md = "\n\n".join([
        f"# {MT['hub_h1']}", MT["hub_lead"], updated_text(),
        f"Each item has a page at {SITE}items/<name>/ with its market value, lowest price, quantity, sales a day and 7-day change at every house, and a chart of up to 90 days. "
        f"All items, A to Z: {url('en', 'prices/a/')} (and the other letters). "
        f"Each auction house has its own page at {SITE}markets/<house>/ (for example {url('en', house_page_key(m.default))}); "
        f"price gaps between the faction houses and Blackwater: {url('en', ARB_KEY)}."
        + (f" {score_text()} How it is scored: {url('en', SCORE_KEY)}." if SCORE else ""),
        f"## {MT['how_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in MT["how"]),
        MT["attribution"],
    ])
    return p


def best_card(p, key, live=False):
    """The best flip on house `key` (market.best_flip), as a card; `live`:
    market.js shows the chosen house's (the hub)."""
    b = MARKET.best_flip(key)
    attrs = " data-best" if live else ""
    label = f'<span data-house-label>{esc(MARKET.label(key))}</span>' if live else esc(MARKET.label(key))
    return (f'<aside class="best-card"{attrs}{"" if b else " hidden"}><p class="kicker">{esc(MT["best_title"])} {label}</p>'
            f'<div class="best-body">{best_inner(p, b) if b else ""}</div></aside>')


def best_inner(p, b):
    item, low, mkt, v, qty, auctions, hours = b
    line = (esc(MT["best_line"]).replace("{buy}", esc(MT["buy"].capitalize())).replace("{low}", money(low)).replace("{to}", esc(MT["merchant_pays"]))
            .replace("{v}", money(v)).replace("{gain}", f'<b class="up">+{money(v - low)}</b>').replace("{roi}", f'<b class="up">{pct((v - low) / low * 100)}</b>'))
    volume = esc(MT["best_volume"]).replace("{qty}", f"{qty:,}").replace("{auctions}", f"{auctions:,}").replace("{market}", money(mkt))
    stale = f'<p class="hint stale">{esc(MT["best_stale"]).replace("{hours}", str(int(hours)))}</p>' if hours >= market.FLIP_NOTE else ""
    return f'<h2>{item_link(p, item)}</h2><p class="best-line">{line}</p><p class="hint">{volume}</p>{stale}'


def best_md(key):
    b = MARKET.best_flip(key)
    if not b:
        return ""
    item, low, mkt, v, qty, auctions, hours = b
    stale = (" " + MT["best_stale"].replace("{hours}", str(int(hours)))) if hours >= market.FLIP_NOTE else ""
    return (f"**{MT['best_title']} {MARKET.label(key)}:** {MARKET.items[item]['name']}: buy {money_text(low)} → merchant {money_text(v)}, "
            f"+{money_text(v - low)} a unit ({pct((v - low) / low * 100)}); {qty:,} units in {auctions:,} auctions, market value {money_text(mkt)}.{stale}")


def house_groups():
    """The houses by region and ruleset: [((region, ruleset), "EU Normal", [house, …])]."""
    groups = {}
    for h in MARKET.houses:
        groups.setdefault((h["region"], h["ruleset"]), []).append(h)
    return [(g, f"{market.REGIONS.get(g[0], g[0].upper())} {market.RULESETS.get(g[1], g[1].title())}", hs) for g, hs in groups.items()]


def houses_grid(p):
    rows = "".join(
        f'<div class="house-group"><h3>{esc(name)}</h3><ul>'
        + "".join(f'<li><a href="{p.href("en", house_page_key(h["key"]))}">{esc(market.FACTIONS[h["faction"]])}</a></li>' for h in hs)
        + "</ul></div>" for _g, name, hs in house_groups())
    return (f'<section class="section tight" id="houses"><div class="wrap">{section_head(MT["houses_title"], MT["houses_sub"])}'
            f'<div class="house-grid">{rows}</div></div></section>')


def opportunities_band(p):
    """The hub's links to the arbitrage page, the bargain scorecard and the
    profession pages."""
    cards = [f'<a class="opp" href="{p.href("en", ARB_KEY)}"><h3>{esc(MT["arb_link"])}</h3><p>{esc(MT["arb_link_text"])}</p></a>']
    if SCORE:
        cards.append(f'<a class="opp" href="{p.href("en", SCORE_KEY)}"><h3>{esc(MT["sc_h1"])}</h3><p>{esc(MT["sc_link_text"])}</p></a>')
    if PROFESSION_PAGES:
        links = "".join(f'<li><a href="{p.href("en", k)}">{esc(name)}</a></li>' for name, k in sorted(PROFESSION_PAGES.items()))
        cards.append(f'<div class="opp"><h3>{esc(MT["professions_title"])}</h3><p>{esc(MT["professions_sub"])}</p><ul class="prof-links">{links}</ul></div>')
    return (f'<section class="section tight"><div class="wrap">{section_head(MT["opps_title"])}'
            f'<div class="opp-grid">{"".join(cards)}</div></div></section>')


def house_page(key):
    """/markets/<house>/: one house's lists, its best flip and links to the
    items, all in the HTML."""
    m = MARKET
    h = m.house[key]
    label = m.label(key)
    page_key = house_page_key(key)
    rows = m.current.get(key, {})
    items, units = len(rows), sum(r[2] for r in rows.values())
    p = Page("en", page_key, MT["house_title"].format(house=label), MT["house_description"].format(house=label, items=f"{items:,}"),
             crumbs=[(T["en"]["nav_prices"], "prices/"), (label, page_key)], nav="prices/", og_name="en-prices.png", lastmod=m.today)
    lists = m.lists(key)
    # The lists with something in them (trends need 7 days of data: the note says so).
    kinds = [k for k in ("traded", "listed", "risers", "fallers", "cheap", "vendor", "under") if lists[k]]
    cards = "".join(
        f'<article class="plist"><h3>{esc(MT["list_" + k])}</h3><p class="hint">{esc(MT["list_" + k + "_sub"])}</p><ol>{list_rows(p, k, lists[k], key)}</ol>'
        f'{score_line(p, key) if k == "cheap" else ""}</article>'
        for k in kinds)
    notes = f'<p class="list-note">{esc(MT["note_trends"].format(date=history_start()))}</p>' if trends_pending() else ""
    if not lists["traded"]:
        notes += f'<p class="list-note">{esc(MT["note_sales"])}</p>'
    group = [x for x in m.houses if x["region"] == h["region"] and x["ruleset"] == h["ruleset"]]
    gname = f"{market.REGIONS.get(h['region'], h['region'].upper())} {market.RULESETS.get(h['ruleset'], h['ruleset'].title())}"
    others = [f'<li>{house_link(p, x["key"])}</li>' for x in group if x["key"] != key]
    if any(x["faction"] == "blackwater" for x in group):
        others.append(f'<li><a href="{p.href("en", ARB_KEY)}#{h["region"]}-{h["ruleset"]}">{esc(MT["arb_link"])}</a></li>')
    others.append(f'<li><a href="{p.href("en", "prices/")}#houses">{esc(MT["house_all"])}</a></li>')
    lead = MT["house_lead"].format(region=market.REGIONS.get(h["region"], h["region"].upper()), ruleset=market.RULESETS.get(h["ruleset"], h["ruleset"]),
                                   faction=market.FACTIONS[h["faction"]], items=f"{items:,}", units=f"{units:,}")
    p.ld = [{"@type": "ItemList", "name": MT["list_listed"] + " · " + label,
             "itemListElement": [{"@type": "ListItem", "position": n + 1, "url": url("en", "items/" + m.slugs[i] + "/"), "name": m.items[i]["name"]}
                                 for n, (i, _a, _b) in enumerate(lists["listed"])]}] if lists["listed"] else []
    p.body = f"""<section class="page-hero prices-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['house_kicker'])}</p>
  <h1>{esc(MT['house_h1'].format(house=label))}</h1><p class="lead">{esc(lead)}</p>
  {search_html(p)}
  {updated_html()}
  {best_card(p, key)}
</div></section>
<section class="section tight"><div class="wrap">
  <h2 class="lists-title">{esc(MT['house_lists'].format(house=label))}</h2>
  {notes}<div class="plist-grid">{cards}</div>
  <nav class="house-others" aria-label="{esc(MT['house_others'].format(group=gname))}"><h3>{esc(MT['house_others'].format(group=gname))}</h3><ul>{"".join(others)}</ul></nav>
  {attribution()}
</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>
{market_cfg(p, "house")}"""
    md = [f"# {MT['house_h1'].format(house=label)}", lead, updated_text()]
    if best_md(key):
        md.append(best_md(key))
    for k in kinds:
        if lists[k]:
            md.append(f"## {MT['list_' + k]}\n\n{MT['list_' + k + '_sub']}\n\n" + "\n".join(
                f"- [{m.items[i]['name']}]({url('en', 'items/' + m.slugs[i] + '/')}): {list_md(k, a, b, key)}" for i, a, b in lists[k]))
            if k == "cheap" and score_text(key):
                md.append(f"{score_text(key).rstrip('.')} ([{MT['sc_method']}]({url('en', SCORE_KEY)})).")
    md += [f"Other houses of {gname}: " + ", ".join(f"[{m.label(x['key'])}]({url('en', house_page_key(x['key']))})" for x in group if x["key"] != key) + ".",
           MT["attribution"]]
    p.md = "\n\n".join(md)
    return p


def list_md(kind, a, b, key):
    """A list row as plain text (the Markdown twins)."""
    net = 1 - market.cut(MARKET.house[key]["faction"])
    if kind == "traded":
        return f"sold {a} (estimated), {money_text(b)}"
    if kind == "listed":
        return f"{a:,} auctions, {money_text(b)}"
    if kind in ("risers", "fallers"):
        return f"{pct(a)}, {money_text(b)}"
    if kind == "vendor":
        return f"auction {money_text(a)} vs merchant {money_text(b)}, +{money_text(a * net - b)} a unit after the cut"
    if kind == "under":
        return f"buy {money_text(a)} → merchant {money_text(b)}, +{money_text(b - a)} a unit ({pct((b - a) / a * 100)})"
    return f"{money_text(a)}, usually {money_text(b)}"


ARB_KEY = "markets/blackwater-arbitrage/"


def arbitrage_page():
    """/markets/blackwater-arbitrage/: the gaps between each faction house
    and Blackwater, both ways, per region and ruleset."""
    m = MARKET
    p = Page("en", ARB_KEY, MT["arb_title"], MT["arb_description"], crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["arb_h1"], ARB_KEY)],
             nav="prices/", og_name="en-prices.png", lastmod=m.today)
    head = (f'<thead><tr><th scope="col">{esc(MT["arb_item"])}</th><th scope="col">{esc(MT["arb_buy"])}</th>'
            f'<th scope="col">{esc(MT["arb_sell"])}</th><th scope="col">{esc(MT["arb_net"])}</th><th scope="col">{esc(MT["arb_pct"])}</th>'
            f'<th scope="col">{esc(MT["arb_auctions"])}</th></tr></thead>')
    sections, md = [], [f"# {MT['arb_h1']}", MT["arb_lead"].format(n=market.ARB_MIN_AUCTIONS), updated_text()]
    for region, ruleset, rows, count in m.arbitrage():
        name = f"{market.REGIONS.get(region, region.upper())} {market.RULESETS.get(ruleset, ruleset.title())}"
        if rows:
            body = []
            for item, buy, sell, bp, sp, gain, gp, ba, sa in rows:
                body.append(f'<tr><th scope="row">{item_link(p, item)}</th><td>{house_link(p, buy)} <span class="dim">{money(bp)}</span></td>'
                            f'<td>{house_link(p, sell)} <span class="dim">{money(sp)}</span></td><td><b class="up">+{money(gain)}</b></td>'
                            f'<td><b class="up">{pct(gp)}</b></td><td>{ba:,} · {sa:,}</td></tr>')
            more = f'<p class="table-note">{esc(MT["arb_more"].format(n=f"{count - len(rows):,}"))}</p>' if count > len(rows) else ""
            inner = f'<div class="table-wrap"><table class="houses arb">{head}<tbody>{"".join(body)}</tbody></table></div>{more}'
            md.append(f"## {name}\n\n" + "\n".join(
                f"- [{m.items[i]['name']}]({url('en', 'items/' + m.slugs[i] + '/')}): buy at {m.label(b)} {money_text(bp)}, sell at {m.label(s_)} {money_text(sp_)}, "
                f"+{money_text(g)} a unit ({pct(gp_)})" for i, b, s_, bp, sp_, g, gp_, _ba, _sa in rows))
        else:
            inner = f'<p class="none">{esc(MT["arb_none"])}</p>'
            md.append(f"## {name}\n\n{MT['arb_none']}")
        sections.append(f'<section class="arb-group" id="{region}-{ruleset}"><h2>{esc(name)}</h2>{inner}</section>')
    how = "".join(f'<div class="trust-item"><h3>{esc(a)}</h3><p>{esc(b)}</p></div>' for a, b in MT["arb_how"])
    p.body = f"""<section class="page-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['arb_kicker'])}</p>
  <h1>{esc(MT['arb_h1'])}</h1><p class="lead">{esc(MT['arb_lead'].format(n=market.ARB_MIN_AUCTIONS))}</p>{updated_html()}
</div></section>
<section class="section tight"><div class="wrap">{"".join(sections)}{attribution()}</div></section>
<section class="section alt"><div class="wrap">{section_head(MT['arb_how_title'])}<div class="trust-grid two">{how}</div></div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>
{market_cfg(p, "arbitrage")}"""
    md += [f"## {MT['arb_how_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in MT["arb_how"]), MT["attribution"]]
    p.md = "\n\n".join(md)
    return p


SCORE_KEY = "markets/bargain-scorecard/"


def score_day(t, hour=False):
    """Unix seconds as "22 December 2026" (", 11:00 UTC" with `hour`)."""
    d = datetime.datetime.fromtimestamp(t, datetime.timezone.utc)
    return day(d.date().isoformat(), "en") + (d.strftime(", %H:%M UTC") if hour else "")


def score_text(where="all"):
    """The sentence under a "Cheaper than usual" list on the 7-day
    scorecard (scorecard.headline): `where` "all" for the hub (every house
    the picker shows), a house for its page, which says the house's own
    share when it has one and every house's otherwise. "" without a
    scorecard."""
    if not SCORE:
        return ""
    kind, value = scorecard.headline(SCORE)
    if kind == "waiting":
        return MT["sc_line_waiting"].format(date=score_day(value, hour=True))
    if kind == "none":
        return MT["sc_line_none"]
    if kind == "pending":
        return MT["sc_line_pending"].format(date=score_day(value))
    line = "sc_line_share"
    if where != "all":
        own = scorecard.headline(SCORE, where)
        if own[0] == "share":
            kind, value, line = own[0], own[1], "sc_line_house"
        else:
            line = "sc_line_all"
    if kind == "few":
        return MT["sc_line_few"]
    _shown, scored, worked = value
    return MT[line].format(n=scorecard.in_ten(worked, scored), worked=f"{worked:,}", scored=f"{scored:,}")


def score_line(p, where="all"):
    """score_text() with the link to the method, under a list."""
    text = score_text(where)
    if not text:
        return ""
    return f'<p class="hint score-line">{esc(text.rstrip("."))} (<a href="{p.href("en", SCORE_KEY)}">{esc(MT["sc_method"])}</a>).</p>'


def score_periods():
    """The scorecard's columns: [(days, heading)]. Before a period's days
    have all been scored it is headed "Since <first results>", and two such
    periods are the same numbers: only the longest is kept."""
    since = MT["sc_period_since"].format(date=short_day(datetime.datetime.fromtimestamp(SCORE["first"], datetime.timezone.utc).date().isoformat()))
    full = [(d, MT["sc_period"].format(days=d)) for d in scorecard.PERIODS if SCORE["now"] - SCORE["first"] >= d * scorecard.DAY]
    return full + ([(scorecard.PERIODS[-1], since)] if len(full) < len(scorecard.PERIODS) else [])


def score_cells(c):
    sh = scorecard.share(c)
    share = f"{sh * 100:.0f}%" if sh is not None else f'<span class="dim">{esc(MT["sc_too_few"])}</span>'
    return f"<td>{c[0]:,}</td><td>{c[1]:,}</td><td>{c[2]:,}</td><td>{share}</td>"


def score_md(c):
    sh = scorecard.share(c)
    return f"{c[0]:,} shown, {c[1]:,} scored, {c[2]:,} worked" + (f" ({sh * 100:.0f}%)" if sh is not None else f" ({MT['sc_too_few']})")


def score_table(first_col, rows, periods):
    """A table of the scorecard: `rows` [(row heading HTML, where, bucket)]."""
    groups = "".join(f'<th scope="colgroup" colspan="4">{esc(head)}</th>' for _d, head in periods)
    cols = "".join(f'<th scope="col">{esc(MT[k])}</th>' for _d in periods for k in ("sc_col_shown", "sc_col_scored", "sc_col_worked", "sc_col_share"))
    body = "".join(f'<tr><th scope="row">{head}</th>' + "".join(score_cells(scorecard.counts(SCORE, d, where, b)) for d, _h in periods) + "</tr>"
                   for head, where, b in rows)
    return (f'<div class="table-wrap"><table class="houses scorecard"><thead><tr><th scope="col" rowspan="2">{esc(first_col)}</th>{groups}</tr>'
            f"<tr>{cols}</tr></thead><tbody>{body}</tbody></table></div>")


def scorecard_page():
    """/markets/bargain-scorecard/: how many of the bargains the pages show
    (the "Cheaper than usual" lists) reached their resale price within three
    days, overall and house by house, over the last 7 and 30 days, and the
    rule. Before any bargain is scored: the rule and when the first results
    come, no number."""
    m, s = MARKET, SCORE
    p = Page("en", SCORE_KEY, MT["sc_title"], MT["sc_description"], crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["sc_h1"], SCORE_KEY)],
             nav="prices/", og_name="en-prices.png", lastmod=m.today)
    kind, value = scorecard.headline(s)
    if kind == "waiting":
        big = MT["sc_waiting"].format(date=score_day(value, hour=True), since=score_day(s["since"]))
    elif kind == "none":
        big = MT["sc_none"].format(seen=scorecard.MIN_SEEN, window=scorecard.WINDOW)
    elif kind == "pending":
        big = MT["sc_pending"].format(first=score_day(s["first"]), date=score_day(value))
    elif kind == "few":
        big = MT["sc_few"].format(scored=f"{value[1]:,}", min=scorecard.MIN_SCORED)
    else:
        _shown, scored, worked = value
        big = MT["sc_share"].format(n=scorecard.in_ten(worked, scored), worked=f"{worked:,}", scored=f"{scored:,}", pct=f"{worked / scored * 100:.0f}%")
    # Before any result, nothing but the rule and the date: no count at all.
    following = MT["sc_open"].format(n=f'{s["open"]:,}') if s["open"] and s["scored"] else ""
    md = [f"# {MT['sc_h1']}", MT["sc_lead"], updated_text(), big + (" " + following if following else "")]
    tables = ""
    if s["scored"]:
        periods = score_periods()
        buckets = [b for b in scorecard.BUCKETS if any(scorecard.counts(s, d, "all", b)[0] for d, _h in periods)]
        all_rows = [(esc(MT["sc_bucket_all"]), "all", "all")] + [(esc(MT["sc_bucket_" + b]), "all", b) for b in buckets]
        house_rows = [(house_link(p, h["key"]), h["key"], "all") for h in m.houses if any(scorecard.counts(s, d, h["key"])[0] for d, _h in periods)]
        split_rows = [(f'{house_link(p, h["key"])} <span class="dim">{esc(MT["sc_bucket_" + b])}</span>', h["key"], b)
                      for h in m.houses for b in scorecard.BUCKETS if any(scorecard.counts(s, d, h["key"], b)[0] for d, _h in periods)]
        note = f'<p class="table-note">{esc(MT["sc_table_note"].format(min=scorecard.MIN_SCORED))}</p>'
        tables = (f'<section class="section tight"><div class="wrap">'
                  f'<h2 class="lists-title">{esc(MT["sc_all_title"])}</h2>{score_table(MT["sc_col_kind"], all_rows, periods)}'
                  f'<p class="list-note">{esc(MT["sc_split_note"])}</p>'
                  f'<h2 class="lists-title">{esc(MT["sc_houses_title"])}</h2>{score_table(MT["sc_col_house"], house_rows, periods)}{note}'
                  f'<details class="report-house"><summary><h2>{esc(MT["sc_split_title"])}</h2></summary>{score_table(MT["sc_col_house"], split_rows, periods)}</details>'
                  f"{attribution()}</div></section>")
        for d, head in periods:
            md.append(f"## {MT['sc_all_title']}: {head}\n\n" + "\n".join(
                f"- {MT['sc_bucket_' + b]}: {score_md(scorecard.counts(s, d, 'all', b))}" for b in ["all"] + buckets))
            md.append(f"## {MT['sc_houses_title']}: {head}\n\n" + "\n".join(
                f"- {m.label(where)}: {score_md(scorecard.counts(s, d, where))}" for _x, where, _b in house_rows))
        md += [MT["sc_split_note"], MT["sc_table_note"].format(min=scorecard.MIN_SCORED)]
    how = "".join(f'<div class="trust-item"><h3>{esc(a)}</h3><p>{esc(b)}</p></div>' for a, b in MT["sc_how"])
    p.body = f"""<section class="page-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['sc_kicker'])}</p>
  <h1>{esc(MT['sc_h1'])}</h1><p class="lead">{esc(MT['sc_lead'])}</p>{updated_html()}
  <p class="score-big">{esc(big)}</p>{f'<p class="hint">{esc(following)}</p>' if following else ""}
</div></section>
{tables}
<section class="section alt"><div class="wrap">{section_head(MT['sc_how_title'])}<div class="trust-grid two">{how}</div></div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>
{market_cfg(p, "scorecard")}"""
    md += [f"## {MT['sc_how_title']}\n\n" + "\n".join(f"- **{a}**: {b}" for a, b in MT["sc_how"]), MT["attribution"]]
    p.md = "\n\n".join(md)
    return p


# Profession name → its page's key, for the professions with one (set by
# profession_pages(), before the item pages link to them).
PROFESSION_PAGES = {}
PROF_TOP = 25


def profession_rows(key, recipes):
    """The most profitable recipes on house `key`: [(recipe index, cost,
    value after the cut)], the largest profit first, only profitable ones."""
    out = []
    for n, r in enumerate(recipes):
        cost, value, _units = craft_numbers(key, r["item"], r)
        if cost is not None and value is not None and value > cost:
            out.append((n, round(cost), value))
    out.sort(key=lambda x: (-(x[2] - x[1]), x[0]))
    return out[:PROF_TOP]


def prof_row_html(p, r, cost, value):
    gain = value - cost
    link = f'<a class="q{MARKET.items[r["item"]]["quality"]}" href="{p.href("en", "items/" + MARKET.slugs[r["item"]] + "/")}">{esc(r["name"])}</a>'
    return (f'<tr><th scope="row">{link}</th><td>{money(cost)}</td><td>{money(value)}</td>'
            f'<td><b class="up">+{money(gain)}</b></td><td><b class="up">{pct(gain / cost * 100) if cost else "—"}</b></td></tr>')


def profession_pages():
    """/professions/<profession>/ for each profession whose recipes make an
    item with a price page: the most profitable recipes on the default
    house, and on any other in the page's data (market.js)."""
    m = MARKET
    rel = m.relations
    if not rel:
        return []
    by_prof = {}
    for r in sorted(rel.recipes.values(), key=lambda r: r["id"]):
        # Not Blizzard's test professions ("Test Profession [DNT]": do not translate).
        if r["profession"] and r["item"] in m.slugs and not re.search(r"\bDNT\b", r["profession"]):
            by_prof.setdefault(r["profession"], []).append(r)
    PROFESSION_PAGES.clear()
    for name in by_prof:
        PROFESSION_PAGES[name] = "professions/" + market.slug_of(name) + "/"
    pages = []
    for name, recipes in sorted(by_prof.items()):
        key = PROFESSION_PAGES[name]
        per_house = {h["key"]: profession_rows(h["key"], recipes) for h in m.houses}
        used = sorted({n for rows in per_house.values() for n, _c, _v in rows})
        p = Page("en", key, MT["prof_title"].format(profession=name),
                 MT["prof_description"].format(profession=name, house=m.label(m.default), n=f"{len(recipes):,}"),
                 crumbs=[(T["en"]["nav_prices"], "prices/"), (name, key)], nav="prices/", og_name="en-prices.png", lastmod=m.today)
        rows = per_house[m.default]
        body = "".join(prof_row_html(p, recipes[n], c, v) for n, c, v in rows)
        names = {n: [recipes[n]["name"], m.slugs[recipes[n]["item"]], m.items[recipes[n]["item"]]["quality"], m.items[recipes[n]["item"]].get("icon") or ""] for n in used}
        data = json.dumps({"r": names, "h": {k: [[n, c, v] for n, c, v in rows_] for k, rows_ in per_house.items() if rows_}},
                          ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")
        head = (f'<thead><tr><th scope="col">{esc(MT["prof_recipe"])}</th><th scope="col">{esc(MT["prof_cost"])}</th><th scope="col">{esc(MT["prof_value"])}</th>'
                f'<th scope="col">{esc(MT["prof_profit"])}</th><th scope="col">{esc(MT["prof_roi"])}</th></tr></thead>')
        others = "".join(f'<li><a href="{p.href("en", k)}">{esc(n)}</a></li>' for n, k in sorted(PROFESSION_PAGES.items()) if n != name)
        p.body = f"""<section class="page-hero prices-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['prof_kicker'])}</p>
  <h1>{esc(MT['prof_h1'].format(profession=name))}</h1><p class="lead">{esc(MT['prof_lead'])}</p>
  <div class="house-line">{updated_html()}{picker_html()}</div>
</div></section>
<section class="section tight"><div class="wrap">
  <h2 class="lists-title"><span data-house-label>{esc(m.label(m.default))}</span></h2>
  <div class="table-wrap"><table class="houses prof">{head}<tbody id="prof-rows">{body}</tbody></table></div>
  <p class="none" id="prof-none"{" hidden" if rows else ""}>{esc(MT['prof_none'])}</p>
  <p class="table-note">{esc(MT['prof_note'])}</p>
  {f'<p class="live-link"><a href="{p.href("en", LEVELING_PAGES[market.slug_of(name)])}">{esc(MT["lv_link"].format(profession=name))}</a></p>' if market.slug_of(name) in LEVELING_PAGES else ''}
  {'<nav class="house-others"><h3>' + esc(MT['professions_title']) + '</h3><ul>' + others + '</ul></nav>' if others else ''}
  {attribution()}{f'<p class="note attribution">{esc(rel.credit)}</p>' if rel.credit else ''}
</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>
<script type="application/json" id="prof-data">{data}</script>
{market_cfg(p, "profession")}"""
        md = [f"# {MT['prof_h1'].format(profession=name)}", MT["prof_lead"], updated_text(), f"## {m.label(m.default)}"]
        md.append("\n".join(f"- [{recipes[n]['name']}]({url('en', 'items/' + m.slugs[recipes[n]['item']] + '/')}): materials {money_text(c)}, "
                             f"sells for {money_text(v)} after the cut, +{money_text(v - c)} a craft" for n, c, v in rows) or MT["prof_none"])
        md += [MT["prof_note"], MT["attribution"]]
        p.md = "\n\n".join(md)
        pages.append(p)
    return pages


# ------------------------------------------------------------ live guides
# The living guides (capital market-data guides: leveling, dungeons,
# farming), worked out again from each collection's prices for the main
# houses. Each guide has a page for the default house and one for each
# other house; numbers and names come from the files and are escaped here.

LEVELING_PAGES = {}  # profession slug -> the default house's leveling page key
LEVELING_HUB = "professions/leveling/"
DUNGEONS_KEY = "dungeons/"
FARMING_KEY = "farming/"
UMBRAL_HOME = "https://umbralmarket.com/forever"


def _int0(v):
    return int(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else 0


def level_range(lv):
    """[12, 15] as 12–15, [16, 16] as 16; "" when not two numbers."""
    if not (isinstance(lv, list) and len(lv) == 2):
        return ""
    a, b = _int0(lv[0]), _int0(lv[1])
    return str(a) if a == b else f"{a}–{b}"


def guide_doc(name):
    return MARKET.guides.get(name) if MARKET else None


def guide_default(doc):
    """The house a guide's main page shows: the site's default when the
    guide has it, else its first."""
    return MARKET.default if MARKET.default in doc["houses"] else doc["houses"][0]


def guide_key(base, doc, house):
    return base if house == guide_default(doc) else f"{base}{house}/"


def guide_updated(doc):
    m = re.match(r"(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})", doc.get("updated") or "")
    return MT["live_updated"].format(time=f"{day(m.group(1), 'en')}, {m.group(2)}") if m else ""


def house_chips(p, base, doc, current, anchor=""):
    """Links to the same guide at every house of the guide."""
    chips = "".join(
        f'<a class="hchip{" on" if h == current else ""}" data-house="{esc(h)}" href="{p.href("en", guide_key(base, doc, h), anchor)}"'
        f'{" aria-current=\"page\"" if h == current else ""}>{esc(MARKET.label(h))}</a>' for h in doc["houses"])
    return f'<nav class="hchips" aria-label="{esc(MT["live_houses"])}">{chips}</nav>'


def guide_picker(p, base, doc, current):
    """The house picker on a guide's page (region, ruleset, faction,
    remembered as on the price pages): the script opens the guide at the
    chosen house, or at the closest house it covers, and says so. Without
    the script the chips do it."""
    pages = {h: p.href("en", guide_key(base, doc, h)) for h in doc["houses"]}
    note = f'<p class="guide-note" hidden data-text="{esc(MT["guide_nearest"])}"></p>'
    return picker_html() + note + market_cfg(p, "guide", {"guide": pages, "here": current})


def guide_hero(p, h1, lead, doc, base, house):
    return (f'<section class="page-hero prices-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT["live_kicker"])}</p>'
            f'<h1>{esc(h1)}</h1><p class="lead">{esc(lead)}</p><p class="updated">{esc(guide_updated(doc))} {esc(MT["live_moves"])}</p>'
            f'{guide_picker(p, base, doc, house)}{house_chips(p, base, doc, house)}</div></section>')


def name_ref(p, item, fallback=""):
    """An item by its id: its page when it has one, else its name."""
    item = _int0(item)
    if MARKET and item in MARKET.items:
        return item_ref(p, item)
    return esc(fallback) if fallback else f"Item #{item}"


def umbral_credit():
    return f'<p class="note attribution">{esc(MT["lv_credit"])}: <a href="{UMBRAL_HOME}">Data by Umbral Market</a></p>'


def world_note(doc):
    credit = doc.get("world_credit") or doc.get("credit") or ""
    return f'<p class="note attribution">{esc(credit)}</p>' if isinstance(credit, str) and credit else ""


# ---- professions 1-300

def leveling_learn(p, st):
    learn = st.get("learn") or ""
    if learn == "known":
        return esc(MT["lv_learn_known"])
    if learn == "trainer":
        return esc(MT["lv_learn_trainer"])
    if learn == "trainer_estimated":
        return esc(MT["lv_learn_trainer_est"])
    if learn == "vendor":
        where = st.get("learn_where") or ""
        return esc(MT["lv_learn_vendor"]) + (f'<br><span class="dim">{esc(where)}</span>' if isinstance(where, str) and where else "")
    if learn == "auction":
        item = _int0(st.get("learn_item"))
        return esc(MT["lv_learn_auction"]) + (f"<br>{name_ref(p, item)}" if item else "")
    return "—"


def leveling_mats(p, st):
    out = []
    for m_ in st.get("mats") or []:
        if not isinstance(m_, list) or len(m_) < 5:
            continue
        item, units, _cost, source, made = _int0(m_[0]), _int0(m_[1]), m_[2], m_[3], m_[4]
        tail = ""
        if source == "vendor":
            tail = f' <span class="dim">({esc(MT["lv_merchant"])})</span>'
        elif source == "craft" and isinstance(made, str) and made:
            tail = f' <span class="dim">({esc(MT["lv_made"].format(recipe=made))})</span>'
        out.append(f'<span class="mat">{units:,} × {name_ref(p, item)}{tail}</span>')
    return "<br>".join(out) or "—"


def leveling_rows(p, path):
    rows = []
    for st in path.get("steps") or []:
        if not isinstance(st, dict):
            continue
        a, b = _int0(st.get("from")), _int0(st.get("to"))
        if st.get("k") == "rank":
            lines = [x for x in st.get("lines") or [] if isinstance(x, str)] or [st.get("title") or ""]
            rows.append(f'<tr class="rank-row"><th scope="row">{a}</th><td colspan="5"><b>{esc(lines[0])}</b> <span class="dim">{" ".join(esc(x) for x in lines[1:])}</span></td></tr>')
            continue
        product = _int0(st.get("product"))
        title = esc(st.get("title") or "")
        recipe = (f'<a class="q{MARKET.items[product]["quality"]}" href="{p.href("en", "items/" + MARKET.slugs[product] + "/")}">{icon_img(product)}{title}</a>'
                  if product in MARKET.slugs else title)
        crafts = _int0(st.get("crafts"))
        sure = _int0(st.get("crafts_95"))
        crafts_cell = f'{crafts:,}' + (f'<br><span class="dim">{esc(MT["lv_sure"].format(n=f"{sure:,}"))}</span>' if sure > crafts else "")
        net = _int0(st.get("net"))
        rows.append(f'<tr><th scope="row">{a}–{b}</th><td>{recipe}</td><td>{crafts_cell}</td><td class="mats">{leveling_mats(p, st)}</td>'
                    f'<td>{money(net) if net > 0 else ("+" + money(-net) if net < 0 else "—")}</td><td>{leveling_learn(p, st)}</td></tr>')
    return "".join(rows)


def leveling_page(slug, prof, doc, house):
    m = MARKET
    path = prof["houses"][house]
    name = prof["name"]
    label = m.label(house)
    key = guide_key(f"professions/{slug}/leveling/", doc, house)
    total = _int0(path.get("total"))
    cost = money_text(total) if total >= 0 else "+" + money_text(-total)
    p = Page("en", key, MT["lv_title"].format(profession=name, house=label), MT["lv_description"].format(profession=name, house=label, cost=cost),
             crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["lv_hub_h1"], LEVELING_HUB), (name, key)], nav="prices/", og_name="en-prices.png",
             lastmod=(doc.get("updated") or m.today)[:10])
    h1 = MT["lv_h1"].format(profession=name, house=label)
    to = _int0(path.get("to"))
    cells = [(MT["lv_total"], money(total) if total >= 0 else "+" + money(-total), MT["lv_total_sub"]),
             (MT["lv_materials"], money(_int0(path.get("materials"))), ""),
             (MT["lv_recipes"], money(_int0(path.get("recipes"))), ""),
             (MT["lv_back"], money(_int0(path.get("recovered"))), ""),
             (MT["lv_keep"], money(_int0(path.get("keep_aside"))), MT["lv_keep_sub"]),
             (MT["lv_crafts"], f'{_int0(path.get("crafts")):,}', "")]
    if _int0(path.get("ranks")):
        cells.append((MT["lv_ranks"], money(_int0(path.get("ranks"))), ""))
    glance_html = "".join(f'<div><dt>{esc(a)}</dt><dd>{b}</dd>{f"<p class=\"hint\">{esc(c)}</p>" if c else ""}</div>' for a, b, c in cells)
    head_row = "".join(f'<th scope="col">{esc(MT[k])}</th>' for k in ("lv_skill", "lv_recipe", "lv_crafts", "lv_mats", "lv_net", "lv_learn"))
    shop = []
    for row in path.get("shopping") or []:
        if not isinstance(row, list) or len(row) < 5:
            continue
        item, units, tot, vendor, short = _int0(row[0]), _int0(row[1]), _int0(row[2]), _int0(row[3]), _int0(row[4])
        where = esc(MT["lv_from_merchant"] if vendor else MT["lv_from_auction"])
        if short:
            where += f'<br><span class="dim">{esc(MT["lv_short"].format(n=f"{short:,}"))}</span>'
        shop.append(f'<tr><td>{units:,}</td><th scope="row">{name_ref(p, item)}</th><td>{money(tot)}</td><td>{where}</td></tr>')
    notes = "".join(f"<li>{esc(n)}</li>" for n in path.get("notes") or [] if isinstance(n, str))
    stop = path.get("stop") if isinstance(path.get("stop"), str) else ""
    prof_link = next((k for n, k in PROFESSION_PAGES.items() if market.slug_of(n) == slug), None)
    others = "".join(f'<li><a href="{p.href("en", LEVELING_PAGES[s])}">{esc(x["name"])}</a></li>'
                     for s, x in sorted(doc["professions"].items(), key=lambda kv: kv[1]["name"]) if s != slug and s in LEVELING_PAGES)
    p.body = f"""{guide_hero(p, h1, MT['lv_lead'], doc, f"professions/{slug}/leveling/", house)}
<section class="section tight"><div class="wrap">
  <dl class="glance live-glance">{glance_html}</dl>
  {f'<p class="note live-stop"><b>{esc(MT["lv_stop"])}:</b> {esc(stop)}</p>' if stop else ''}
  <h2 class="lists-title">{esc(MT['lv_steps'])}{f' <span class="dim">1–{to}</span>' if to else ''}</h2>
  <div class="table-wrap"><table class="houses live-steps"><thead><tr>{head_row}</tr></thead><tbody>{leveling_rows(p, path)}</tbody></table></div>
  <h2 class="lists-title">{esc(MT['lv_shopping'])}</h2>
  <div class="table-wrap"><table class="houses live-shop"><thead><tr><th scope="col">{esc(MT['lv_units'])}</th><th scope="col">{esc(MT['lv_item'])}</th><th scope="col">{esc(MT['lv_materials'])}</th><th scope="col">{esc(MT['lv_where'])}</th></tr></thead><tbody>{"".join(shop)}</tbody></table></div>
  <h2 class="lists-title">{esc(MT['lv_notes'])}</h2>
  <ul class="live-notes">{notes}</ul>
  <p class="table-note">{esc(MT['lv_live'])} <a href="{p.href('en', 'addon/')}">{esc(T['en']['nav_addon'])}</a></p>
  {f'<p><a href="{p.href("en", prof_link)}">{esc(MT["lv_recipes_link"].format(profession=name))}</a></p>' if prof_link else ''}
  {f'<nav class="house-others"><h3>{esc(MT["lv_other"])}</h3><ul>{others}</ul></nav>' if others else ''}
  {umbral_credit()}{world_note(doc)}{attribution()}
</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>"""
    md = [f"# {h1}", MT["lv_lead"], guide_updated(doc),
          f"- {MT['lv_total']}: {cost} ({MT['lv_total_sub']})", f"- {MT['lv_keep']}: {money_text(_int0(path.get('keep_aside')))}",
          f"## {MT['lv_steps']}"]
    for st in path.get("steps") or []:
        if isinstance(st, dict) and st.get("k") == "craft":
            md.append(f"- {_int0(st.get('from'))}–{_int0(st.get('to'))}: {st.get('title')} × {_int0(st.get('crafts'))}, {money_text(_int0(st.get('net')))} net")
        elif isinstance(st, dict):
            md.append(f"- {st.get('title')} ({_int0(st.get('from'))}): " + " ".join(x for x in st.get("lines") or [] if isinstance(x, str)))
    md += [MT["lv_live"], f"{MT['lv_credit']}: Data by Umbral Market ({UMBRAL_HOME})"]
    p.md = "\n\n".join(md)
    return p


def leveling_prepare():
    """Checks leveling.json's professions and notes each one's page
    (LEVELING_PAGES), for the profession pages' links."""
    doc = guide_doc("leveling")
    LEVELING_PAGES.clear()
    if not doc or not isinstance(doc.get("professions"), dict):
        return
    profs = {}
    for slug, prof in doc["professions"].items():
        if not (isinstance(slug, str) and market.KEY_RE.match(slug) and isinstance(prof, dict) and isinstance(prof.get("houses"), dict)):
            continue
        houses = {h: x for h, x in prof["houses"].items() if h in doc["houses"] and isinstance(x, dict)}
        if not houses or not isinstance(prof.get("name"), str):
            continue
        profs[slug] = {"name": market.clean_text(prof["name"], 40), "houses": houses}
    doc["professions"] = profs
    for slug, prof in sorted(profs.items()):
        if guide_default(doc) in prof["houses"]:
            LEVELING_PAGES[slug] = f"professions/{slug}/leveling/"


def leveling_pages():
    """/professions/leveling/ and each profession's 1-300 path at every
    house of leveling.json (after leveling_prepare)."""
    doc = guide_doc("leveling")
    if not LEVELING_PAGES:
        return []
    profs = doc["professions"]
    pages = []
    for slug, prof in sorted(profs.items()):
        if slug not in LEVELING_PAGES:
            continue
        for house in doc["houses"]:
            if house in prof["houses"]:
                pages.append(leveling_page(slug, prof, doc, house))
    if not LEVELING_PAGES:
        return []
    hubs = [leveling_hub(doc, house) for house in doc["houses"] if any(house in profs[s]["houses"] for s in LEVELING_PAGES)]
    return hubs + pages


def leveling_hub(doc, house):
    """/professions/leveling/ (the default house) and its twin at every
    other house: what each profession's path 1-300 costs there."""
    profs = doc["professions"]
    label = MARKET.label(house)
    key = guide_key(LEVELING_HUB, doc, house)
    hub = Page("en", key, MT["lv_hub_title"] if house == guide_default(doc) else MT["lv_hub_title_house"].format(house=label),
               MT["lv_hub_description"].format(house=label),
               crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["lv_hub_h1"], LEVELING_HUB)] + ([] if key == LEVELING_HUB else [(label, key)]),
               nav="prices/", og_name="en-prices.png", lastmod=(doc.get("updated") or MARKET.today)[:10])
    cards = []
    for slug, page in sorted(LEVELING_PAGES.items(), key=lambda kv: profs[kv[0]]["name"]):
        path = profs[slug]["houses"].get(house)
        if not path:
            continue
        total = _int0(path.get("total"))
        to = _int0(path.get("to"))
        href = hub.href("en", guide_key(f"professions/{slug}/leveling/", doc, house))
        cards.append(f'<li><a href="{href}">{esc(profs[slug]["name"])}{f" 1–{to}" if to else ""}</a>'
                     f'<span class="val">{money(total) if total >= 0 else "+" + money(-total)}</span></li>')
    hub.body = f"""{guide_hero(hub, MT['lv_hub_h1'], MT['lv_hub_lead'], doc, LEVELING_HUB, house)}
<section class="section tight"><div class="wrap narrow">
  <h2 class="lists-title">{esc(MT['lv_hub_cost'].format(house=label))}</h2>
  <ul class="related live-list">{"".join(cards)}</ul>
  <p class="table-note">{esc(MT['lv_total_lead'])}. {esc(MT['lv_live'])}</p>
  {umbral_credit()}{attribution()}
</div></section>"""
    hub.md = "\n\n".join([f"# {MT['lv_hub_h1']}", MT["lv_hub_lead"], guide_updated(doc), f"## {MT['lv_hub_cost'].format(house=label)}"]
                         + [f"- [{profs[s]['name']}]({twin('en', guide_key(f'professions/{s}/leveling/', doc, house))}): {money_text(_int0(profs[s]['houses'][house].get('total')))}"
                            for s in sorted(LEVELING_PAGES) if house in profs[s]["houses"]])
    return hub


# ---- dungeons

def dungeon_slug(d):
    return market.slug_of(d.get("name") or "")


# A dungeon's picture from the game's Adventure Guide, as Blizzard's image
# service serves it (the collector keeps no other): never copied here.
ART_RE = re.compile(r"^https://render\.worldofwarcraft\.com/[a-z0-9-]{2,24}/zones/[a-z0-9_-]{1,80}\.jpg$")


def dungeon_art(d):
    art = d.get("art")
    return art if isinstance(art, str) and ART_RE.match(art) else None


def art_img(url, cls, width, height):
    return (f'<img class="{cls}" src="{esc(url)}" width="{width}" height="{height}" alt="" loading="lazy" decoding="async" '
            f'referrerpolicy="no-referrer">')


def dungeon_gallery(p, doc, house, limit=6):
    """The dungeons and raids worth most at a house, each with its picture."""
    cards = []
    for d in sorted(doc["dungeons"], key=lambda d: -_int0((d["houses"].get(house) or {}).get("value"))):
        c = d["houses"].get(house)
        art = dungeon_art(d)
        value = _int0((c or {}).get("value"))
        if not (art and d.get("bosses") and value > 0):
            continue
        kind = MT["dg_raid"] if d.get("raid") else MT["dg_dungeon"]
        cards.append(f'<a class="dg-card" href="{p.href("en", DUNGEONS_KEY + dungeon_slug(d) + "/")}">{art_img(art, "dg-art", 400, 200)}'
                     f'<span class="dg-shade"></span><span class="dg-kind">{esc(kind)}</span><span class="dg-name">{esc(d["name"])}</span>'
                     f'<span class="dg-val">{money(value)} <span class="dim">{esc(MT["dg_a_clear"])}</span></span></a>')
        if len(cards) >= limit:
            break
    return f'<div class="dg-gallery">{"".join(cards)}</div>' if len(cards) >= 2 else ""


def dungeon_rows(p, doc, house, raid):
    rows, n = [], 0
    for d in sorted(doc["dungeons"], key=lambda d: -_int0((d["houses"].get(house) or {}).get("value"))):
        c = d["houses"].get(house)
        if bool(d.get("raid")) != raid or not d.get("bosses") or not c:
            continue
        n += 1
        top = c.get("top") or []
        worth = name_ref(p, top[0][0]) if top and isinstance(top[0], list) else "—"
        levels = level_range(d.get("levels")) or "—"
        value = _int0(c.get("value"))
        rows.append(f'<tr><td>{n}</td><th scope="row"><a href="{p.href("en", DUNGEONS_KEY + dungeon_slug(d) + "/")}">{esc(d["name"])}</a></th>'
                    f'<td>{levels}</td><td>{len(d["bosses"])}</td><td><b>{money(value) if value > 0 else "—"}</b></td><td>{worth}</td></tr>')
    return "".join(rows)


def dungeons_table(p, doc, house, raid):
    rows = dungeon_rows(p, doc, house, raid)
    if not rows:
        return ""
    head = "".join(f'<th scope="col">{esc(MT[k])}</th>' for k in ("dg_rank", "dg_dungeon", "dg_levels", "dg_bosses", "dg_value", "dg_top"))
    return f'<div class="table-wrap"><table class="houses live-dungeons"><thead><tr>{head}</tr></thead><tbody>{rows}</tbody></table></div>'


def dungeons_page(doc, house):
    m = MARKET
    label = m.label(house)
    key = guide_key(DUNGEONS_KEY, doc, house)
    p = Page("en", key, MT["dg_title"].format(house=label), MT["dg_description"].format(house=label),
             crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["dg_h1"].format(house=label), key)], nav="prices/", og_name="en-prices.png",
             lastmod=(doc.get("updated") or m.today)[:10])
    few = [d for d in doc["dungeons"] if not d.get("bosses")]
    few_html = ", ".join(f'<a href="{p.href("en", DUNGEONS_KEY + dungeon_slug(d) + "/")}">{esc(d["name"])}</a>' for d in few)
    raids = dungeons_table(p, doc, house, True)
    mw = _int0(doc.get("min_windows"))
    p.body = f"""{guide_hero(p, MT['dg_h1'].format(house=label), MT['dg_lead'], doc, DUNGEONS_KEY, house)}
<section class="section tight"><div class="wrap">
  {dungeon_gallery(p, doc, house)}
  <p class="note live-warn">{esc(MT['dg_expected'])}</p>
  {dungeons_table(p, doc, house, False)}
  {f'<h2 class="lists-title">{esc(MT["dg_raids"])}</h2>' + raids if raids else ''}
  {f'<h2 class="lists-title">{esc(MT["dg_too_few"])}</h2><p>{few_html}</p><p class="hint">{esc(MT["dg_too_few_sub"].format(n=mw))}</p>' if few else ''}
  <p class="table-note">{esc(MT['dg_rules'].format(n=mw))}</p>
  {world_note(doc)}{attribution()}
</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>"""
    md = [f"# {MT['dg_h1'].format(house=label)}", MT["dg_lead"], guide_updated(doc), MT["dg_expected"]]
    for d in sorted(doc["dungeons"], key=lambda d: -_int0((d["houses"].get(house) or {}).get("value"))):
        c = d["houses"].get(house)
        if d.get("bosses") and c:
            md.append(f"- [{d['name']}]({url('en', DUNGEONS_KEY + dungeon_slug(d) + '/')}){' (raid)' if d.get('raid') else ''}: {money_text(_int0(c.get('value')))} a clear")
    md.append(MT["dg_rules"].format(n=mw))
    p.md = "\n\n".join(md)
    return p


def dungeon_page(doc, d):
    m = MARKET
    house = guide_default(doc)
    label = m.label(house)
    slug = dungeon_slug(d)
    key = DUNGEONS_KEY + slug + "/"
    c = d["houses"].get(house) or {}
    value = money_text(_int0(c.get("value")))
    p = Page("en", key, MT["dg_page_title"].format(dungeon=d["name"]), MT["dg_page_description"].format(dungeon=d["name"], value=value, house=label),
             crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["dg_all"], DUNGEONS_KEY), (d["name"], key)], nav="prices/", og_name="en-prices.png",
             lastmod=(doc.get("updated") or m.today)[:10])
    lore = DUNGEON_LORE.get(_int0(d.get("map")), "")
    levels = level_range(d.get("levels"))
    house_rows = "".join(
        f'<tr{" class=\"current\"" if h == house else ""}><th scope="row"><a href="{p.href("en", guide_key(DUNGEONS_KEY, doc, h))}">{esc(m.label(h))}</a></th>'
        f'<td><b>{money(_int0((d["houses"].get(h) or {}).get("value")))}</b></td>'
        f'<td>{name_ref(p, ((d["houses"].get(h) or {}).get("top") or [[0]])[0][0]) if (d["houses"].get(h) or {}).get("top") else "—"}</td></tr>'
        for h in doc["houses"] if d["houses"].get(h)) if d.get("bosses") else ""
    items = []
    for t_ in c.get("top") or []:
        if not isinstance(t_, list) or len(t_) < 4:
            continue
        item, units, each, auction = _int0(t_[0]), float(t_[1]) if isinstance(t_[1], (int, float)) else 0.0, _int0(t_[2]), _int0(t_[3])
        items.append(f'<tr><th scope="row">{name_ref(p, item)}</th><td>{units:.2f}</td><td>{money(each)}{"" if auction else f" <span class=\"dim\">({esc(MT["dg_at_merchant"])})</span>"}</td>'
                     f'<td>{money(round(units * each))}</td></tr>')
    bosses = "".join(f'<li>{esc(b[1])}<span class="val">{esc(MT["dg_windows"].format(n=f"{_int0(b[2]):,}"))}</span></li>'
                     for b in d.get("bosses") or [] if isinstance(b, list) and len(b) >= 3)
    bosses += "".join(f'<li class="dim">{esc(b[1])}<span class="val">{esc(MT["dg_not_counted"].format(n=f"{_int0(b[2]):,}"))}</span></li>'
                      for b in d.get("too_few") or [] if isinstance(b, list) and len(b) >= 3)
    mw = _int0(doc.get("min_windows"))
    unpriced = _int0(c.get("unpriced"))
    art = dungeon_art(d)
    banner = f'<figure class="dg-banner">{art_img(art, "dg-banner-img", 800, 400)}<span class="dg-shade"></span></figure>' if art else ""
    p.body = f"""<section class="page-hero prices-hero{" with-art" if art else ""}">{banner}<div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT["dg_raid"] if d.get("raid") else MT["dg_dungeon"])}{f" · {esc(MT['dg_levels'])} {levels}" if levels else ""}</p>
  <h1>{esc(MT['dg_page_h1'].format(dungeon=d['name']))}</h1><p class="lead">{esc(lore)} {esc(MT['dg_page_lead'])}</p>
  <p class="updated">{esc(guide_updated(doc))} {esc(MT['live_moves'])}</p>
</div></section>
<section class="section tight"><div class="wrap">
  <p class="note live-warn">{esc(MT['dg_expected'])}</p>
  {f'<h2 class="lists-title">{esc(MT["dg_page_houses"])}</h2><div class="table-wrap"><table class="houses"><thead><tr><th scope="col">{esc(MT["dg_house"])}</th><th scope="col">{esc(MT["dg_value"])}</th><th scope="col">{esc(MT["dg_top"])}</th></tr></thead><tbody>{house_rows}</tbody></table></div>' if house_rows else f'<p>{esc(MT["dg_too_few_sub"].format(n=mw))}</p>'}
  {f'<h2 class="lists-title">{esc(MT["dg_page_items"].format(house=label))}</h2><div class="table-wrap"><table class="houses"><thead><tr><th scope="col">{esc(MT["lv_item"])}</th><th scope="col">{esc(MT["dg_units"])}</th><th scope="col">{esc(MT["dg_unit_value"])}</th><th scope="col">{esc(MT["dg_item_value"])}</th></tr></thead><tbody>{"".join(items)}</tbody></table></div>' if items else ''}
  {f'<p class="hint">{esc(MT["dg_unpriced"].format(n=unpriced))}</p>' if unpriced else ''}
  <h2 class="lists-title">{esc(MT['dg_bosses_title'])}</h2><ul class="related">{bosses}</ul>
  <p class="table-note">{esc(MT['dg_rules'].format(n=mw))}</p>
  <p><a href="{p.href('en', DUNGEONS_KEY)}">{esc(MT['dg_all'])}</a></p>
  {world_note(doc)}{attribution()}
</div></section>"""
    md = [f"# {MT['dg_page_h1'].format(dungeon=d['name'])}", lore, guide_updated(doc), MT["dg_expected"]]
    md += [f"- {m.label(h)}: {money_text(_int0((d['houses'].get(h) or {}).get('value')))} a clear" for h in doc["houses"] if d.get("bosses") and d["houses"].get(h)]
    md.append(MT["dg_rules"].format(n=mw))
    p.md = "\n\n".join(x for x in md if x)
    return p


def dungeons_prepare():
    """Checks dungeons.json's entries (names, slugs, houses)."""
    doc = guide_doc("dungeons")
    if not doc or not isinstance(doc.get("dungeons"), list):
        return
    kept, seen = [], set()
    for d in doc["dungeons"]:
        if not isinstance(d, dict) or not isinstance(d.get("name"), str) or not isinstance(d.get("houses"), dict):
            continue
        d["name"] = market.clean_text(d["name"], 60)
        slug = dungeon_slug(d)
        if not slug or slug in seen or KEY_HOUSE_RE.match(slug):
            continue
        seen.add(slug)
        d["houses"] = {h: c for h, c in d["houses"].items() if h in doc["houses"] and isinstance(c, dict)}
        d["bosses"] = [b for b in d.get("bosses") or [] if isinstance(b, list) and len(b) >= 3 and isinstance(b[1], str)]
        d["too_few"] = [b for b in d.get("too_few") or [] if isinstance(b, list) and len(b) >= 3 and isinstance(b[1], str)]
        kept.append(d)
    doc["dungeons"] = kept


def dungeon_pages():
    doc = guide_doc("dungeons")
    if not doc or not doc.get("dungeons"):
        return []
    return [dungeons_page(doc, h) for h in doc["houses"]] + [dungeon_page(doc, d) for d in doc["dungeons"]]


KEY_HOUSE_RE = re.compile(r"^(us|eu|kr|tw)-")


# ---- farming

def farming_band(p, kind, band, spots, levels):
    rows = []
    for s in spots:
        if not isinstance(s, dict):
            continue
        level = (level_range(s.get("levels")) or "—") if levels else str(_int0(s.get("skill")))
        top = "<br>".join(name_ref(p, t_[0]) for t_ in s.get("top") or [] if isinstance(t_, list) and t_)
        cap = _int0(s.get("cap"))
        value = money(_int0(s.get("value"))) + (f'<br><span class="dim">{esc(MT["fm_cap"].format(n=f"{cap:,}"))}</span>' if cap else "")
        if s.get("rough"):
            value += f' <span class="dim">({esc(MT["fm_rough"])})</span>'
        rows.append(f'<tr><th scope="row">{esc(s.get("name") or "")}</th><td>{esc(s.get("zone") or "")}</td><td>{level}</td><td>{value}</td>'
                    f'<td>{top or "—"}</td><td>{_int0(s.get("windows")):,}</td></tr>')
    head = "".join(f'<th scope="col">{esc(MT[k])}</th>' for k in ("fm_place", "fm_zone", "fm_lv" if levels else "fm_skill", "fm_kill" if levels else "fm_node", "fm_loot", "fm_windows"))
    body = "".join(rows) if rows else f'<tr><td colspan="6" class="none">{esc(MT["fm_none"])}</td></tr>'
    return f'<div class="table-wrap"><table class="houses live-farm"><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table></div>'


def farming_page(doc, house):
    m = MARKET
    label = m.label(house)
    key = guide_key(FARMING_KEY, doc, house)
    p = Page("en", key, MT["fm_title"].format(house=label), MT["fm_description"].format(house=label),
             crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["fm_h1"].format(house=label), key)], nav="prices/", og_name="en-prices.png",
             lastmod=(doc.get("updated") or m.today)[:10])
    bands = (doc.get("houses_bands") or {}).get(house) or {}
    sections, jumps, md = [], [], [f"# {MT['fm_h1'].format(house=label)}", MT["fm_lead"], guide_updated(doc)]
    groups = [("combat", MT["fm_combat"], doc.get("level_bands") or [], True),
              ("herbalism", MT["fm_herbalism"], doc.get("skill_bands") or [], False),
              ("mining", MT["fm_mining"], doc.get("skill_bands") or [], False)]
    for kind, title, ranges, levels in groups:
        parts = []
        for r in ranges:
            if not isinstance(r, list) or len(r) != 2:
                continue
            a, b = _int0(r[0]), _int0(r[1])
            band = f"{kind}-{a}-{b}"
            spots = bands.get(band) if isinstance(bands.get(band), list) else []
            if not spots and kind != "combat":
                continue
            name = MT["fm_levels_band" if levels else "fm_skill_band"].format(a=a, b=b)
            jumps.append(f'<a class="hchip" href="#{band}">{esc(MT[f"fm_{kind}"].split(" ")[0])} {a}–{b}</a>')
            parts.append(f'<h3 id="{band}">{esc(name)}</h3>{farming_band(p, kind, band, spots, levels)}')
            md.append(f"## {title}: {name}")
            md += [f"- {s.get('name')} ({s.get('zone')}): {money_text(_int0(s.get('value')))}" for s in spots if isinstance(s, dict)]
        if parts:
            sections.append(f'<h2 class="lists-title">{esc(title)}</h2>' + "".join(parts))
    mw = _int0(doc.get("min_windows"))
    p.body = f"""{guide_hero(p, MT['fm_h1'].format(house=label), MT['fm_lead'], doc, FARMING_KEY, house)}
<section class="section tight"><div class="wrap">
  <nav class="hchips jumps" aria-label="{esc(MT['fm_jump'])}">{"".join(jumps)}</nav>
  {"".join(sections)}
  <p class="table-note">{esc(MT['fm_rules'].format(n=mw))} {esc(MT['fm_pace'])} <a href="{p.href('en', 'addon/')}">{esc(T['en']['nav_addon'])}</a></p>
  {world_note(doc)}{attribution()}
</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>"""
    md.append(MT["fm_rules"].format(n=mw))
    p.md = "\n\n".join(md)
    return p


def farming_pages():
    doc = guide_doc("farming")
    if not doc or not isinstance(doc.get("houses_bands"), dict):
        return []
    return [farming_page(doc, h) for h in doc["houses"] if isinstance(doc["houses_bands"].get(h), dict)]


def live_hubs():
    """The guides' main pages that exist: [(title, key, sub)]."""
    out = []
    if LEVELING_PAGES:
        out.append((MT["lv_hub_h1"], LEVELING_HUB, MT["lv_hub_lead"]))
    d = guide_doc("dungeons")
    if d and isinstance(d.get("dungeons"), list) and d["dungeons"]:
        out.append((MT["dg_h1"].format(house=MARKET.label(guide_default(d))), DUNGEONS_KEY, MT["dg_lead"]))
    f = guide_doc("farming")
    if f and isinstance(f.get("houses_bands"), dict) and any(isinstance(f["houses_bands"].get(h), dict) for h in f["houses"]):
        out.append((MT["fm_h1"].format(house=MARKET.label(guide_default(f))), FARMING_KEY, MT["fm_lead"]))
    return out


# ------------------------------------------------------------ daily reports

REPORT_CARDS = (("risers", "report_risers", "report_moves_sub"), ("fallers", "report_fallers", "report_moves_sub"), ("listed", "report_listed", "report_listed_sub"))
REPORT_EXTREME_CARDS = (("highs", "report_highs", "report_extremes_sub"), ("lows", "report_lows", "report_extremes_sub"))


def report_rows(p, kind, rows):
    out = []
    for row in rows:
        if kind in ("risers", "fallers"):
            i, _before, now, ch = row
            val = f'<b class="{"up" if ch > 0 else "down"}">{market.pct_text(ch)}</b> <span class="vs">·</span> {money(now)}'
        elif kind == "listed":
            i, qty, now = row
            val = f'{qty:,} {esc(MT["report_units"])} <span class="vs">·</span> {money(now)}'
        else:
            i, now, ref = row
            val = f'{money(now)} <span class="vs">{esc(MT["report_vs"])} {money(ref)}</span>'
        out.append(f'<li>{item_link(p, i)}<span class="val">{val}</span></li>')
    return "".join(out)


def report_md_rows(kind, rows):
    out = []
    for row in rows:
        name = MARKET.items[row[0]]["name"]
        if kind in ("risers", "fallers"):
            out.append(f"- {name}: {market.pct_text(row[3])} ({money_text(row[1])} → {money_text(row[2])})")
        elif kind == "listed":
            out.append(f"- {name}: {row[1]:,} units, {money_text(row[2])}")
        else:
            out.append(f"- {name}: {money_text(row[1])} ({MT['report_vs']} {money_text(row[2])})")
    return "\n".join(out)


def report_house(p, key, r, open_):
    def card(kind, title, sub):
        rows = r[kind]
        inner = f"<ol>{report_rows(p, kind, rows)}</ol>" if rows else f'<p class="none">{esc(MT["none"])}</p>'
        return f'<article class="plist"><h3>{esc(MT[title])}</h3><p class="hint">{esc(MT[sub])}</p>{inner}</article>'

    cards = "".join(card(*c) for c in REPORT_CARDS)
    extremes = "".join(card(*c) for c in REPORT_EXTREME_CARDS if r[c[0]])
    extremes = f'<div class="plist-grid report-extremes">{extremes}</div>' if extremes else ""
    count = MT["report_items"].format(n=f'{r["count"]:,}', before=f'{r["count_before"]:,}')
    return (f'<details class="report-house" id="{key}"{" open" if open_ else ""}><summary><h2>{esc(MARKET.label(key))}</h2>'
            f'<p>{esc(MARKET.report_sentence(r, key))}</p></summary>'
            f'<p class="list-note">{esc(count)}</p><div class="plist-grid">{cards}</div>{extremes}</details>')


def report_page(d, rep, newer, older):
    """/reports/<day>/: the day `d` against the day before, house by house."""
    m = MARKET
    date = m.days[d]
    key = "reports/" + date + "/"
    shown = day(date, "en")
    featured = m.report_featured(rep)
    lead = " ".join(m.report_sentence(rep[k], k) for k in featured)
    houses = plural(len(rep), "house", "houses")
    r0 = rep[featured[0]]
    moves = [f'{m.items[x[0]]["name"]} {market.pct_text(x[3])}' for x in (r0["risers"][:1] + r0["fallers"][:1])]
    short = (" and ".join(moves) + f" on {m.label(featured[0])}.") if moves else MT["report_none_moved"]
    p = Page("en", key, MT["report_title"].format(date=shown), MT["report_description"].format(date=shown, lead=short, houses=houses),
             crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["reports_archive"], "reports/"), (shown, key)], nav="prices/",
             og_type="article", og_name="en-prices.png", lastmod=market._next_day(date))
    p.ld = [{
        "@type": "Article", "@id": url("en", key) + "#article", "headline": MT["report_h1"].format(date=shown), "description": p.description,
        "inLanguage": "en", "datePublished": market._next_day(date), "dateModified": market._next_day(date),
        "mainEntityOfPage": {"@id": url("en", key) + "#webpage"}, "image": og_image(p),
        "author": {"@id": SITE + "#organization"}, "publisher": {"@id": SITE + "#organization"},
        "about": "World of Warcraft: Forever auction house prices",
    }]
    compared = MT["report_compared"].format(date=shown, before=day(m.days[d - 1], "en"), units=market.REPORT_MIN_UNITS, floor=money_text(market.REPORT_FLOOR))
    order = featured + [k for k in rep if k not in featured]
    sections = "".join(report_house(p, k, rep[k], k in featured) for k in order)
    nav = []
    if older is not None:
        nav.append(f'<a class="btn" href="{p.href("en", "reports/" + m.days[older] + "/")}" rel="prev">← {esc(MT["report_prev"])}: {esc(day(m.days[older], "en"))}</a>')
    nav.append(f'<a class="btn" href="{p.href("en", "reports/")}">{esc(MT["report_all"])}</a>')
    if newer is not None:
        nav.append(f'<a class="btn" href="{p.href("en", "reports/" + m.days[newer] + "/")}" rel="next">{esc(MT["report_next"])}: {esc(day(m.days[newer], "en"))} →</a>')
    p.body = f"""<section class="page-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['reports_kicker'])}</p>
  <h1>{esc(MT['report_h1'].format(date=shown))}</h1><p class="lead">{esc(lead)}</p><p class="updated report-compared">{esc(compared)}</p>
</div></section>
<section class="section tight"><div class="wrap report">{sections}{attribution()}
  <div class="ctas report-nav">{"".join(nav)}</div>
</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>"""
    md = [f"# {MT['report_h1'].format(date=shown)}", lead, compared]
    for k in order:
        r = rep[k]
        count = MT["report_items"].format(n=f'{r["count"]:,}', before=f'{r["count_before"]:,}')
        md.append(f"## {m.label(k)}\n\n{m.report_sentence(r, k)} {count}")
        for kind, title, _sub in REPORT_CARDS + REPORT_EXTREME_CARDS:
            if r[kind]:
                md.append(f"### {MT[title]}\n\n{report_md_rows(kind, r[kind])}")
    md.append(MT["attribution"])
    p.md = "\n\n".join(md)
    return p


def report_pages():
    """/reports/ and one page a report day (newest first, at most 90)."""
    m = MARKET
    days = m.report_days()
    reps = m.reports(days)
    key = "reports/"
    p = Page("en", key, MT["reports_title"], MT["reports_description"], crumbs=[(T["en"]["nav_prices"], "prices/"), (MT["reports_archive"], key)],
             nav="prices/", og_name="en-prices.png", lastmod=market._next_day(m.days[days[0]]) if days else (m.updated or "")[:10])
    pages = []
    rows, md_rows = [], []
    for n, d in enumerate(days):
        rep = reps[d]
        if not rep:
            continue
        newer = days[n - 1] if n > 0 else None
        older = days[n + 1] if n + 1 < len(days) else None
        page = report_page(d, rep, newer, older)
        pages.append(page)
        lead = " ".join(m.report_sentence(rep[k], k) for k in m.report_featured(rep))
        rows.append(f'<li><a href="{p.href("en", page.key)}"><strong>{esc(day(m.days[d], "en"))}</strong></a><p>{esc(lead)}</p></li>')
        md_rows.append(f"- [{day(m.days[d], 'en')}]({url('en', page.key)}): {lead}")
    if rows:
        p.ld = [{"@type": "ItemList", "itemListElement": [{"@type": "ListItem", "position": i + 1, "url": url("en", x.key), "name": x.title} for i, x in enumerate(pages)]}]
        body = f'<h2 class="lists-title">{esc(MT["reports_archive"])}</h2><ol class="report-list">{"".join(rows)}</ol>'
    else:
        first, published = m.first_report()
        none = MT["reports_none"].format(day=day(first, "en"), published=day(published, "en"), start=day(m.days[0], "en"))
        body = f'<p class="list-note">{esc(none)}</p>'
        md_rows = [none]
    p.body = f"""<section class="page-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT['reports_kicker'])}</p>
  <h1>{esc(MT['reports_h1'])}</h1><p class="lead">{esc(MT['reports_lead'])}</p>
</div></section>
<section class="section tight"><div class="wrap">{body}{attribution()}</div></section>
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>"""
    p.md = "\n\n".join([f"# {MT['reports_h1']}", MT["reports_lead"], "\n".join(md_rows), MT["attribution"]])
    return p, pages


def reports_band(p):
    """The price hub's pointer to the latest daily report."""
    m = MARKET
    days = m.report_days()
    if days:
        text = MT["reports_hub"].format(day=day(m.days[days[0]], "en"))
        link = ctas(("primary", p.href("en", "reports/" + m.days[days[0]] + "/"), MT["reports_read"]), ("", p.href("en", "reports/"), MT["report_all"]))
    else:
        text = MT["reports_hub_none"].format(published=day(m.first_report()[1], "en"))
        link = ctas(("", p.href("en", "reports/"), MT["reports_h1"]))
    return (f'<section class="section tight"><div class="wrap narrow"><aside class="callout"><h2>{esc(MT["reports_h1"])}</h2>'
            f'<p>{esc(text)}</p>{link}</aside></div></section>')


def letter_of(name):
    c = name[:1].upper()
    return c if "A" <= c <= "Z" else "0"


def letter_key(letter):
    return "0-9" if letter == "0" else letter.lower()


def letter_pages():
    m = MARKET
    groups = {}
    for i in m.published:
        groups.setdefault(letter_of(m.items[i]["name"]), []).append(i)
    pages = []
    for letter, ids in sorted(groups.items()):
        key = "prices/" + letter_key(letter) + "/"
        shown = "0–9" if letter == "0" else letter
        title = MT["letter_title_other"] if letter == "0" else MT["letter_title"].format(letter=letter)
        desc = (MT["letter_description_other"] if letter == "0" else MT["letter_description"]).format(letter=letter, house=m.label(m.default))
        p = Page("en", key, title, desc, crumbs=[(T["en"]["nav_prices"], "prices/"), (shown, key)], nav="prices/", twin=False,
                 og_name="en-prices.png", lastmod=(m.updated or "")[:10])
        rows = []
        for i in sorted(ids, key=lambda i: (m.items[i]["name"].lower(), i)):
            s = m.stats(m.default, i)
            price = money(s["market"]) if s and s["now"] else "—"
            rows.append(f'<li>{item_link(p, i)}<span class="val">{price}</span></li>')
        p.body = (f'<section class="page-hero"><div class="wrap">{breadcrumbs(p)}<p class="kicker">{esc(MT["hub_kicker"])}</p><h1>{esc(MT["letter_h1"].format(letter=shown))}</h1>'
                  f'<p class="lead">{esc(desc)}</p></div></section>'
                  f'<section class="section tight"><div class="wrap"><ol class="az-list">{"".join(rows)}</ol>{attribution()}</div></section>')
        pages.append(p)
    return pages


def b36(n):
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    out = ""
    while True:
        n, r = divmod(n, 36)
        out = digits[r] + out
        if not n:
            return out


def pack_series(points):
    """A chart's points as "<first day>|<value>,<value>,,<value>": base 36,
    one a day from the first, empty for a day without listings (market.js
    unpacks it); about half the size of [[day, value], …]."""
    if not points:
        return ""
    by_day = dict(points)
    first, last = points[0][0], points[-1][0]
    return b36(first) + "|" + ",".join(b36(by_day[d]) if d in by_day else "" for d in range(first, last + 1))


def item_payload(item, days, lv=None):
    """What market.js needs to show an item at another house; `days`: how
    many days of the other houses' charts (0: none, the page grows too big)."""
    m = MARKET
    rows, series, spread = {}, {}, {}
    first = max(0, m.last - 89)
    for h in m.houses:
        s = m.stats(h["key"], item)
        if not s:
            continue
        # Sales a day as the pages say them: the table's cell, then (last)
        # the line under the item's name (market.js).
        words = s["words"] or (None, None, None)
        rows[h["key"]] = [s["market"], s["low"], s["qty"], s["auctions"], words[0], s["median"], s["change7"], 1 if s["now"] else 0, s["seen"], words[2]]
        pts = m.series(h["key"], item, days if h["key"] != m.default else 90)
        if pts:
            series[h["key"]] = pack_series(pts)
        sp = m.spread(h["key"], item)
        if sp:
            spread[h["key"]] = [sp[0], sp[1], sp[2]]
    data = {"v": m.items[item]["vendor"] or 0, "d0": m.days[0], "last": m.last, "first": first, "rows": rows, "series": series, "spread": spread}
    craft = craft_payload(item, lv) if lv and lv["live"] else None
    if craft:
        data["craft"] = craft
        data["ct"] = {"value": esc(MT["make_value"]), "profit": MT["make_profit"], "loss": MT["make_loss"], "unpriced": MT["make_unpriced"],
                      "one": MT["make_units_one"], "many": MT["make_units_many"]}
    return json.dumps(data, separators=(",", ":")).replace("</", "<\\/")


def item_page(item):
    m = MARKET
    meta = m.items[item]
    slug = m.slugs[item]
    key = "items/" + slug + "/"
    name = meta["name"] + (f" (#{item})" if m.collides(item) else "")
    houses = [h for h in m.houses if m.stats(h["key"], item)]
    d = m.stats(m.default, item)
    days = len(m.days)
    houses_text = plural(len(houses), "house", "houses")
    history_text = plural(days, "day", "days")
    entry = m.registry.get(item) or {}
    gone = m.gone_since(item)
    if d and d["now"]:
        desc = MT["item_description"].format(name=name, price=money_text(d["market"]), house=m.label(m.default), houses=houses_text, history=history_text)
    elif gone and entry.get("last"):
        last = entry["last"]
        desc = MT["item_description_retired"].format(name=name, date=day(gone, "en"), price=money_text(last["market"]),
                                                     house=m.label(last["house"]) if last["house"] in m.house else last["house"])
    else:
        desc = MT["item_description_gone"].format(name=name, houses=houses_text, history=history_text)
    desc += relation_fact(item)
    p = Page("en", key, MT["item_title"].format(name=name), desc, crumbs=[(T["en"]["nav_prices"], "prices/"), (meta["name"], key)],
             nav="prices/", twin=False, og_name="en-prices.png", lastmod=m.lastmod(item))
    if not houses:
        return retired_page(p, item, entry)
    kicker = MT["item_kicker"].format(cls=meta["class"] or "Item", sub=meta["subclass"] or QUALITY_NAMES[meta["quality"]]) if meta["class"] else QUALITY_NAMES[meta["quality"]]
    vendor = f'<p class="vendor-line">{esc(MT["vendor_price"])}: {money(meta["vendor"])}</p>' if meta["vendor"] else ""
    # A hotfix moved its price level lately: its median and its week count
    # only the days since (market.Market.level_note).
    lvl = m.level_note(item)
    level = (f'<p class="level-note">{esc(lvl[0])}' + (f' <a href="{esc(lvl[1])}">{esc(MT["level_source"])}</a>' if lvl[1] else "") + "</p>") if lvl else ""
    rows = []
    for h in houses:
        s = m.stats(h["key"], item)
        ch = "—" if s["change7"] is None else f'<span class="{"up" if s["change7"] >= 0 else "down"}">{pct(s["change7"])}</span>'
        cur = ' class="current" aria-current="true"' if h["key"] == m.default else ""
        head = f'<tr data-house="{h["key"]}"{cur}><th scope="row">{house_link(p, h["key"])}</th>'
        if s["now"]:
            sales = esc(s["words"][0]) if s["words"] else "—"
            rows.append(f'{head}<td>{money(s["market"])}</td><td>{money(s["low"])}</td><td>{s["qty"]:,}</td><td>{sales}</td><td>{ch}</td></tr>')
        else:
            rows.append(f'{head}<td colspan="2">{last_html(s)}</td><td>—</td><td>—</td><td>—</td></tr>')
    sp = m.spread(m.default, item)
    related = m.related(item)
    related_html = (f'<section class="section tight"><div class="wrap">{section_head(MT["related_title"])}<ul class="related">'
                    + "".join(f'<li>{item_link(p, i)}<span class="val">{money(m.stats(m.default, i)["market"]) if (m.stats(m.default, i) or {}).get("now") else "—"}</span></li>' for i in related)
                    + "</ul></div></section>") if related else ""
    chart_days = min(90, days)
    chart_title = MT["chart_title_one"] if chart_days == 1 else MT["chart_title"].format(days=chart_days)
    body_head = f"""<section class="page-hero item-hero"><div class="wrap">{breadcrumbs(p)}
  <p class="kicker">{esc(kicker)}</p>
  <h1 class="q{meta['quality']}">{icon_img(item, 48)}{esc(meta['name'])}</h1>
  <p class="lead" id="ip-summary">{esc(summary(item, m.default))}</p>{level}{vendor}{f'<p class="gone-note">{esc(MT["gone_note"].format(date=day(gone, "en")))}</p>' if gone else ""}
  <div class="house-line">{updated_html()}{picker_html()}</div>
</div></section>
<section class="section tight"><div class="wrap item-grid">
  __CHART_CARD__
  <div class="card glance-card"><h2>{esc(MT['glance_title'])} <span data-house-label>{esc(m.label(m.default))}</span></h2><dl class="glance" id="glance">{glance(item, m.default)}</dl>
    <h3>{esc(MT['vendor_title'])}</h3><p id="ip-verdict">{verdict(item, m.default)}</p>
    <p id="ip-spread" class="spread"{"" if sp else " hidden"}>{spread_text(sp) if sp else ""}</p></div>
</div></section>
<section class="section tight"><div class="wrap">{section_head(MT['table_title'])}
  <div class="table-wrap"><table class="houses"><caption class="sr">{esc(MT['table_caption'].format(name=meta['name']))}</caption>
  <thead><tr><th scope="col">{esc(MT['col_house'])}</th><th scope="col">{esc(MT['col_market'])}</th><th scope="col">{esc(MT['col_low'])}</th><th scope="col">{esc(MT['col_qty'])}</th><th scope="col"><abbr title="{esc(MT['sales_tip'])}">{esc(MT['col_sales'])}</abbr></th><th scope="col">{esc(MT['col_change'])}</th></tr></thead>
  <tbody>{"".join(rows)}</tbody></table></div><p class="table-note">{esc(MT['sales_note'])}</p>{attribution()}
</div></section>
"""
    body_tail = f"""{related_html}
<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>
"""
    # The chart card: the line over time once the default house has two
    # days of prices, else the bars of every house now; with the line, the
    # bars come under it only while the page keeps its budget.
    pts = m.series(m.default, item)
    bars_mode = len(pts) < 2
    bars = bars_svg(item, m.default)

    def chart_card(with_bars):
        note = ""
        if bars_mode and len(m.days) < 2:
            first = datetime.date.fromisoformat(m.days[0])
            note = f'<p class="bars-note">{esc(MT["bars_note"].format(date=short_day((first + datetime.timedelta(days=1)).isoformat())))}</p>'
        block = (f'<div class="bars-block" id="ip-bars"><h3 class="bars-head">{esc(MT["bars_title"])}</h3>{bars}{note}</div>'
                 if bars and with_bars else "")
        time_chart = "" if bars_mode and block else chart_svg(pts, m.last, max(0, m.last - 89), m.days[0])
        return (f'<div class="card chart-card{" bars-mode" if bars_mode and block else ""}"><h2><span class="ct-time">{esc(chart_title)} '
                f'<span data-house-label>{esc(m.label(m.default))}</span></span><span class="ct-bars">{esc(MT["bars_title"])}</span></h2>'
                f'<div id="ip-chart">{time_chart}</div>{block}</div>')

    # The bars replace an empty chart before any other part gives way; under
    # a line they come only with everything else whole.
    plain = [(False, lv, w) for lv in RELATION_LEVELS for w in (90, 60, 30, 14, 0)]
    attempts = ([(True, lv, w) for lv in RELATION_LEVELS for w in (90, 0)] if bars_mode else [(True, RELATION_LEVELS[0], 90)]) + plain
    for with_bars, lv, window in attempts:
        links = f"{craft_block(p, item, lv)}{used_block(p, item, lv)}{get_block(p, item, lv)}\n" if lv else ""
        payload = item_payload(item, window, lv)
        p.body = (body_head.replace("__CHART_CARD__", chart_card(with_bars)) + links + body_tail
                  + f'<script type="application/json" id="item-data">{payload}</script>\n' + market_cfg(p, "item"))
        if len(render(p).encode("utf-8")) <= ITEM_PAGE_BUDGET:
            return p
    return p


def retired_page(p, item, entry):
    """An item with a page that has not been on sale at any house for longer
    than the history: the day it was last on sale and the last price seen,
    from the registry. Same address, title and canonical as before."""
    m = MARKET
    meta = m.items[item]
    gone = entry.get("last_seen") or m.today
    last = entry.get("last")
    kicker = MT["item_kicker"].format(cls=meta["class"], sub=meta["subclass"] or QUALITY_NAMES[meta["quality"]]) if meta["class"] else QUALITY_NAMES[meta["quality"]]
    if last:
        house = house_link(p, last["house"]) if last["house"] in m.house else esc(last["house"])
        house_text = m.label(last["house"]) if last["house"] in m.house else last["house"]
        lead = MT["retired_lead"].format(date=day(gone, "en"), price=money_text(last["market"]), house=house_text, when=day(last["date"], "en"))
        cells = [(MT["market"], money(last["market"])), (MT["lowest"], money(last["min"])), (MT["retired_house"], house), (MT["retired_date"], esc(short_day(last["date"])))]
        card = (f'<div class="card glance-card retired-card"><h2>{esc(MT["retired_card"])}</h2><dl class="glance">'
                + "".join(f"<div><dt>{esc(a)}</dt><dd>{b}</dd></div>" for a, b in cells) + "</dl></div>")
    else:
        lead, card = MT["gone_note"].format(date=day(gone, "en")), ""
    vendor = f'<p class="vendor-line">{esc(MT["vendor_price"])}: {money(meta["vendor"])}</p>' if meta["vendor"] else ""
    head = f"""<section class="page-hero item-hero"><div class="wrap">{breadcrumbs(p)}
  <p class="kicker">{esc(kicker)}</p>
  <h1 class="q{meta['quality']}">{icon_img(item, 48)}{esc(meta['name'])}</h1>
  <p class="lead gone-lead">{esc(lead)}</p>{vendor}
  {updated_html()}
</div></section>
<section class="section tight"><div class="wrap">{card}<p class="table-note">{esc(MT["retired_note"].format(name=meta["name"]))}</p>{attribution()}</div></section>
"""
    # The script only for the collection's age (no house to choose here).
    tail = f'<section class="section tight"><div class="wrap narrow">{market_cta(p)}</div></section>\n{market_cfg(p, "retired")}\n'
    for lv in RELATION_LEVELS:
        p.body = head + (f"{craft_block(p, item, lv)}{used_block(p, item, lv)}{get_block(p, item, lv)}\n" if lv else "") + tail
        if len(render(p).encode("utf-8")) <= ITEM_PAGE_BUDGET:
            break
    return p


def market_files():
    """/prices/search.json (the search's index), /prices/data.json (the
    hub's lists for every house), /prices/slugs.json (the slug registry)
    and /prices/scorecard.json (the bargain scorecard's numbers)."""
    m = MARKET
    names = {}
    lists = {}
    for h in m.houses:
        ls = m.lists(h["key"])
        lists[h["key"]] = {k: [[i, a, b] for i, a, b in v] for k, v in ls.items()}
        for rows in ls.values():
            for i, _a, _b in rows:
                names[i] = [m.items[i]["name"], m.slugs[i], m.items[i]["quality"], m.items[i].get("icon") or ""]
        b = m.best_flip(h["key"])
        if b:
            lists[h["key"]]["best"] = list(b)
            names[b[0]] = [m.items[b[0]]["name"], m.slugs[b[0]], m.items[b[0]]["quality"], m.items[b[0]].get("icon") or ""]
    write("prices/search.json", json.dumps(m.search_index(), ensure_ascii=False, separators=(",", ":")))
    write("prices/data.json", json.dumps({"updated": m.updated, "names": names, "lists": lists}, ensure_ascii=False, separators=(",", ":")))
    # The items' names in Italian, German, French and Spanish, in the market
    # data index's format: the desktop app reads them once a day for its
    # item names and search (capital_sources::marketdata::PUBLISHED_INDEX).
    # The release that holds the index is a draft, which nobody else can
    # download.
    langs = ("name_it", "name_de", "name_fr", "name_es")
    named = {str(i): {"name": it["name"], **{k: it[k] for k in langs if it.get(k) and it[k] != it["name"]}} for i, it in sorted(m.items.items()) if any(it.get(k) and it[k] != it["name"] for k in langs)}
    write("prices/names.json", json.dumps({"version": 1, "updated": m.updated, "houses": [], "items": named}, ensure_ascii=False, separators=(",", ":")))
    # The slug registry as published with these pages: if the release ever
    # loses its copy, the next build takes this one (site.yml).
    write("prices/slugs.json", json.dumps(m.registry_doc(), ensure_ascii=False, separators=(",", ":")))
    # The bargain scorecard's numbers (its page's), the same way.
    if SCORE:
        write("prices/scorecard.json", json.dumps(scorecard.summary_json(SCORE), separators=(",", ":")))


# ------------------------------------------------------------ files for crawlers

def sitemap_index(parts):
    """sitemap.xml: the index of the sitemaps (the pages; the item pages,
    when there are prices)."""
    out = ['<?xml version="1.0" encoding="UTF-8"?>', '<sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">']
    for name, lastmod in parts:
        out.append(f"  <sitemap><loc>{SITE}{name}</loc>" + (f"<lastmod>{lastmod}</lastmod>" if lastmod else "") + "</sitemap>")
    out.append("</sitemapindex>")
    return "\n".join(out) + "\n"


def sitemap(pages):
    """Every page in every language, each with its alternates."""
    out = ['<?xml version="1.0" encoding="UTF-8"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for p in pages:
        if p.noindex:
            continue
        out.append("  <url>")
        out.append(f"    <loc>{url(p.lang, p.key)}</loc>")
        if p.lastmod:
            out.append(f"    <lastmod>{p.lastmod}</lastmod>")
        langs = [lang for lang in LANGS if (lang, p.key) in EXISTS]
        if len(langs) > 1:
            for lang in langs:
                out.append(f'    <xhtml:link rel="alternate" hreflang="{lang}" href="{url(lang, p.key)}"/>')
            if (DEFAULT, p.key) in EXISTS:
                out.append(f'    <xhtml:link rel="alternate" hreflang="x-default" href="{url(DEFAULT, p.key)}"/>')
        out.append("  </url>")
    out.append("</urlset>")
    return "\n".join(out) + "\n"


def robots():
    return f"User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=yes\nAllow: /\n\nSitemap: {SITE}sitemap.xml\n"


FACTS = [
    "Game: World of Warcraft: Forever (the classic-era World of Warcraft that launched in November 2026), client 1.60, interface 16001. Languages: English and Italian.",
    "Platforms: the addon runs in the game on any computer; the app on macOS 14 or later (Apple silicon and Intel) and on Windows 10 and 11.",
    "Price: free. No paid features, no subscription, no account, no ads. The addon's source is visible (all rights reserved), as Blizzard's add-on policy requires.",
    "It does not automate: every purchase, post, cancel and craft is the player's click on the game's own button, as Blizzard's add-on policy requires. By itself it only searches and scans, writes a quantity or a price in the game's boxes, collects the auction house's mail and takes the plan's reagents from the bank. No sniper, no fast buying.",
    "Enchanting services (0.12): an alert when someone in chat asks for an enchant the player can make, the materials and price, a whisper prepared for the player to send, and every service logged without names. It never sends messages or invites anyone.",
    "Data stays on the player's computer. Prices come from the in-game scan, Umbral Market, the Blizzard API with the player's own credentials, or Auctionator's own prices; each house's sales a day are measured by auctionhouse.tk.gg; world data from Efficient Games (CC BY 4.0).",
    "The addon works on its own; the app adds the production plan, sales a day, forecasts, alerts and accounting.",
]


def llms(pages, guides, full):
    """llms.txt (an index with each page's Markdown twin) or llms-full.txt
    (every English page in one file)."""
    t = T["en"]
    rel = release()
    head_lines = [
        "# Azeroth Capital", "",
        "> Azeroth Capital is a free auction house and gold-making tool for World of Warcraft: Forever: an in-game addon that works inside the game's own windows (item tooltips, the profession window, the auction house, the bags, the chat for enchanters) and a desktop app for macOS and Windows that analyses the market and plans what to craft, buy and sell.",
        "",
        f"- Version: {version()}.",
    ] + [f"- {x}" for x in FACTS] + [
        f"- Website: {SITE} (Italian: {url('it')})",
        f"- Download: {url('en', 'download/')} (direct links: macOS app {rel['mac'][0]} ; Windows app {rel['win'][0]} ; addon only {rel['addon'][0]})",
        f"- The addon on CurseForge: {CURSEFORGE}",
        f"- Community (Discord): {DISCORD}; feedback: {url('en', 'feedback/')}",
        f"- Source and releases: {REPO}",
        "",
    ]
    en = [p for p in pages if p.lang == "en" and not p.noindex]
    if full:
        body = []
        for p in en:
            if p.key == "changelog/":
                continue
            body.append(f"---\n\nSource: {url('en', p.key)}\n\n{p.md.strip()}\n")
        return "\n".join(head_lines) + "\n" + "\n".join(body) + f"\n---\n\nChangelog: {url('en', 'changelog/')} (every version: {REPO}/blob/main/CHANGELOG.md)\n"
    main_keys = ["", "addon/", "app/", "enchanting/", "download/", "faq/"]
    by_key = {p.key: p for p in en}
    out = head_lines + ["## Pages (Markdown)", ""]
    for key in main_keys:
        if key in by_key:
            p = by_key[key]
            out.append(f"- [{p.title}]({twin('en', key)}): {p.description}")
    if MARKET and "prices/" in by_key:
        out += ["", "## Prices", "",
                f"- [{MT['hub_h1']}]({twin('en', 'prices/')}): {MT['hub_description']} Each item has an HTML page at {SITE}items/<name>/ "
                f"(market value, lowest price, quantity, sales a day and 7-day change at every house, and up to 90 days of history); "
                f"all items A to Z from {url('en', 'prices/a/')}. An item no longer on sale keeps its page, with the last price seen.",
                f"- Each auction house's page, at {SITE}markets/<house>/ (for example [{MARKET.label(MARKET.default)}]({twin('en', house_page_key(MARKET.default))})): "
                f"its most traded items, risers and fallers, items cheaper than usual and merchant flips.",
                f"- [{MT['arb_h1']}]({twin('en', ARB_KEY)}): {MT['arb_description']}",
                f"- [{MT['reports_h1']}]({twin('en', 'reports/')}): {MT['reports_description']} One page a day at {SITE}reports/<YYYY-MM-DD>/."]
        if SCORE:
            out.append(f"- [{MT['sc_h1']}]({twin('en', SCORE_KEY)}): {MT['sc_description']}")
        out += [f"- [{MT['prof_h1'].format(profession=name)}]({twin('en', k)})" for name, k in sorted(PROFESSION_PAGES.items())]
        hubs = live_hubs()
        if hubs:
            out += ["", "## Live guides", "", MT["live_sub"], ""]
            out += [f"- [{a}]({twin('en', k)}): {b}" for a, k, b in hubs]
            out += [f"- [{MT['lv_h1'].format(profession=MARKET.guides['leveling']['professions'][s]['name'], house=MARKET.label(guide_default(MARKET.guides['leveling'])))}]({twin('en', k)})"
                    for s, k in sorted(LEVELING_PAGES.items())]
    out += ["", "## Guides", ""]
    out += [f"- [{g['title']}]({twin('en', 'guides/' + g['slug'] + '/')}): {g['description']}" for g in guides["en"]]
    out += [
        "", "## Documents", "",
        f"- [README]({RAW}/README.md): overview, features, quick start",
        f"- [Addon guide]({RAW}/docs/ADDON.md): every in-game feature, commands, data format",
        f"- [Getting started]({RAW}/docs/GETTING-STARTED.md): first launch, step by step",
        f"- [Changelog]({RAW}/CHANGELOG.md): what changed in each version",
        "", "## Optional", "",
        f"- [Everything on one page]({SITE}llms-full.txt)",
        f"- [About the project]({twin('en', 'about/')})",
        f"- [Press kit: descriptions, facts, logos and screenshots]({twin('en', 'press/')})",
        f"- [Send feedback]({twin('en', 'feedback/')})",
        f"- [Privacy]({twin('en', 'privacy/')})",
        f"- [Changelog, latest versions]({twin('en', 'changelog/')})",
        f"- [Security notes]({RAW}/docs/SECURITY.md)",
        "",
    ]
    return "\n".join(out)


def headers(pages):
    """Cloudflare Pages' _headers: security headers everywhere, long caching
    for the fonts and the hashed stylesheet, the Markdown and text files'
    types, and no indexing of the pages.dev copies."""
    lines = [
        "/*",
        "  X-Content-Type-Options: nosniff",
        "  Strict-Transport-Security: max-age=31536000; includeSubDomains",
        "  Referrer-Policy: strict-origin-when-cross-origin",
        "  X-Frame-Options: DENY",
        "  Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=(), interest-cohort=()",
        "  Cross-Origin-Opener-Policy: same-origin",
        "/assets/fonts/*",
        "  Cache-Control: public, max-age=31536000, immutable",
        "/assets/build/*",
        "  Cache-Control: public, max-age=31536000, immutable",
        "/api/*",
        "  Cache-Control: no-store",
        "/llms.txt",
        "  Content-Type: text/plain; charset=utf-8",
        "/llms-full.txt",
        "  Content-Type: text/plain; charset=utf-8",
    ]
    if MARKET:
        lines += ["/prices/*.json", "  Cache-Control: public, max-age=600"]
        # The price pages' Markdown twins, one rule a kind (Pages takes 100).
        for folder in ("reports", "markets", "professions"):
            lines += [f"/{folder}/:page/index.html.md", "  Content-Type: text/markdown; charset=utf-8"]
    for p in pages:
        if not p.noindex and p.twin:
            lines += [f"/{DIRS[p.lang]}{p.key}index.html.md", "  Content-Type: text/markdown; charset=utf-8"]
    lines += [
        "https://:project.pages.dev/*",
        "  X-Robots-Tag: noindex",
        "https://:version.:project.pages.dev/*",
        "  X-Robots-Tag: noindex",
    ]
    return "\n".join(lines) + "\n"


def redirects():
    """Cloudflare Pages' _redirects: the old .html addresses. (/index.html
    needs no rule: Pages sends it to / by itself, and flags such a rule as a
    loop.)"""
    lines = []
    for lang in LANGS:
        for old, new in OLD.items():
            if old:
                lines.append(f"/{DIRS[lang]}{old} /{DIRS[lang]}{new} 301")
    if MARKET:
        lines.append("/markets/ /prices/ 301")
        lines.append("/professions/ /prices/ 301")
    return "\n".join(lines) + "\n"


# ------------------------------------------------------------ redirect stubs

def stub(target):
    t = esc(target)
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Azeroth Capital has moved</title>
<link rel="canonical" href="{t}">
<meta http-equiv="refresh" content="0; url={t}">
<script>location.replace({json.dumps(target)} + location.hash);</script>
</head>
<body>
<p>Azeroth Capital has moved to <a href="{t}">{t}</a>.</p>
</body>
</html>
"""


def build_redirects(target, guides):
    """The old site (GitHub Pages): each old address sends to the same page
    on `target`, the new pages' addresses too."""
    target = target.rstrip("/") + "/"
    if os.path.isdir(DIST):
        shutil.rmtree(DIST)
    os.makedirs(DIST)
    keys = ["", "addon/", "app/", "enchanting/", "download/", "guides/", "faq/", "changelog/", "about/", "privacy/"]
    keys += ["guides/" + g["slug"] + "/" for g in guides["en"]]
    written = 0
    for lang in LANGS:
        for old, new in OLD.items():
            path = os.path.join(DIST, DIRS[lang], old or "index.html")
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as f:
                f.write(stub(target + DIRS[lang] + new))
            written += 1
        for key in keys:
            if not key:
                continue
            path = os.path.join(DIST, DIRS[lang], key, "index.html")
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as f:
                f.write(stub(target + DIRS[lang] + key))
            written += 1
    # Any other address: the same path on the new site (a project site's
    # first folder is the repository's name).
    with open(os.path.join(DIST, "404.html"), "w", encoding="utf-8") as f:
        f.write(stub(target).replace(
            f"<script>location.replace({json.dumps(target)} + location.hash);</script>",
            f"<script>var p=location.pathname;if(/github\\.io$/.test(location.hostname))p=p.replace(/^\\/[^/]+\\//,'/');location.replace({json.dumps(target.rstrip('/'))} + p + location.hash);</script>",
        ))
    with open(os.path.join(DIST, "robots.txt"), "w", encoding="utf-8") as f:
        f.write("User-agent: *\nAllow: /\n")
    with open(os.path.join(DIST, "llms.txt"), "w", encoding="utf-8") as f:
        f.write(f"# Azeroth Capital\n\n> This site has moved to {target}\n\n- [llms.txt]({target}llms.txt)\n- [Everything on one page]({target}llms-full.txt)\n")
    open(os.path.join(DIST, ".nojekyll"), "w").close()
    print(f"redirects to {target} built in {DIST} ({written} pages)")


# ------------------------------------------------------------ build

def copy_assets():
    """The assets the pages use (the WebP screenshots, not their JPEG
    sources), and the stylesheet under a name that changes with it."""
    global CSS
    src = os.path.join(HERE, "assets")
    dst = os.path.join(DIST, "assets")
    os.makedirs(os.path.join(dst, "build"))
    shutil.copytree(os.path.join(src, "fonts"), os.path.join(dst, "fonts"))
    for name in sorted(os.listdir(src)):
        if name.endswith((".webp", ".svg")) or name in ("favicon.png", "apple-touch-icon.png", "icon-1024.png", "og.png"):
            shutil.copy2(os.path.join(src, name), os.path.join(dst, name))
    for folder in ("og", "press", "video"):
        if os.path.isdir(os.path.join(src, folder)):
            shutil.copytree(os.path.join(src, folder), os.path.join(dst, folder))
    with open(os.path.join(src, "site.css"), "rb") as f:
        css = f.read()
    # The stylesheet lives one folder down: its fonts are one folder up.
    css = css.replace(b'url("fonts/', b'url("../fonts/')
    CSS = "build/site-" + hashlib.sha256(css).hexdigest()[:12] + ".css"
    with open(os.path.join(dst, CSS), "wb") as f:
        f.write(css)
    global HJS
    with open(os.path.join(src, "motion.js"), "rb") as f:
        js = f.read()
    HJS = "build/motion-" + hashlib.sha256(js).hexdigest()[:12] + ".js"
    with open(os.path.join(dst, HJS), "wb") as f:
        f.write(js)
    global MJS
    if MARKET:
        with open(os.path.join(src, "market.js"), "rb") as f:
            js = f.read()
        MJS = "build/market-" + hashlib.sha256(js).hexdigest()[:12] + ".js"
        with open(os.path.join(dst, MJS), "wb") as f:
            f.write(js)


def write(rel_path, text):
    path = os.path.join(DIST, rel_path)
    os.makedirs(os.path.dirname(path) or DIST, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


# The screenshot beside a page's title on its share image.
# The app's screenshot only beside the app's own page: a share image of the
# addon's pages never shows the app's demo market.
OG_SHOT = {"app/": "production"}
OG_KICKER = {"addon/": "nav_addon", "app/": "nav_app", "enchanting/": "nav_enchanting", "download/": "nav_download", "guides/": "nav_guides",
             "faq/": "nav_faq", "changelog/": "nav_changelog", "about/": "nav_about", "privacy/": "nav_privacy", "feedback/": "nav_feedback", "press/": "nav_press"}


def all_pages(guides):
    versions = changelog()
    chg_date = git_date("CHANGELOG.md")
    pages = []
    for lang in LANGS:
        pages += [home(lang, guides), addon_page(lang, guides), app_page(lang), enchanting_page(lang), download_page(lang),
                  guides_page(lang, guides), faq_page(lang), changelog_page(lang, versions, chg_date), about_page(lang), privacy_page(lang),
                  feedback_page(lang), press_page(lang)]
        pages += [guide_page(lang, g, guides) for g in guides[lang]]
    for p in pages:
        if not p.og_title:
            p.og_title = re.sub(r"<[^>]+>", " ", T[p.lang]["hero_title"]).replace("  ", " ").strip() if p.key == "" else p.title.split(" · ")[0]
        p.og_shot = p.og_shot or OG_SHOT.get(p.key, "")
    return pages


def og_line(text, limit=150):
    """A page's description as one line under its share image's title."""
    first = re.split(r"(?<=[.!?])\s", text.strip(), maxsplit=1)[0]
    if len(first) <= limit:
        return first
    # Cut at the last comma, semicolon or colon that keeps most of it, else
    # at a word.
    cut = max(first.rfind(sep, 0, limit) for sep in (", ", "; ", ": "))
    if cut < limit * 0.6:
        cut = first.rfind(" ", 0, limit - 1)
    return first[:cut].rstrip(",;: ") + "…"


def og_manifest(guides):
    """What site/og.js draws: one image per page and language, and the one
    the price pages share."""
    out = [{"file": "en-prices.png", "lang": "en", "key": "prices/", "title": MT["hub_h1"],
            "sub": "Market value, lowest price and sales a day for every item at every house, refreshed hourly.",
            "kicker": "Live prices", "shot": "", "foot": "Alliance · Horde · Blackwater · US · EU · KR · TW"}]
    for p in all_pages(guides):
        t = T[p.lang]
        kicker = t["nav_guides"] if p.key.startswith("guides/") else (t[OG_KICKER[p.key]] if p.key in OG_KICKER else "World of Warcraft: Forever")
        shot_name = f"shot-{p.og_shot}{'-it' if p.lang == 'it' else ''}-2000.webp" if p.og_shot else ""
        out.append({"file": og_file(p.lang, p.key), "lang": p.lang, "key": p.key, "title": p.og_title, "sub": og_line(p.description, 118 if shot_name else 150),
                    "kicker": kicker, "shot": shot_name,
                    "foot": {"en": "Free · Mac · Windows · in game", "it": "Gratis · Mac · Windows · in gioco"}[p.lang]})
    # The promotional video's poster, in each language: the home page's
    # promise in two lines (its title's <br>) and one line under it.
    for lang in LANGS:
        t = T[lang]
        out.append({"file": f"video/promo-{lang}-poster.webp", "poster": True, "lang": lang, "key": "",
                    "title": [re.sub(r"<[^>]+>", "", x).strip() for x in t["hero_title"].split("<br>")][:2], "sub": t["poster_sub"]})
    return out


def main():
    guides = load_guides()
    if "--og-manifest" in sys.argv:
        print(json.dumps(og_manifest(guides), ensure_ascii=False, indent=1))
        return
    if REDIRECT_TO:
        build_redirects(REDIRECT_TO, guides)
        return
    global MARKET, SCORE, SCORE_DOC
    MARKET = market.load(os.environ.get("MARKET_DATA"), os.environ.get("SLUG_REGISTRY"))
    if MARKET:
        # When each flip was first seen standing still (FLIP_MEMORY, kept on
        # the market-data release between builds).
        MARKET.use_flip_memory(market.read_flip_memory(os.environ.get("FLIP_MEMORY")))
        # And the day's hourly values (the collector's state, optional).
        MARKET.use_flip_samples(market.read_flip_samples(os.path.join(os.environ.get("MARKET_DATA") or "", "state.json.gz")))
        # The bargain scorecard (SCORECARD, kept on the market-data release
        # between builds): followed with this hour's collections, at the
        # data's time. When the record could not be downloaded, the numbers
        # the site published last (SCORECARD_LIVE, /prices/scorecard.json)
        # are shown again and nothing is written back.
        now = scorecard.epoch(MARKET.updated) if MARKET.updated else None
        live = os.environ.get("SCORECARD_LIVE")
        if now and live and not os.environ.get("SCORECARD"):
            SCORE = scorecard.read_summary(live)
        if now and not SCORE:
            SCORE_DOC = scorecard.update(scorecard.read(os.environ.get("SCORECARD")), scorecard.from_market(MARKET), now)
            SCORE = scorecard.summary(SCORE_DOC, now)
    if MARKET:
        # The live guides' entries, checked before any page links to them.
        leveling_prepare()
        dungeons_prepare()
    if os.path.isdir(DIST):
        shutil.rmtree(DIST)
    os.makedirs(DIST)
    copy_assets()
    pages = all_pages(guides)
    market_pages = []
    if MARKET:
        # The profession pages first: the hub and the item pages link to them
        # (and they to the leveling guides).
        professions = profession_pages()
        live = leveling_pages() + dungeon_pages() + farming_pages()
        live_main = {LEVELING_HUB, DUNGEONS_KEY, FARMING_KEY}
        pages += [x for x in live if x.key in live_main]
        pages.append(prices_page())
        reports_index, reports = report_pages()
        pages.append(reports_index)
        market_pages = (letter_pages() + reports + [house_page(h["key"]) for h in MARKET.houses] + [arbitrage_page()]
                        + ([scorecard_page()] if SCORE else []) + professions
                        + [x for x in live if x.key not in live_main] + [item_page(i) for i in MARKET.published])
    published = release().get("published", "")
    for p in pages + market_pages:
        if p.key == "download/" and published:
            p.lastmod = published
        EXISTS.add((p.lang, p.key))
    for p in pages + market_pages:
        write(os.path.join(DIRS[p.lang] + p.key, "index.html"), render(p))
        if p.twin:
            write(os.path.join(DIRS[p.lang] + p.key, "index.html.md"), p.md.strip() + "\n")
    write("404.html", render(not_found()))
    write("sitemap-pages.xml", sitemap(pages + [p for p in market_pages if not p.key.startswith("items/")]))
    parts = [("sitemap-pages.xml", "")]
    if MARKET:
        items = [p for p in market_pages if p.key.startswith("items/")]
        write("sitemap-items.xml", sitemap(items))
        parts.append(("sitemap-items.xml", MARKET.today))
        market_files()
    write("sitemap.xml", sitemap_index(parts))
    write("robots.txt", robots())
    write("llms.txt", llms(pages, guides, False))
    write("llms-full.txt", llms(pages, guides, True))
    write("_headers", headers(pages))
    write("_redirects", redirects())
    # GitHub Pages serves the folder as it is (no Jekyll).
    open(os.path.join(DIST, ".nojekyll"), "w").close()
    files = sum(len(names) for _d, _s, names in os.walk(DIST))
    extra = ""
    if MARKET:
        retired = sum(1 for i in MARKET.published if not MARKET.on_sale(i))
        extra = (f" and {len(market_pages)} price pages ({len(MARKET.published)} items, {retired} not on sale now; {len(MARKET.houses)} houses, "
                 f"{len(professions)} professions, {len(reports)} daily reports)")
    print(f"site built in {DIST}: {len(pages)} pages{extra} for {SITE}, {files} files")
    if files >= FILE_BUDGET:
        raise SystemExit(f"{files} files: over the budget of {FILE_BUDGET} (Cloudflare Pages takes 20,000)")
    # The slug registry, brought up to date, where the workflow uploads it
    # from (SLUG_REGISTRY_OUT, else in place of SLUG_REGISTRY).
    flips = os.environ.get("FLIP_MEMORY_OUT") or os.environ.get("FLIP_MEMORY")
    if MARKET and flips:
        market.write_registry(flips, MARKET.flip_memory_doc())
    score_out = os.environ.get("SCORECARD_OUT") or os.environ.get("SCORECARD")
    if SCORE_DOC and score_out:
        scorecard.write(score_out, SCORE_DOC)
        print(f"bargain scorecard: {SCORE['open']:,} bargains followed, {SCORE['scored']:,} scored, written to {score_out}")
    out = os.environ.get("SLUG_REGISTRY_OUT") or os.environ.get("SLUG_REGISTRY")
    if MARKET and out:
        market.write_registry(out, MARKET.registry_doc())
        print(f"slug registry: {len(MARKET.registry)} items written to {out}")


if __name__ == "__main__":
    main()
