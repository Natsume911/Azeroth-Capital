#!/usr/bin/env python3
"""Translation keys and catalogues of every surface (docs/TRANSLATING.md).

Each string is written in code as an Italian/English pair; the English text
is the key. Italian stays inline; any other language comes from a catalogue,
one JSON file per surface and language:

  i18n/<surface>/<lang>.json   { "<English key>": "<translation>" }
  i18n/<surface>/keys.json     every key in use, its Italian text and the
                               files that use it (written by this script)

Surfaces and the call sites read:

  addon    addon/AzerothCapital/*.lua      ns.T(it, en) and its local aliases
  app      apple/Sources/**/*.swift        L(it, en), Lf(it, en, [...]),
                                           Lc(context, it, en) (key `en [context]`) and
                                           pairs in tables ("Umano", "Human")
           desktop/src/**/*.ts(x)          L(it, en), Lf(it, en, {...}) and
                                           pairs in tables ["Umano", "Human"]
  engine   crates/*/src/**/*.rs            tr(settings, it, en), its closure
                                           aliases, trf(settings, it, en, &[...]),
                                           text(lang, it, en), text_with(lang,
                                           it, en, &[...]); the desktop app's
                                           self.t(it, en), self.tf(it, en, &[...])
  site     (no call sites yet: the website's pages are whole documents per
           language; see docs/TRANSLATING.md)

The addon's catalogues are compiled to addon/AzerothCapital/Locales/<lang>.lua
and listed in the TOC. The pseudo-locale `xx` (every English text wrapped,
accented and lengthened) is generated for every surface, so a screen shows
at a glance what does not go through a catalogue and what gets cut.

usage:
  python3 -I scripts/i18n.py            write keys.json, xx.json, Locales/*.lua
                                        and the TOC's list of them
  python3 -I scripts/i18n.py --check    fail when any of those is out of date,
                                        a catalogue holds a key no code uses,
                                        a translation's placeholders differ or
                                        a language marked complete in
                                        i18n/complete.json misses a key
  python3 -I scripts/i18n.py --list     the call sites that are not keys yet
                                        (interpolated, dynamic), with lines
  python3 -I scripts/i18n.py --sync de  start or update the catalogues of a
                                        language: every key missing is added
                                        empty (English until translated)

Missing translations are no failure (they fall back to English) except in
a language that i18n/complete.json lists as complete for that surface: its
catalogue must translate every key. The check prints the coverage of each
surface and language.
"""

import argparse
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
I18N = os.path.join(ROOT, "i18n")
ADDON = os.path.join(ROOT, "addon", "AzerothCapital")
LOCALES = os.path.join(ADDON, "Locales")
TOC = os.path.join(ADDON, "AzerothCapital.toc")
SURFACES = ("addon", "app", "engine", "site")
# The languages each surface ships complete: their catalogues must hold a
# translation of every key (--check fails otherwise).
COMPLETE = os.path.join(I18N, "complete.json")
# The languages spoken inline: never a catalogue.
INLINE = ("it", "en")
PSEUDO = "xx"
# Symbols the formats of every surface read from the catalogue, with their
# English default (the Italian is the same). Translators may set them.
SYMBOLS = {
    "coin.gold": "g",
    "coin.silver": "s",
    "coin.copper": "c",
}
# The codes a catalogue may have: those the surfaces resolve a client or a
# system to (docs/TRANSLATING.md).
LANG_RE = re.compile(r"^(?:[a-z]{2}|zh-TW|zh-CN)$")


def rel(path):
    return os.path.relpath(path, ROOT).replace(os.sep, "/")


# ------------------------------------------------------------------ tokens


class Tok:
    __slots__ = ("kind", "text", "value", "start", "end", "interp", "subs")

    def __init__(self, kind, text, start, end, value=None, interp=False, subs=None):
        self.kind = kind  # "id", "str", "num", "op"
        self.text = text
        self.value = value
        self.start = start
        self.end = end
        self.interp = interp
        self.subs = subs or []

    def __repr__(self):
        return f"Tok({self.kind},{self.text!r})"


class LexError(Exception):
    pass


ID_START = re.compile(r"[A-Za-z_$\u0080-\uffff]")
ID_CHARS = re.compile(r"[A-Za-z0-9_$\u0080-\uffff]*")
NUM = re.compile(r"(?:0[xX][0-9a-fA-F_]+|[0-9][0-9_]*(?:\.[0-9][0-9_]*)?(?:[eE][+-]?[0-9]+)?)[A-Za-z0-9_]*")
OPS3 = ("...", "===", "!==", ">>=", "<<=", "**=", "..=")
OPS2 = ("..", "==", "~=", "<=", ">=", "!=", "&&", "||", "::", "->", "=>", "+=", "-=", "*=", "/=", "??", "?.", "<<", ">>")

LUA_ESC = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "f": "\f", "v": "\v", "\\": "\\", '"': '"', "'": "'", "\n": "\n"}
C_ESC = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'", "`": "`", "$": "$", "b": "\b", "f": "\f", "v": "\v"}


def lex_lua(src):
    toks, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if c in " \t\r\n\f":
            i += 1
            continue
        if src.startswith("--", i):
            m = re.compile(r"--\[(=*)\[").match(src, i)
            if m:
                close = "]" + m.group(1) + "]"
                j = src.find(close, m.end())
                if j < 0:
                    raise LexError(f"unclosed comment at {i}")
                i = j + len(close)
            else:
                j = src.find("\n", i)
                i = n if j < 0 else j + 1
            continue
        m = re.compile(r"\[(=*)\[").match(src, i)
        if m:
            close = "]" + m.group(1) + "]"
            j = src.find(close, m.end())
            if j < 0:
                raise LexError(f"unclosed long string at {i}")
            body = src[m.end():j]
            if body.startswith("\r\n"):
                body = body[2:]
            elif body.startswith("\n"):
                body = body[1:]
            toks.append(Tok("str", src[i:j + len(close)], i, j + len(close), value=body))
            i = j + len(close)
            continue
        if c in "\"'":
            out = bytearray()
            j = i + 1
            while True:
                if j >= n or src[j] == "\n":
                    raise LexError(f"unclosed string at {i}")
                d = src[j]
                if d == c:
                    break
                if d == "\\":
                    e = src[j + 1]
                    if e.isdigit():
                        m = re.compile(r"[0-9]{1,3}").match(src, j + 1)
                        out.append(int(m.group(0)))
                        j = m.end()
                        continue
                    if e not in LUA_ESC:
                        raise LexError(f"unknown escape \\{e} at {j}")
                    out += LUA_ESC[e].encode()
                    j += 2
                    continue
                out += d.encode("utf-8")
                j += 1
            toks.append(Tok("str", src[i:j + 1], i, j + 1, value=out.decode("utf-8", errors="replace")))
            i = j + 1
            continue
        if ID_START.match(c):
            m = ID_CHARS.match(src, i + 1)
            toks.append(Tok("id", src[i:m.end()], i, m.end()))
            i = m.end()
            continue
        if c.isdigit():
            m = re.compile(r"0[xX][0-9a-fA-F]+|[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?").match(src, i)
            toks.append(Tok("num", m.group(0), i, m.end()))
            i = m.end()
            continue
        i = _op(src, i, toks)
    return toks


def _op(src, i, toks):
    for op in OPS3 + OPS2:
        if src.startswith(op, i):
            toks.append(Tok("op", op, i, i + len(op)))
            return i + len(op)
    toks.append(Tok("op", src[i], i, i + 1))
    return i + 1


def _decode_c_escape(src, j, kind):
    """One escape after the backslash at j: (text, next index)."""
    e = src[j + 1]
    if e == "u":
        if src[j + 2] == "{":
            k = src.index("}", j + 3)
            return chr(int(src[j + 3:k].replace("_", ""), 16)), k + 1
        return chr(int(src[j + 2:j + 6], 16)), j + 6
    if e == "x":
        return chr(int(src[j + 2:j + 4], 16)), j + 4
    if e == "\n" or e == "\r":
        # A line continuation: Rust drops the newline and the next line's
        # leading whitespace, JavaScript only the newline.
        k = j + 1
        if src.startswith("\r\n", k):
            k += 2
        else:
            k += 1
        if kind == "rust":
            while k < len(src) and src[k] in " \t\r\n":
                k += 1
        return "", k
    if e in C_ESC:
        return C_ESC[e], j + 2
    raise LexError(f"unknown escape \\{e} at {j}")


def _comment(src, i, nested):
    """Skips a // or /* */ comment at i; None if there is none."""
    if src.startswith("//", i):
        j = src.find("\n", i)
        return len(src) if j < 0 else j + 1
    if src.startswith("/*", i):
        depth, j = 1, i + 2
        while depth:
            a = src.find("*/", j)
            if a < 0:
                raise LexError(f"unclosed comment at {i}")
            b = src.find("/*", j) if nested else -1
            if 0 <= b < a:
                depth, j = depth + 1, b + 2
            else:
                depth, j = depth - 1, a + 2
        return j
    return None


CLOSE = {"(": ")", "[": "]", "{": "}"}


def lex_c(src, kind, i=0, stop=None):
    """Swift, TypeScript and Rust. With `stop`, lexes an interpolated
    expression up to its unmatched closing `stop` and returns (tokens, index
    after it)."""
    toks, n, depth = [], len(src), 0
    while i < n:
        c = src[i]
        if c in " \t\r\n\f":
            i += 1
            continue
        j = _comment(src, i, nested=kind in ("swift", "rust"))
        if j is not None:
            i = j
            continue
        if stop and c == stop and depth == 0:
            return toks, i + 1
        if kind == "swift" and (src.startswith('"', i) or (c == "#" and re.compile(r'#+"').match(src, i))):
            i = _swift_string(src, i, toks)
            continue
        if kind == "ts" and c in "\"'":
            i = _plain_string(src, i, toks, kind)
            continue
        if kind == "ts" and c == "`":
            i = _template(src, i, toks)
            continue
        if kind == "ts" and c == "/" and _regex_ok(toks, src, i):
            j = _regex_end(src, i)
            if j:
                toks.append(Tok("op", src[i:j], i, j))
                i = j
                continue
        if kind == "rust":
            m = re.compile(r'b?r(#*)"').match(src, i)
            if m:
                close = '"' + m.group(1)
                j = src.find(close, m.end())
                if j < 0:
                    raise LexError(f"unclosed raw string at {i}")
                toks.append(Tok("str", src[i:j + len(close)], i, j + len(close), value=src[m.end():j]))
                i = j + len(close)
                continue
            if c == '"' or src.startswith('b"', i):
                i = _plain_string(src, i + (1 if c == "b" else 0), toks, kind)
                continue
            if c == "'":
                m = re.compile(r"'(?:\\(?:u\{[0-9a-fA-F_]+\}|x[0-9a-fA-F]{2}|.)|[^\\'])'", re.S).match(src, i)
                if m:
                    toks.append(Tok("str", m.group(0), i, m.end(), value=None))
                    i = m.end()
                    continue
                toks.append(Tok("op", "'", i, i + 1))
                i += 1
                continue
        if ID_START.match(c) or (kind == "swift" and c == "`"):
            if c == "`":
                j = src.index("`", i + 1) + 1
            else:
                j = ID_CHARS.match(src, i + 1).end()
            toks.append(Tok("id", src[i:j].strip("`"), i, j))
            i = j
            continue
        if c.isdigit():
            m = NUM.match(src, i)
            toks.append(Tok("num", m.group(0), i, m.end()))
            i = m.end()
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if kind == "rust" and src.startswith("..", i):
            # Ranges, not concatenation.
            toks.append(Tok("op", "..", i, i + 2))
            i += 2
            continue
        i = _op(src, i, toks)
    if stop:
        raise LexError(f"unclosed interpolation (wanted {stop})")
    return toks, i


def _plain_string(src, i, toks, kind):
    q = src[i]
    out, j, n = [], i + 1, len(src)
    while True:
        if j >= n:
            raise LexError(f"unclosed string at {i}")
        d = src[j]
        if d == q:
            break
        if d == "\n" and kind == "ts":
            raise LexError(f"newline in string at {i}")
        if d == "\\":
            text, j = _decode_c_escape(src, j, kind)
            out.append(text)
            continue
        out.append(d)
        j += 1
    toks.append(Tok("str", src[i:j + 1], i, j + 1, value="".join(out)))
    return j + 1


def _template(src, i, toks):
    out, subs, j, n = [], [], i + 1, len(src)
    while True:
        if j >= n:
            raise LexError(f"unclosed template at {i}")
        d = src[j]
        if d == "`":
            break
        if d == "\\":
            text, j = _decode_c_escape(src, j, "ts")
            out.append(text)
            continue
        if src.startswith("${", j):
            sub, j = lex_c(src, "ts", j + 2, stop="}")
            subs.append(sub)
            continue
        out.append(d)
        j += 1
    tok = Tok("str", src[i:j + 1], i, j + 1, value=None if subs else "".join(out), interp=bool(subs), subs=subs)
    toks.append(tok)
    return j + 1


def _swift_string(src, i, toks):
    m = re.compile(r'(#*)("""|")').match(src, i)
    hashes, quote = m.group(1), m.group(2)
    close = quote + hashes
    esc = "\\" + hashes
    out, subs, j, n = [], [], m.end(), len(src)
    while True:
        if j >= n:
            raise LexError(f"unclosed string at {i}")
        if src.startswith(close, j):
            break
        if src.startswith(esc, j):
            k = j + len(esc)
            if src[k] == "(":
                sub, j = lex_c(src, "swift", k + 1, stop=")")
                subs.append(sub)
                continue
            text, j = _decode_c_escape(src, k - 1, "swift")
            out.append(text)
            continue
        if src[j] == "\n" and quote == '"':
            raise LexError(f"newline in string at {i}")
        out.append(src[j])
        j += 1
    end = j + len(close)
    value = None if subs else "".join(out)
    if quote == '"""' and value is not None:
        value = _swift_multiline(value)
    toks.append(Tok("str", src[i:end], i, end, value=value, interp=bool(subs), subs=subs))
    return end


def _swift_multiline(body):
    lines = body.split("\n")
    indent = lines[-1] if lines[-1].strip() == "" else ""
    lines = lines[1:-1]
    return "\n".join(line[len(indent):] if line.startswith(indent) else line for line in lines)


REGEX_PREV_IDS = {"return", "typeof", "case", "in", "of", "delete", "void", "throw", "new", "yield", "await"}


def _regex_ok(toks, src, i):
    if src.startswith("//", i) or src.startswith("/*", i):
        return False
    if not toks:
        return True
    p = toks[-1]
    if p.kind == "id":
        return p.text in REGEX_PREV_IDS
    if p.kind in ("num", "str"):
        return False
    return p.text not in (")", "]", "}", "<")


def _regex_end(src, i):
    j, cls, n = i + 1, False, len(src)
    while j < n:
        d = src[j]
        if d == "\n":
            return None
        if d == "\\":
            j += 2
            continue
        if d == "[":
            cls = True
        elif d == "]":
            cls = False
        elif d == "/" and not cls:
            m = re.compile(r"[a-z]*").match(src, j + 1)
            return m.end()
        j += 1
    return None


# ------------------------------------------------------------- call sites


class Site:
    """One call site: `en` is the key when the English argument is a
    literal; `state` is "key", "interpolated" or "dynamic"."""

    __slots__ = ("file", "line", "it", "en", "state", "call", "helper")

    def __init__(self, file, line, it, en, state, call, helper):
        self.file, self.line, self.it, self.en, self.state, self.call, self.helper = file, line, it, en, state, call, helper


def walk(toks):
    """Every token list: the file's and each interpolation's."""
    yield toks
    for t in toks:
        for sub in t.subs:
            yield from walk(sub)


def call_args(toks, k):
    """Arguments of the call whose `(` is toks[k]: ([token lists], index of `)`)."""
    args, cur, depth = [], [], 0
    j = k + 1
    while j < len(toks):
        t = toks[j]
        if t.kind == "op" and t.text in ("(", "[", "{"):
            depth += 1
        elif t.kind == "op" and t.text in (")", "]", "}"):
            if depth == 0:
                if cur:
                    args.append(cur)
                return args, j
            depth -= 1
        elif t.kind == "op" and t.text == "," and depth == 0:
            args.append(cur)
            cur = []
            j += 1
            continue
        cur.append(t)
        j += 1
    raise LexError("unclosed call")


def classify(arg, concat):
    """A text argument: ("key", text) for a literal (or literals joined by
    `concat`), ("interpolated", None) for an interpolated string or a
    format!, else ("dynamic", None)."""
    while arg and arg[0].kind == "op" and arg[0].text == "&":
        arg = arg[1:]
    if not arg:
        return "dynamic", None
    if arg[0].kind == "id" and arg[0].text == "format" and len(arg) > 1 and arg[1].text == "!":
        return "interpolated", None
    if any(t.kind == "str" and t.interp for t in arg):
        return "interpolated", None
    parts = []
    for idx, t in enumerate(arg):
        if idx % 2 == 0:
            if t.kind != "str" or t.value is None:
                return "dynamic", None
            parts.append(t.value)
        elif not (t.kind == "op" and t.text == concat):
            return "dynamic", None
    if len(arg) % 2 == 0:
        return "dynamic", None
    return "key", "".join(parts)


def _site(path, src, toks, k, args, end, offset, concat, helper):
    """A Site from the text arguments at `offset` (Italian, English)."""
    line = src.count("\n", 0, toks[k].start) + 1
    call = " ".join(src[toks[k - (2 if helper == "ns.T" else 0)].start:toks[end].end].split())
    if len(args) < offset + 2:
        return Site(rel(path), line, None, None, "dynamic", call, helper)
    it_state, it = classify(args[offset], concat)
    en_state, en = classify(args[offset + 1], concat)
    return Site(rel(path), line, it if it_state == "key" else None, en, en_state, call, helper)


LUA_ALIAS_VAR = re.compile(r"local\s+([A-Za-z_]\w*)\s*=\s*ns\.T\s*(?:\n|;|$|--)", re.M)
LUA_FUNCTION = re.compile(r"local\s+function\s+([A-Za-z_]\w*)\s*\(([^)]*)\)")
LUA_PASS = re.compile(r"\b(?:ns\.)?([A-Za-z_]\w*)\(\s*(\w+)\s*,\s*(\w+)\s*\)")


def lua_wrappers(src, names):
    """Local functions that hand two of their parameters, side by side, to
    ns.T or one of `names`: `local function heading(it, en) ... T(it, en)`
    makes heading("Asta", "Auction house") a call site. {name: (index of
    the Italian parameter, (start, end) of the function)}."""
    out = {}
    for m in LUA_FUNCTION.finditer(src):
        params = [p.strip() for p in m.group(2).split(",")]
        end = src.find("\nend", m.end())
        line_end = src.find("\n", m.end())
        # One line, or the body up to the `end` at the line's start.
        stop = line_end if src[m.end():line_end].rstrip().endswith("end") else (end if end >= 0 else len(src))
        for c in LUA_PASS.finditer(src, m.end(), stop):
            fn, a, b = c.groups()
            called = c.group(0).startswith("ns.") and fn == "T" or fn in names
            if called and a in params and b in params and params.index(b) == params.index(a) + 1:
                out[m.group(1)] = (params.index(a), (m.start(), stop))
                break
    return out


def lua_sites(path):
    src = open(path, encoding="utf-8").read()
    toks = lex_lua(src)
    aliases = {m.group(1): 0 for m in LUA_ALIAS_VAR.finditer(src)}
    skip = []
    # Wrappers of wrappers: `T` first, then what calls it.
    for _ in range(3):
        for name, (offset, span) in lua_wrappers(src, set(aliases)).items():
            if name not in aliases:
                aliases[name] = offset
                skip.append(span)
    out = []
    for k, t in enumerate(toks):
        if t.kind != "op" or t.text != "(" or k == 0:
            continue
        p = toks[k - 1]
        if p.kind != "id":
            continue
        qualified = k >= 3 and p.text == "T" and toks[k - 2].text == "." and toks[k - 3].text == "ns" and (k < 4 or toks[k - 4].text not in (".", ":", "function"))
        bare = p.text in aliases and (k < 2 or toks[k - 2].text not in (".", ":", "function"))
        if not (qualified or bare):
            continue
        args, end = call_args(toks, k)
        if any(a <= t.start < b for a, b in skip):
            # The wrapper's own call, with its parameters.
            if all(len(a) == 1 and a[0].kind == "id" for a in args):
                continue
        out.append(_site(path, src, toks, k - 1, args, end, 0 if qualified else aliases[p.text], "..", "ns.T" if qualified else p.text))
    return out


LUA_KEYWORDS = {"function", "table", "string", "number", "boolean", "nil", "true", "false", "and", "or", "not", "local", "return", "end"}
CAMEL = re.compile(r"^[A-Za-z][a-z0-9]*[A-Z][A-Za-z0-9]*$")


# The addon's helpers that count: `count(n, one, many, one, many)`.
LUA_COUNTS = ("count", "part")


def lua_pairs(path):
    """`{ "Mercato", "Market" }`: the pairs the addon keeps in tables and
    hands to ns.T later (`ns.T(tab.label[1], tab.label[2])`), as sites.
    Pairs that are code (events, globals, functions' names, a letter, the
    same text twice) are left out. Also `{ "|cff66db80", "per salire", "to
    level" }` and `{ "scan", "Scansione", "Scan", "job" }` (a colour or a
    name before the pair), and the four words of a helper that counts,
    `count(n, "materiale", "materiali", "material", "materials")`."""
    if os.path.basename(path) == "Locale.lua":
        return []
    src = open(path, encoding="utf-8").read()
    toks = lex_lua(src)
    out = []
    for k in range(len(toks) - 4):
        a = toks[k:k + 5]
        if not (a[0].text == "{" and a[1].kind == "str" and a[2].text == "," and a[3].kind == "str" and a[4].text == "}"):
            continue
        it, en = a[1].value, a[3].value
        if not it or not en or it == en or len(en) < 2 or len(it) < 2:
            continue
        if any(" " not in x and ("_" in x or "." in x and x.isascii() or x.isupper() or x in LUA_KEYWORDS or "(" in x or CAMEL.match(x)) for x in (it, en)):
            continue
        line = src.count("\n", 0, a[0].start) + 1
        out.append(Site(rel(path), line, it, en, "key", " ".join(src[a[0].start:a[4].end].split()), "pair"))

    def strings(at, n):
        """`n` string literals from toks[at], commas between: their values."""
        run = toks[at:at + 2 * n - 1]
        if len(run) == 2 * n - 1 and all((t.kind == "str" and t.value) if i % 2 == 0 else t.text == "," for i, t in enumerate(run)):
            return [t.value for t in run[::2]]
        return None

    def add(at, end, it, en):
        out.append(Site(rel(path), src.count("\n", 0, toks[at].start) + 1, it, en, "key", " ".join(src[toks[at].start:toks[end].end].split()), "pair"))

    for k, t in enumerate(toks):
        if t.text == "{":
            three = strings(k + 1, 3)
            four = strings(k + 1, 4)
            if three and toks[k + 6].text == "}" and re.fullmatch(r"\|c[0-9a-f]{8}", three[0]):
                add(k, k + 6, three[1], three[2])
            elif four and toks[k + 8].text == "}" and four[3] in ("load", "job", "call"):
                add(k, k + 8, four[1], four[2])
        elif t.kind == "id" and t.text in LUA_COUNTS and toks[k + 1].text == "(" and toks[k - 1].text not in ("function", ".", ":"):
            _, end = call_args(toks, k + 1)
            words = strings(end - 7, 4)
            if words:
                add(k, end, words[0], words[2])
                add(k, end, words[1], words[3])
    return out


def app_pairs(path, kind):
    """`hands: ["Mani", "Hands"]` (TypeScript) and `"human": ("Umano",
    "Human")` (Swift): the pairs the apps keep in tables and hand to L
    later (`L(n[0], n[1])`), as sites, like the addon's. A pair is two
    string literals in brackets (TypeScript) or parentheses (Swift) that
    are not a call's arguments; pairs that are code (identifiers, a
    letter, the same text twice) are left out."""
    src = open(path, encoding="utf-8").read()
    toks, _ = lex_c(src, kind)
    open_, close = ("[", "]") if kind == "ts" else ("(", ")")
    out = []
    for stream in walk(toks):
        for k in range(len(stream) - 4):
            a = stream[k:k + 5]
            if not (a[0].text == open_ and a[1].kind == "str" and a[2].text == "," and a[3].kind == "str" and a[4].text == close):
                continue
            if k > 0 and (stream[k - 1].kind == "id" and stream[k - 1].text not in ("return", "in", "case")) or (k > 0 and stream[k - 1].text in (")", "]", "?.", "!")):
                continue
            it, en = a[1].value, a[3].value
            if it is None or en is None or not it or not en or it == en or len(en) < 2 or len(it) < 2:
                continue
            if any(" " not in x and ("_" in x or "." in x or x.isupper() or "(" in x or "/" in x or CAMEL.match(x) or x.islower() and len(x) <= 3) for x in (it, en)):
                continue
            # Two lowercase words: values in code (`["section", "page"]`).
            if all(re.fullmatch(r"[a-z]+", x) for x in (it, en)):
                continue
            line = src.count("\n", 0, a[0].start) + 1
            out.append(Site(rel(path), line, it, en, "key", " ".join(src[a[0].start:a[4].end].split()), "pair"))
    return out


def c_sites(path, kind, names, rust_aliases=False, methods=None):
    """Swift and TypeScript (L, Lf), Rust (tr, trf, their closure aliases
    and `methods` called on self)."""
    src = open(path, encoding="utf-8").read()
    toks, _ = lex_c(src, kind)
    names = dict(names)
    skip = []
    if rust_aliases:
        for m in RUST_ALIAS.finditer(src):
            names[m.group(1)] = 0
            # Its own body, up to the end of that call: what the code says
            # right after it is a text like any other.
            skip.append((m.start(), src.index(")", m.end())))
    concat = "+" if kind in ("swift", "ts") else None
    out = []
    for stream in walk(toks):
        for k, t in enumerate(stream):
            if t.kind != "op" or t.text != "(" or k == 0:
                continue
            p = stream[k - 1]
            if p.kind != "id":
                continue
            before = stream[k - 2] if k >= 2 else None
            if methods and p.text in methods and before is not None and before.text == "." and k >= 3 and stream[k - 3].text == "self":
                args, end = call_args(stream, k)
                site = _site(path, src, stream, k - 1, args, end, methods[p.text], concat, "self." + p.text)
                site.call = "self." + site.call
                out.append(site)
                continue
            if p.text not in names:
                continue
            if before is not None and (before.text in (".", "func", "function", "fn", "let", "var", "const") or (before.kind == "op" and before.text == "?.")):
                continue
            if any(a <= p.start < b for a, b in skip):
                continue
            args, end = call_args(stream, k)
            off = names[p.text]
            # `text(lang, it, en)` and `text_with(lang, it, en, values)`
            # are the engine's own; other functions of that name are not.
            if p.text in ("text", "text_with") and len(args) < 3:
                continue
            # A helper's own body: L(italian, english) inside Lf.
            if [[t.text for t in a] for a in args[off:off + 2]] in ([["italian"], ["english"]], [["it"], ["en"]]):
                continue
            site = _site(path, src, stream, k - 1, args, end, off, concat, p.text)
            # `Lc("armor", "Maglia", "Mail")`: the key is `Mail [armor]`.
            if p.text == "Lc" and site.state == "key":
                ctx_state, ctx = classify(args[0], concat)
                if ctx_state == "key":
                    site.en = f"{site.en} [{ctx}]"
                else:
                    site.state = "dynamic"
            out.append(site)
    return out


# `let t = |it: &str, en: &str| tr(settings, it, en);` and the like: `t` is
# a call site too, its own body is not.
RUST_ALIAS = re.compile(r"let\s+([A-Za-z_]\w*)\s*=\s*\|\s*\w+\s*:\s*&str\s*,\s*\w+\s*:\s*&str\s*\|\s*(?:crate::analysis::|crate::i18n::)?tr\(")


def files_under(base, exts, skip_dirs=()):
    out = []
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = sorted(d for d in dirnames if d not in skip_dirs and not d.startswith("."))
        for f in sorted(filenames):
            if f.endswith(exts):
                out.append(os.path.join(dirpath, f))
    return out


def surface_sites(surface):
    if surface == "addon":
        files = [os.path.join(ADDON, f) for f in sorted(os.listdir(ADDON)) if f.endswith(".lua")]
        return [s for f in files for s in lua_sites(f) + lua_pairs(f)]
    if surface == "app":
        out = []
        for f in files_under(os.path.join(ROOT, "apple", "Sources"), (".swift",)):
            out += c_sites(f, "swift", {"L": 0, "Lf": 0, "Lc": 1}) + app_pairs(f, "swift")
        for f in files_under(os.path.join(ROOT, "desktop", "src"), (".ts", ".tsx"), skip_dirs=("generated",)):
            out += c_sites(f, "ts", {"L": 0, "Lf": 0, "Lc": 1}) + app_pairs(f, "ts")
        return out
    if surface == "engine":
        out = []
        for crate in sorted(os.listdir(os.path.join(ROOT, "crates"))):
            for f in files_under(os.path.join(ROOT, "crates", crate, "src"), (".rs",)):
                out += c_sites(f, "rust", {"tr": 1, "trf": 1, "text": 1, "text_with": 1}, rust_aliases=True, methods={"t": 0, "tf": 0} if crate == "capital-desktop" else None)
        return out
    return []


# Strings chosen by comparing the language in code instead of a pair: they
# never reach a catalogue. Counted per file, so they are known.
BRANCH = re.compile(r"""(?:\blanguage|Language\(\)|\blang\(\)|Lang\.current|\bisItalian)\s*(?:===?|!==?|~=)\s*["'](?:it|en)["']""")


def surface_branches(surface):
    if surface == "addon":
        files = [os.path.join(ADDON, f) for f in sorted(os.listdir(ADDON)) if f.endswith(".lua")]
    elif surface == "app":
        files = files_under(os.path.join(ROOT, "apple", "Sources"), (".swift",)) + files_under(os.path.join(ROOT, "desktop", "src"), (".ts", ".tsx"), skip_dirs=("generated",))
    elif surface == "engine":
        files = [f for crate in sorted(os.listdir(os.path.join(ROOT, "crates"))) for f in files_under(os.path.join(ROOT, "crates", crate, "src"), (".rs",))]
    else:
        return {}
    out = {}
    for f in files:
        n = len(BRANCH.findall(open(f, encoding="utf-8").read()))
        if n:
            out[rel(f)] = n
    return out


# ------------------------------------------------------------ placeholders

LUA_SPEC = re.compile(r"%%|%[-+ #0]*[0-9]*(?:\.[0-9]*)?([cdiouxXeEfgGqs])")
NAMED = re.compile(r"\{([A-Za-z_][A-Za-z0-9_]*)\}")
WOW_CODE = re.compile(r"\|c[0-9A-Fa-f]{8}|\|r|\|T[^|]*\|t|\|H[^|]*\|h|\|A[^|]*\|a")


def lua_specs(text):
    return [m.group(1) for m in LUA_SPEC.finditer(text) if m.group(1)]


def placeholder_problems(key, value, surface):
    """Why `value` cannot stand for `key`: [] when its placeholders match."""
    out = []
    if surface == "addon":
        want, got = lua_specs(key), lua_specs(value)
        if want and want != got:
            out.append(f"format {''.join('%' + c for c in want)} became {''.join('%' + c for c in got) or 'none'}")
        if want and re.search(r"%(?![-+ #0-9.]*[cdiouxXeEfgGqs%])|%%(?=%)", LUA_SPEC.sub("", value)):
            out.append("a lone % (write %% for a percent sign in a format)")
        if sorted(m.group(0).lower()[:2] for m in WOW_CODE.finditer(key)) != sorted(m.group(0).lower()[:2] for m in WOW_CODE.finditer(value)):
            out.append("colour, texture or link codes (|c |r |T |H |A) differ")
    if sorted(NAMED.findall(key)) != sorted(NAMED.findall(value)):
        out.append(f"placeholders {sorted(set(NAMED.findall(key)))} became {sorted(set(NAMED.findall(value)))}")
    return out


# ----------------------------------------------------------- pseudo-locale

PSEUDO_FROM = "AEIOUYCNDaeiouycnd"
PSEUDO_TO = "ÅÉÎÖÜÝÇÑÐàéîôüýçñð"
PSEUDO_MAP = str.maketrans(PSEUDO_FROM, PSEUDO_TO)
# Kept as they are: placeholders, Lua formats, the game's escape sequences.
PSEUDO_KEEP = re.compile(r"\{[A-Za-z_][A-Za-z0-9_]*\}|%%|%[-+ #0]*[0-9]*(?:\.[0-9]*)?[A-Za-z]|\|c[0-9A-Fa-f]{8}|\|[rn]|\|T[^|]*\|t|\|H[^|]*\|h|\|A[^|]*\|a|\|\|")
PSEUDO_CASES = (
    "Today",
    "About {n} minutes",
    "%d sold, %.1f%% of %s",
    "|cffd9b866Azeroth Capital|r: ready|n|TInterface\\Icons\\INV_Misc_Coin_01:0|t done",
    "Merchant's Favor — 12g",
    "{n}",
    "",
)


def pseudo(text):
    """The pseudo-locale `xx`: the English text with accented letters, then
    ~30% longer, in brackets (`Today` -> `[Tôðàý ~~]`). Every surface does
    the same at run time (docs/TRANSLATING.md); i18n/pseudo.tsv holds the
    cases their tests compare with."""
    if text == "":
        return ""
    out, count, pos = [], 0, 0
    for m in PSEUDO_KEEP.finditer(text):
        seg = text[pos:m.start()]
        out.append(seg.translate(PSEUDO_MAP))
        count += len(seg)
        out.append(m.group(0))
        pos = m.end()
    seg = text[pos:]
    out.append(seg.translate(PSEUDO_MAP))
    count += len(seg)
    pad = max(1, (count * 3 + 9) // 10)
    return "[" + "".join(out) + " " + "~" * pad + "]"


def pseudo_tsv():
    lines = ["# Generated by scripts/i18n.py: the pseudo-locale `xx`, input<TAB>output. Do not edit."]
    lines += [f"{c}\t{pseudo(c)}" for c in PSEUDO_CASES]
    return "\n".join(lines) + "\n"


# --------------------------------------------------------------- keys.json


def collect(surface):
    sites = surface_sites(surface)
    keys = {}
    for s in sites:
        if s.state != "key":
            continue
        e = keys.setdefault(s.en, {"it": set(), "files": set()})
        if s.it is not None:
            e["it"].add(s.it)
        e["files"].add(s.file)
    if surface != "site":
        for sym, default in SYMBOLS.items():
            keys[sym] = {"it": {default}, "files": set(), "en": default}
    return sites, keys


def keys_doc(surface, sites, keys):
    def listed(state):
        return sorted(({"file": s.file, "call": s.call} for s in sites if s.state == state), key=lambda d: (d["file"], d["call"]))

    entries = {}
    for k in sorted(keys):
        e = keys[k]
        d = {"it": sorted(e["it"]), "files": sorted(e["files"])}
        if "en" in e:
            d = {"en": e["en"], "it": d["it"], "symbol": True}
        entries[k] = d
    interpolated, dynamic = listed("interpolated"), listed("dynamic")
    doc = {
        "about": "Generated by scripts/i18n.py: every key of this surface (its English text), its Italian and the files that use it. Do not edit: translations go in <lang>.json. docs/TRANSLATING.md",
        "surface": surface,
        "counts": {
            "call_sites": sum(1 for s in sites if s.helper != "pair"),
            "pairs_in_tables": sum(1 for s in sites if s.helper == "pair"),
            "keys": len(keys),
            "interpolated": len(interpolated),
            "dynamic": len(dynamic),
            "language_branches": sum(surface_branches(surface).values()),
        },
        "keys": entries,
        "interpolated": interpolated,
        "dynamic": dynamic,
        "language_branches": surface_branches(surface),
    }
    if surface == "site":
        doc["about"] = ("The website has no keys yet: its pages are whole documents per language (site/content.py, "
                        "site/build.py). See docs/TRANSLATING.md, \"The website\".")
    return dump(doc)


def dump(doc):
    """JSON with one line per key or listed site: small diffs, easy merges."""
    def one(v):
        return json.dumps(v, ensure_ascii=False)

    out = ["{"]
    items = list(doc.items())
    for i, (k, v) in enumerate(items):
        comma = "," if i < len(items) - 1 else ""
        if isinstance(v, dict) and v and k != "counts":
            out.append(f" {one(k)}: {{")
            inner = list(v.items())
            for j, (a, b) in enumerate(inner):
                out.append(f"  {one(a)}: {one(b)}" + ("," if j < len(inner) - 1 else ""))
            out.append(" }" + comma)
        elif isinstance(v, list) and v:
            out.append(f" {one(k)}: [")
            for j, b in enumerate(v):
                out.append(f"  {one(b)}" + ("," if j < len(v) - 1 else ""))
            out.append(" ]" + comma)
        else:
            out.append(f" {one(k)}: {one(v)}{comma}")
    out.append("}")
    return "\n".join(out) + "\n"


# --------------------------------------------------------------- catalogues


def catalogues(surface):
    """{lang: path} of the surface's catalogue files."""
    d = os.path.join(I18N, surface)
    out = {}
    if os.path.isdir(d):
        for f in sorted(os.listdir(d)):
            if f.endswith(".json") and f != "keys.json":
                out[f[:-5]] = os.path.join(d, f)
    return out


def complete_languages(problems):
    """{surface: [lang]} from i18n/complete.json."""
    if not os.path.exists(COMPLETE):
        return {}
    try:
        doc = json.load(open(COMPLETE, encoding="utf-8"))
    except ValueError as e:
        problems.append(f"{rel(COMPLETE)}: not JSON ({e})")
        return {}
    out = {}
    for surface in SURFACES:
        langs = doc.get(surface, [])
        if not isinstance(langs, list) or not all(isinstance(x, str) for x in langs):
            problems.append(f"{rel(COMPLETE)}: {surface!r} must be a list of language codes")
            continue
        out[surface] = langs
    return out


def read_catalogue(lang, path, keys, surface):
    """(entries, problems) of one catalogue."""
    problems = []
    if not LANG_RE.match(lang) or lang in INLINE or lang == PSEUDO:
        return {}, [f"{rel(path)}: `{lang}` is not a language a catalogue can have (it and en are inline, xx is the pseudo-locale)"]
    try:
        doc = json.load(open(path, encoding="utf-8"))
    except ValueError as e:
        return {}, [f"{rel(path)}: not JSON ({e})"]
    if not isinstance(doc, dict):
        return {}, [f"{rel(path)}: not an object of key -> translation"]
    good = {}
    for k, v in doc.items():
        if not isinstance(v, str):
            problems.append(f"{rel(path)}: {k!r}: the translation is not a string")
        elif k not in keys:
            problems.append(f"{rel(path)}: {k!r}: stale, no code uses this key")
        else:
            # Empty: not translated yet (a template from --sync).
            wrong = placeholder_problems(k, v, surface) if v else []
            problems += [f"{rel(path)}: {k!r}: {p}" for p in wrong]
            if v and not wrong:
                good[k] = v
    return good, problems


def lua_quote(s):
    out = []
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ord(ch) < 32 or ord(ch) == 127:
            out.append("\\%03d" % ord(ch))
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def addon_locale(lang, entries):
    lines = [
        f"-- Generated by scripts/i18n.py from i18n/addon/{lang}.json: do not edit.",
        "-- Kept only when this is the game client's language or the app's",
        "-- (Locale.lua); any other language returns at once.",
        "local _, ns = ...",
        f'if not ns.LocaleWanted("{lang}") then return end',
        f'ns.AddCatalogue("{lang}", {{',
    ]
    for k in sorted(entries):
        lines.append(f"\t[{lua_quote(k)}] = {lua_quote(entries[k])},")
    lines.append("})")
    return "\n".join(lines) + "\n"


def toc_with(toc, langs):
    """The TOC with one `Locales\\<lang>.lua` line per catalogue, right after
    Locale.lua."""
    lines = [line for line in toc.split("\n") if not line.startswith("Locales\\")]
    at = lines.index("Locale.lua") + 1
    return "\n".join(lines[:at] + [f"Locales\\{lang}.lua" for lang in sorted(langs)] + lines[at:])


def engine_catalogues_rs(langs):
    lines = [
        "// Generated by scripts/i18n.py: the engine's catalogues (i18n/engine/<lang>.json),",
        "// built in. Do not edit: add or remove the JSON file and run the script.",
    ]
    if not langs:
        lines.append("pub(crate) const CATALOGUES: &[(&str, &str)] = &[];")
    else:
        lines.append("pub(crate) const CATALOGUES: &[(&str, &str)] = &[")
        for lang in sorted(langs):
            lines.append(f'    ("{lang}", include_str!("../../../i18n/engine/{lang}.json")),')
        lines.append("];")
    return "\n".join(lines) + "\n"


# ------------------------------------------------------------------- main


def outputs(problems):
    """Every generated file: {path: content}, and what is wrong."""
    files = {os.path.join(I18N, "pseudo.tsv"): pseudo_tsv()}
    report = []
    complete = complete_languages(problems)
    for surface in SURFACES:
        sites, keys = collect(surface)
        files[os.path.join(I18N, surface, "keys.json")] = keys_doc(surface, sites, keys)
        cats = {}
        paths = catalogues(surface)
        for lang, path in paths.items():
            entries, p = read_catalogue(lang, path, keys, surface)
            problems += p
            cats[lang] = entries
        for lang in complete.get(surface, []):
            if lang not in paths:
                problems.append(f"i18n/{surface}/{lang}.json is missing: {lang} is complete in {rel(COMPLETE)}")
                continue
            missing = sorted(k for k in keys if k not in cats[lang])
            if missing:
                shown = ", ".join(repr(k[:60]) for k in missing[:5])
                problems.append(f"{rel(paths[lang])}: {len(missing)} keys not translated, and {lang} is complete in {rel(COMPLETE)} (python3 -I scripts/i18n.py --sync {lang} adds them): {shown}")
        report.append((surface, sites, keys, cats))
        if surface == "addon":
            for lang, entries in cats.items():
                files[os.path.join(LOCALES, f"{lang}.lua")] = addon_locale(lang, entries)
            files[TOC] = toc_with(open(TOC, encoding="utf-8").read(), cats)
        if surface == "engine":
            files[os.path.join(ROOT, "crates", "capital-engine", "src", "i18n_catalogues.rs")] = engine_catalogues_rs(cats)
    return files, report


def print_report(report, listing):
    for surface, sites, keys, cats in report:
        n = {state: sum(1 for s in sites if s.state == state) for state in ("key", "interpolated", "dynamic")}
        pairs = sum(1 for s in sites if s.helper == "pair")
        branches = sum(surface_branches(surface).values())
        print(f"{surface:7} {len(keys):5} keys from {len(sites) - pairs} call sites" + (f" and {pairs} pairs in tables" if pairs else "")
              + f"; not keys yet: {n['interpolated']} interpolated, {n['dynamic']} dynamic; {branches} language branches")
        for lang in sorted(cats):
            done = sum(1 for k in cats[lang] if k in keys)
            print(f"        {lang:6} {done}/{len(keys)} translated ({100 * done // max(1, len(keys))}%)")
        if listing:
            for s in sites:
                if s.state != "key":
                    print(f"        {s.state:12} {s.file}:{s.line}: {s.call[:160]}")
            for f, c in surface_branches(surface).items():
                print(f"        {'branches':12} {f}: {c}")


def sync(lang):
    """Every surface's catalogue of `lang` with every key: those missing
    added empty, the others kept; stale ones are kept too (--check names
    them: a translator moves them to the key that replaced them)."""
    if not LANG_RE.match(lang) or lang in INLINE or lang == PSEUDO:
        print(f"i18n: `{lang}` is not a language a catalogue can have", file=sys.stderr)
        return 1
    for surface in SURFACES:
        if surface == "site":
            continue
        _, keys = collect(surface)
        path = os.path.join(I18N, surface, f"{lang}.json")
        doc = json.load(open(path, encoding="utf-8")) if os.path.exists(path) else {}
        added = 0
        for k in keys:
            if k not in doc:
                doc[k] = ""
                added += 1
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(dict(sorted(doc.items())), ensure_ascii=False, indent=1) + "\n")
        print(f"{rel(path)}: {added} keys added, {len(doc)} in all")
    print("Translate the empty ones (an empty one stays English), then: python3 -I scripts/i18n.py")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="fail when generated files are out of date or a catalogue is wrong")
    ap.add_argument("--list", action="store_true", help="list the call sites that are not keys yet")
    ap.add_argument("--pseudo", metavar="TEXT", help="print TEXT in the pseudo-locale")
    ap.add_argument("--sync", metavar="LANG", help="add every key missing from LANG's catalogues, empty")
    args = ap.parse_args()
    if args.sync:
        return sync(args.sync)
    if args.pseudo is not None:
        print(pseudo(args.pseudo))
        return 0
    problems = []
    try:
        files, report = outputs(problems)
    except LexError as e:
        print(f"i18n: cannot read the code: {e}", file=sys.stderr)
        return 1
    stale_locales = [os.path.join(LOCALES, f) for f in (sorted(os.listdir(LOCALES)) if os.path.isdir(LOCALES) else []) if os.path.join(LOCALES, f) not in files]
    if args.check:
        for path, content in sorted(files.items()):
            current = open(path, encoding="utf-8").read() if os.path.exists(path) else None
            if current != content:
                problems.append(f"{rel(path)} is out of date: run python3 -I scripts/i18n.py")
        for path in stale_locales:
            problems.append(f"{rel(path)} has no catalogue in i18n/addon: run python3 -I scripts/i18n.py")
    else:
        for path, content in files.items():
            current = open(path, encoding="utf-8").read() if os.path.exists(path) else None
            if current != content:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "w", encoding="utf-8", newline="\n") as f:
                    f.write(content)
                print(f"wrote {rel(path)}")
        for path in stale_locales:
            os.remove(path)
            print(f"removed {rel(path)}")
    print_report(report, args.list)
    for p in problems:
        print(f"i18n: {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
