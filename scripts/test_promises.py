#!/usr/bin/env python3
"""What the project promises about the player's data must be true wherever it
is written: since a player can say yes to sharing the week's results
(docs/SHARED-RESULTS.md), no page, guide, comment or text may still say that
nothing ever leaves the computer. The promise is "Nothing leaves your
computer unless you say yes".

  python3 -I scripts/test_promises.py [folder]

CHANGELOG.md is history: a version's lines say what was true of it.
"""

import os
import re
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KINDS = (".md", ".py", ".rs", ".lua", ".js", ".mjs", ".ts", ".tsx", ".swift", ".json", ".strings", ".html", ".toml", ".toc", ".txt", ".ps1", ".cmd", ".sh", ".iss", ".yml")
SKIP = {"node_modules", "target", "dist", "build", "out", "gen", "__pycache__", "fixtures"}
OWN = ("scripts/test_promises.py", "CHANGELOG.md")
COMPUTER = r"(?:your|this|the)(?: player's| user's)? (?:computer|pc|mac|machine)\b"
OLD = [re.compile(p, re.I) for p in (
    rf"\bnothing (?:here |ever )?leaves? {COMPUTER}(?! unless)",
    r"\bnothing is (?:ever )?sent anywhere\b",
    rf"\b(?:everything|all of it|(?:your |the )?data|results) stays? on {COMPUTER}",
    rf"\bdata never leaves {COMPUTER}",
    r"\bno telemetry\b",
    r"\bno servers?(?: of its own)?(?:[.,;]| and\b| or\b)",
    r"\bnothing (?:is )?shared with other players\b",
    r"\b(?:nessuna|niente|senza|non usa|non ha|né) telemetria\b",
    r"\b(?:tutto|dati|risultati)\b[^.:;]{0,40}\bresta(?:no)? (?:su|sul|nel) (?:(?:tuo|questo) )?(?:computer|pc|mac)\b",
    r"\b(?:nulla|niente) (?:esce|lascia)(?: mai)? (?:dal|il) (?:tuo )?(?:computer|pc|mac)\b(?: del giocatore)?(?! (?:del giocatore )?senza il (?:tuo|suo) s)",
    r"\b(?:non ha|niente) server\b",
)]
# A line of a comment goes on in the next one.
WRAP = re.compile(r"\s*\n[ \t]*(?:--+|//[/!]?|#+|\*|>|\|)?[ \t]*")


def kept(dirs, base=""):
    """The folders to look into: the project's own, not a tool's, nor the
    copy of the addon a build puts beside the Windows app."""
    copies = {"addon"} if os.path.basename(base) == "src-tauri" else set()
    return sorted(d for d in dirs if d not in SKIP | copies and (d == ".github" or not d.startswith(".")))


def asks(root, folder):
    """Whether an app has the question already (it calls the engine's
    share_answer): from then on its texts are held to the same words."""
    for base, dirs, names in os.walk(os.path.join(root, folder)):
        dirs[:] = kept(dirs, base)
        for name in names:
            if name.endswith((".tsx", ".swift")):
                with open(os.path.join(base, name), encoding="utf-8") as f:
                    if "shareAnswer(" in f.read():
                        return True
    return False


def files(root):
    later = tuple(d + "/" for d in ("apple", "desktop") if not asks(root, d))
    if later:
        later += ("i18n/app/",)
    for base, dirs, names in os.walk(root):
        dirs[:] = kept(dirs, base)
        for name in sorted(names):
            path = os.path.relpath(os.path.join(base, name), root).replace(os.sep, "/")
            if name.endswith(KINDS) and path not in OWN and not path.startswith(later):
                yield path


def old_promises(text):
    flat = WRAP.sub(" ", text)
    return [flat[max(m.start() - 30, 0):m.end() + 30] for p in OLD for m in p.finditer(flat)]


class Promises(unittest.TestCase):
    root = ROOT

    def test_no_text_says_that_nothing_ever_leaves_the_computer(self):
        found = []
        n = 0
        for path in files(self.root):
            n += 1
            with open(os.path.join(self.root, path), encoding="utf-8", errors="replace") as f:
                found += [f"{path}: …{x}…" for x in old_promises(f.read())]
        self.assertGreater(n, 200)
        self.assertEqual(found, [], "\n" + "\n".join(found))

    def test_the_old_words_are_found_and_the_new_ones_are_not(self):
        for text in ("Nothing leaves your computer.", "-- saved; nothing\n-- leaves the computer.", "Your data stays on your computer", "Everything stays on this PC. No telemetry.",
                     "It has no server of its own, no account", "Azeroth Capital has no servers and collects", "Tutto resta su questo Mac. Nessuna telemetria.",
                     "Restano sul computer. Niente server, niente telemetria.", "i dati restano sul computer del giocatore", "nothing shared with other players"):
            self.assertTrue(old_promises(text), text)
        for text in ("Nothing leaves your computer unless you say yes", "Nulla esce dal tuo computer senza il tuo sì", "sent directly, with no server in between",
                     "The sellers' names are kept on your computer for 30 days", "the secret never leaves the machine"):
            self.assertEqual(old_promises(text), [], text)

    def test_the_new_promise_is_where_players_read(self):
        for path in ("README.md", "docs/SECURITY.md", "docs/CURSEFORGE.md", "docs/SHARED-RESULTS.md", "site/content.py"):
            with open(os.path.join(self.root, path), encoding="utf-8") as f:
                self.assertRegex(WRAP.sub(" ", f.read()), r"unless (?:you|they) say yes", path)

    def test_the_privacy_page_names_every_address_the_app_talks_to(self):
        """In both languages: the engine's list of hosts, the image server
        the windows load from, and what the project's own site is asked."""
        def read(path):
            with open(os.path.join(self.root, path), encoding="utf-8") as f:
                return f.read()
        block = re.search(r"pub const ALLOWED_HOSTS: &\[&str\] = &\[(.*?)\n\];", read("crates/capital-sources/src/lib.rs"), re.S).group(1)
        hosts = re.findall(r'^\s*"([^"]+)",', block, re.M)
        self.assertGreater(len(hosts), 10)
        # Said by a wider name: the regions' APIs, GitHub and where its downloads come from.
        wider = {"release-assets.githubusercontent.com": "github.com", "objects.githubusercontent.com": "github.com", "api.github.com": "github.com"}
        names = {re.sub(r"^\w\w\.(api\.blizzard\.com)$", r"\1", wider.get(h, h)) for h in hosts} | {"render.worldofwarcraft.com"}
        published = set()
        for base, dirs, files_ in os.walk(os.path.join(self.root, "crates/capital-sources/src")):
            for name in files_:
                published |= set(re.findall(r'const PUBLISHED\w*: &str = "https://azerothcapital\.com/prices/(\w+)\.json"', read(os.path.join(base, name))))
        words = {"names": ("item names", "nomi degli oggetti"), "scorecard": ("how the bargains turned out", "com'è andata con le occasioni"),
                 "spots": ("the items they come back on", "su quali oggetti tornano"), "moves": ("how prices have moved", "come si sono mossi i prezzi")}
        self.assertEqual(published, set(words), "a new file of the site's: say it on the privacy page")
        page = read("site/content.py")
        for k, title in enumerate(("Who the app talks to", "Con chi parla l'app")):
            text = re.search(rf'\("{title}", "((?:[^"\\]|\\.)*)"\)', page).group(1)
            self.assertEqual([n for n in sorted(names) if n not in text], [], title)
            self.assertEqual([w[k] for w in words.values() if w[k] not in text], [], title)


if __name__ == "__main__":
    if len(sys.argv) > 1 and os.path.isdir(sys.argv[1]):
        Promises.root = os.path.abspath(sys.argv.pop(1))
    unittest.main()
