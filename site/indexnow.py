"""Tells the search engines that use IndexNow (Bing, Yandex, Seznam, Naver
and others, through api.indexnow.org) which pages of a deploy changed.

    python3 site/indexnow.py snapshot --site https://azerothcapital.com/ --out before.json
    (publish the site)
    python3 site/indexnow.py ping --before before.json --dist site/dist --site https://azerothcapital.com/

`snapshot`, before the deploy: every address of the live sitemaps with its
lastmod. `ping`, after it: the addresses of the new sitemaps that are new
or whose lastmod changed (a guide revised, a price page's day, a new item),
sent in one request per 10,000. The key is public by design: build.py
writes it at the site's root (/<key>.txt), where the engines check it.

It never fails a deploy: a sitemap that cannot be read, or an engine that
does not answer, is said and the script ends with 0. Without a snapshot
(the live sitemaps could not be read) nothing is sent, rather than every
address of the site. --dry-run prints what would be sent.

Python's standard library only.
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

ENDPOINT = "https://api.indexnow.org/indexnow"
BATCH = 10_000
HERE = os.path.dirname(os.path.abspath(__file__))
UA = "indexnow-ping/1.0"


def key():
    """The key build.py publishes (INDEXNOW_KEY)."""
    with open(os.path.join(HERE, "build.py"), encoding="utf-8") as f:
        m = re.search(r'^INDEXNOW_KEY = "([0-9a-f]{8,128})"', f.read(), re.M)
    if not m:
        raise SystemExit("build.py has no INDEXNOW_KEY")
    return m.group(1)


def entries(xml):
    """{address: lastmod or ""} of a urlset, or the sitemaps of an index."""
    out = {}
    for block in re.findall(r"<(?:url|sitemap)>(.*?)</(?:url|sitemap)>", xml, re.S):
        loc = re.search(r"<loc>([^<]+)</loc>", block)
        mod = re.search(r"<lastmod>([^<]+)</lastmod>", block)
        if loc:
            out[loc.group(1).strip()] = mod.group(1).strip() if mod else ""
    return out


def read_sitemaps(fetch, site):
    """Every page address of a site's sitemaps (sitemap.xml, an index or a
    urlset) with its lastmod; `fetch(address)` returns a file's text."""
    root = fetch(site + "sitemap.xml")
    if "<sitemapindex" not in root:
        return entries(root)
    out = {}
    for part in entries(root):
        out.update(entries(fetch(part)))
    return out


def fetch_url(address):
    req = urllib.request.Request(address, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read().decode("utf-8")


def fetch_dist(dist, site):
    def fetch(address):
        if not address.startswith(site):
            raise ValueError(f"{address} is not on {site}")
        with open(os.path.join(dist, address[len(site):]), encoding="utf-8") as f:
            return f.read()
    return fetch


def changed(before, after):
    """The addresses that are new, or whose lastmod changed, in order."""
    return [a for a, mod in after.items() if a not in before or (mod and before[a] != mod)]


def post(site, urls, dry_run=False):
    """Sends `urls` to IndexNow in batches; returns the answers' codes."""
    host = urllib.parse.urlsplit(site).netloc
    k = key()
    codes = []
    for i in range(0, len(urls), BATCH):
        body = {"host": host, "key": k, "keyLocation": f"{site}{k}.txt", "urlList": urls[i:i + BATCH]}
        if dry_run:
            print(json.dumps(body, indent=1)[:2000])
            codes.append(0)
            continue
        req = urllib.request.Request(ENDPOINT, data=json.dumps(body).encode("utf-8"), method="POST",
                                     headers={"Content-Type": "application/json; charset=utf-8", "User-Agent": UA})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                codes.append(r.status)
        except urllib.error.HTTPError as e:
            codes.append(e.code)
        except (urllib.error.URLError, OSError) as e:
            print(f"::warning::IndexNow did not answer: {e}")
            codes.append(-1)
    return codes


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("snapshot")
    s.add_argument("--site", required=True)
    s.add_argument("--out", required=True)
    p = sub.add_parser("ping")
    p.add_argument("--site", required=True)
    p.add_argument("--before", required=True)
    p.add_argument("--dist", required=True)
    p.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    site = a.site.rstrip("/") + "/"
    if a.cmd == "snapshot":
        try:
            snap = read_sitemaps(fetch_url, site)
        except (urllib.error.URLError, OSError, ValueError) as e:
            print(f"::notice::The live sitemaps could not be read ({e}): IndexNow will not be told this time.")
            snap = None
        with open(a.out, "w", encoding="utf-8") as f:
            json.dump(snap, f)
        print(f"IndexNow snapshot: {len(snap) if snap else 0} addresses before the deploy.")
        return 0
    try:
        with open(a.before, encoding="utf-8") as f:
            before = json.load(f)
    except (OSError, ValueError):
        before = None
    if not before:
        print("::notice::No snapshot of the sitemaps before the deploy: IndexNow not told.")
        return 0
    try:
        after = read_sitemaps(fetch_dist(a.dist, site), site)
    except (OSError, ValueError) as e:
        print(f"::warning::The new sitemaps could not be read ({e}): IndexNow not told.")
        return 0
    urls = changed(before, after)
    if not urls:
        print("IndexNow: no address changed.")
        return 0
    codes = post(site, urls, a.dry_run)
    # 200 and 202 are accepted (202: the key is still being checked).
    ok = all(c in (0, 200, 202) for c in codes)
    print(f"IndexNow: {len(urls)} addresses sent in {len(codes)} request(s), answers {codes}.")
    if not ok:
        print("::warning::IndexNow refused part of the list (403: key not found at the site's root; 422: an address of another host; 429: too many requests).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
