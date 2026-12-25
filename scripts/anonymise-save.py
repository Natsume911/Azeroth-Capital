#!/usr/bin/env python3
"""Makes a copy of an Azeroth Capital save (WTF/.../SavedVariables/
AzerothCapital.lua) fit for the replay suite (fixtures/replay/): the
characters' names, surnames and realms, every character GUID, the names
of other players the addon keeps (buyers and sellers, the full scan's
sellers, rivals, crafters, senders, whoever asked for a service) and what they wrote
in the chat are replaced by placeholders, the same name by the same
placeholder everywhere. scripts/test_anonymise_save.py checks it.

    python3 -I scripts/anonymise-save.py SAVE.lua fixtures/replay/NAME.lua

Read the copy before committing it: the script replaces what it knows the
addon keeps, and a save can hold text written by hand.
"""

import re
import sys

GUID = re.compile(r"Player-\d+-[0-9A-Fa-f]+")
# Keys whose string values are other players' names (or a guild's).
NAME_KEYS = {"who", "seller", "owner", "buyer", "sender", "player", "asker", "crafter", "rival", "guild"}
# Tables whose keys are other players' names.
NAME_TABLES = {"rivals", "sellers", "buyers", "customers", "craftersHidden"}
# Tables of such tables, one a house: the crafter book (`crafters[house]`).
HOUSE_TABLES = {"crafters"}
# Lists of other players' names, one a line: the full scan's sellers
# (`scan.names`, each house's `scans[market].names`), whoever was invited.
NAME_LISTS = {"names", "invites", "invited"}
# Keys of what other players wrote, under the services and the chat heard;
# a list's bare lines there are what they wrote too.
CHAT_KEYS = {"text", "msg", "message", "line", "said"}
CHAT_TABLES = {"services", "requests", "heard", "chat", "listen", "whispers"}
KEY = re.compile(r'^\s*\[(?:"((?:[^"\\]|\\.)*)"|(-?\d+))\]\s*=\s*(.*?),?\s*(?:--.*)?$')
STRING = re.compile(r'^"((?:[^"\\]|\\.)*)"$')
# A list's line, as the game writes it: `"Varek", -- [1]`.
ELEMENT = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*,?\s*(?:--.*)?$')


def collect(lines):
    """The names to replace, by kind, and the lines of chat text."""
    own, others, realms, chat = set(), set(), set(), set()
    path = []
    for no, line in enumerate(lines):
        stripped = line.strip()
        if stripped.startswith("}"):
            if path:
                path.pop()
            continue
        m = KEY.match(line)
        e = None if m else ELEMENT.match(line)
        if e:
            if path and path[-1] in NAME_LISTS and e.group(1):
                others.add(e.group(1))
            elif any(p in CHAT_TABLES for p in path if p):
                chat.add(no)
            continue
        if not m:
            # (The saved variable itself, `AzerothCapitalDB = {`, is the root.)
            if stripped.endswith("{") and not re.match(r"^[A-Za-z_]\w*\s*=", stripped):
                path.append(None)
            continue
        key = m.group(1) if m.group(1) is not None else m.group(2)
        value = m.group(3)
        if value == "{":
            path.append(key)
            if m.group(1) is not None and (path[-2:-1] and path[-2] in NAME_TABLES or path[-3:-2] and path[-3] in HOUSE_TABLES):
                others.add(key)
            continue
        if path and path[-1] in NAME_TABLES and m.group(1) is not None:
            others.add(key)
        s = STRING.match(value)
        if not s:
            continue
        text = s.group(1)
        if "characters" in path[:1] and len(path) == 2:
            if key in ("name", "surname"):
                own.add(text)
            elif key == "realm":
                realms.add(text)
        if key in NAME_KEYS and text and not GUID.fullmatch(text):
            others.add(text)
        if key in CHAT_KEYS and any(p in CHAT_TABLES for p in path if p):
            chat.add(no)
    return own, others, realms, chat


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
        lines = f.read().split("\n")
    own, others, realms, chat = collect(lines)
    names = {}
    for i, n in enumerate(sorted(own)):
        names[n] = "Liraen (demo)" if i == 0 else f"Liraen (demo {i + 1})"
    for i, n in enumerate(sorted(others - own)):
        names[n] = f"Player {i + 1}"
    for i, n in enumerate(sorted(realms)):
        names[n] = f"Realm {i + 1}"
    guids = {}

    def guid(m):
        return guids.setdefault(m.group(0), f"Player-0000-{len(guids) + 1:08X}")

    # Longest first, so "Name-Realm" goes before "Name".
    order = sorted((n for n in names if n), key=len, reverse=True)
    pattern = re.compile("|".join(re.escape(n) for n in order)) if order else None
    out = []
    for no, line in enumerate(lines):
        if no in chat:
            line = re.sub(r'"((?:[^"\\]|\\.)*)"(\s*,?\s*(?:--.*)?)$', r'"(removed)"\2', line)
        line = GUID.sub(guid, line)
        if pattern:
            line = pattern.sub(lambda m: names[m.group(0)], line)
        out.append(line)
    with open(sys.argv[2], "w", encoding="utf-8") as f:
        f.write("\n".join(out))
    print(f"{len(own)} names of the account's characters, {len(others - own)} of other players, {len(realms)} realms, "
          f"{len(guids)} GUIDs and {len(chat)} lines of chat replaced: read {sys.argv[2]} before committing it.")


if __name__ == "__main__":
    main()
