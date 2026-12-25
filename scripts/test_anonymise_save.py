#!/usr/bin/env python3
"""Tests of anonymise-save.py: a save with every field of the addon's that
names a person (the account's characters' names, surnames and realms,
their GUIDs, other players' names as sellers, buyers, rivals, senders and
in the full scan's list of sellers, what they wrote in the chat) comes out
with none of them, and still loads in Lua 5.1 with what is not personal
kept. The saves in fixtures/replay/ are checked the same way: nothing but
the script's placeholders where a name or a GUID goes.

  python3 -I scripts/test_anonymise_save.py
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPT = os.path.join(HERE, "anonymise-save.py")
REPLAY = os.path.join(ROOT, "fixtures", "replay")

# Everything in SAVE that names a person: none may be left.
PERSONAL = [
    "Morwenna", "Blackthorn", "Thessaly", "PyrewoodVillage", "Nethergarde",
    "Player-1403-0A1B2C3D", "Player-1403-0B2C3D4E", "Player-5826-00FFEE11",
    "Varek", "Thalia-Stormrage", "Stormrage", "Brannoc", "Elandra", "Kestrel-Firemaw", "Firemaw",
    "Somebuyer", "Quillon", "Order of Dawn", "Halvard", "Stonebrook", "Isolde", "Fenwick",
    "need a crafter for my bracers", "wts lockbox", "whisper me later",
]

# A save as the game writes it, with every personal field the addon has
# kept in one version or another.
SAVE = '''
AzerothCapitalDB = {
	["schema"] = 2,
	["client"] = {
		["locale"] = "itIT",
		["region"] = "eu",
	},
	["characters"] = {
		["Player-1403-0A1B2C3D"] = {
			["guid"] = "Player-1403-0A1B2C3D",
			["name"] = "Morwenna",
			["surname"] = "Blackthorn",
			["realm"] = "PyrewoodVillage",
			["faction"] = "Alliance",
			["money"] = 312045,
			["invoices"] = {
				{
					["kind"] = "sale",
					["item"] = "Elixir of Lion's Strength",
					["n"] = 5,
					["amount"] = 42750,
					["who"] = "Somebuyer",
					["id"] = "sale|Elixir of Lion's Strength|5|42750|Somebuyer|490275#1",
				}, -- [1]
			},
			["mail"] = {
				{
					["i"] = 2447,
					["n"] = 20,
					["sender"] = "Quillon",
				}, -- [1]
			},
			["guild"] = "Order of Dawn",
			["requests"] = {
				{
					["at"] = 1765000000,
					["who"] = "Brannoc",
					["text"] = "need a crafter for my bracers",
				}, -- [1]
			},
			["heard"] = {
				"wts lockbox", -- [1]
			},
			["whispers"] = {
				"whisper me later", -- [1]
			},
		},
		["Player-1403-0B2C3D4E"] = {
			["guid"] = "Player-1403-0B2C3D4E",
			["name"] = "Thessaly",
			["realm"] = "Nethergarde",
			["faction"] = "Horde",
		},
	},
	["points"] = {
		{
			["name"] = "Peacebloom",
			["by"] = "Player-1403-0A1B2C3D",
		}, -- [1]
	},
	["flips"] = {
		["log"] = {
			{
				["g"] = "Player-1403-0B2C3D4E",
				["i"] = 4368,
			}, -- [1]
		},
		["hold"] = {
			["Player-1403-0A1B2C3D"] = {
				[4368] = {
					["n"] = 1,
				},
			},
		},
	},
	["merchants"] = {
		[1257] = {
			["name"] = "Keldric Boucher",
			["c"] = "Player-1403-0A1B2C3D",
			["own"] = {
				["Player-5826-00FFEE11"] = {
					["at"] = 1765000000,
				},
			},
		},
	},
	["purchases"] = {
		["log"] = {
			{
				["c"] = "Player-1403-0A1B2C3D",
				["i"] = 2447,
			}, -- [1]
		},
	},
	["scan"] = {
		["at"] = 1765000000,
		["market"] = "eu/normal/alliance",
		["items"] = {
			[2447] = {
				95, -- [1]
				200, -- [2]
				"3 1 70 1 2", -- [3]
			},
		},
		["names"] = {
			"Varek", -- [1]
			"Thalia-Stormrage", -- [2]
		},
	},
	["scans"] = {
		["eu/normal/horde"] = {
			["names"] = {
				"Elandra", -- [1]
			},
		},
	},
	["rivals"] = {
		["Kestrel-Firemaw"] = {
			["n"] = 3,
			["items"] = {
				[2447] = 3,
			},
		},
		["Varek"] = {
			["n"] = 1,
		},
	},
	["crafters"] = {
		["eu/normal/horde"] = {
			["Halvard Stonebrook"] = {
				["t"] = 1765000000,
				["p"] = {
					["tailoring"] = 300,
				},
			},
		},
	},
	["craftersHidden"] = {
		["Isolde Fenwick"] = 1765000000,
	},
	["errors"] = {
		{
			["m"] = "Interface/AddOns/AzerothCapital/Guard.lua:12: Morwenna-PyrewoodVillage",
			["n"] = 1,
		}, -- [1]
	},
}
'''


def anonymise(text, workdir):
    src, out = os.path.join(workdir, "in.lua"), os.path.join(workdir, "out.lua")
    with open(src, "w", encoding="utf-8") as f:
        f.write(text)
    subprocess.run([sys.executable, "-I", SCRIPT, src, out], check=True, capture_output=True)
    with open(out, encoding="utf-8") as f:
        return f.read()


def lua():
    return shutil.which(os.environ.get("LUA", "lua5.1"))


def placeholders_only(test, text, where):
    """Only the script's placeholders where a name, a realm or a GUID goes."""
    for guid in re.findall(r"Player-\d+-[0-9A-Fa-f]+", text):
        test.assertRegex(guid, r"^Player-0000-[0-9A-F]{8}$", f"{where}: a GUID left as it was")
    path = []
    for line in text.split("\n"):
        stripped = line.strip()
        if stripped.startswith("}"):
            if path:
                path.pop()
            continue
        key = re.match(r'^\s*\["([^"]*)"\]\s*=\s*(.*?),?\s*(?:--.*)?$', line)
        if key and key.group(2) == "{":
            if path and path[-1] == "rivals":
                test.assertRegex(key.group(1), r"^Player \d+$", f"{where}: a rival's name")
            path.append(key.group(1))
            continue
        if not key and stripped.endswith("{"):
            if not re.match(r"^[A-Za-z_]\w*\s*=", stripped):
                path.append(None)
            continue
        if key and path[:1] == ["characters"] and len(path) == 2 and key.group(1) in ("name", "surname"):
            test.assertRegex(key.group(2), r'^"Liraen \(demo( \d+)?\)"$', f"{where}: a character's name")
        if key and path[:1] == ["characters"] and len(path) == 2 and key.group(1) == "realm":
            test.assertRegex(key.group(2), r'^"Realm \d+"$', f"{where}: a character's realm")
        element = re.match(r'^\s*"([^"]*)"\s*,?\s*(?:--.*)?$', line)
        if element and path and path[-1] == "names":
            test.assertRegex(element.group(1), r"^Player \d+$", f"{where}: a seller's name in the scan")


class Anonymise(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.dir)

    def test_nothing_personal_survives(self):
        out = anonymise(SAVE, self.dir)
        for value in PERSONAL:
            self.assertNotIn(value, out, f"{value!r} survived")
        placeholders_only(self, out, "the save")

    def test_the_rest_is_kept_and_the_same_name_is_the_same_placeholder(self):
        out = anonymise(SAVE, self.dir)
        for kept in ('"Elixir of Lion\'s Strength"', '"Keldric Boucher"', '"eu/normal/alliance"', '"3 1 70 1 2"', "Guard.lua:12", "[2447] = 3"):
            self.assertIn(kept, out)
        # Varek is a seller in the scan and a rival: one placeholder for both.
        rival = re.search(r'\["(Player \d+)"\] = \{\n\t\t\t\["n"\] = 1,', out)
        self.assertIsNotNone(rival)
        self.assertIn(f'"{rival.group(1)}", -- [1]', out)
        self.assertIn('"(removed)", -- [1]', out)

    def test_the_copy_still_loads(self):
        binary = lua()
        if not binary:
            self.skipTest("lua5.1 is not installed")
        out = os.path.join(self.dir, "out.lua")
        with open(out, "w", encoding="utf-8") as f:
            f.write(anonymise(SAVE, self.dir))
        check = "dofile(%s) assert(AzerothCapitalDB.scan.items[2447][1] == 95 and #AzerothCapitalDB.scan.names == 2)" % json.dumps(out)
        subprocess.run([binary, "-e", check], check=True)

    def test_the_saves_of_the_replay_suite(self):
        for name in sorted(os.listdir(REPLAY)):
            if name.endswith(".lua"):
                with open(os.path.join(REPLAY, name), encoding="utf-8") as f:
                    placeholders_only(self, f.read(), name)


if __name__ == "__main__":
    unittest.main()
