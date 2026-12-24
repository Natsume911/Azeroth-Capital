#!/usr/bin/env python3
"""Tests of the Mac app that need no Mac: its rules (when prices are asked
for again, what a gold field holds, which alerts are news…: Rules.swift and
DataFiles.swift, which import Foundation alone) compiled with
apple/Tests/RulesCheck.swift and run, where there is a Swift compiler (SWIFTC
names one that is not in the path; with REQUIRE_SWIFT=1, as in CI's Mac job,
its absence is a failure); and the languages the app declares to macOS, which
are the ones it is translated into.

  python3 -I scripts/test_app_rules.py
"""

import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SWIFTC = os.environ.get("SWIFTC") or shutil.which("swiftc")
FILES = ["apple/Sources/AzerothCapital/Support/Rules.swift", "apple/Sources/AzerothCapital/Support/DataFiles.swift", "apple/Tests/RulesCheck.swift"]


class AppRules(unittest.TestCase):
    @unittest.skipUnless(SWIFTC or os.environ.get("REQUIRE_SWIFT") == "1", "no Swift compiler here")
    def test_the_rules(self):
        self.assertTrue(SWIFTC, "no Swift compiler here")
        with tempfile.TemporaryDirectory() as tmp:
            program = os.path.join(tmp, "rules")
            built = subprocess.run([SWIFTC, "-swift-version", "5", "-parse-as-library", "-o", program, *(os.path.join(ROOT, f) for f in FILES)],
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
            self.assertEqual(built.returncode, 0, built.stdout)
            ran = subprocess.run([program], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
            self.assertEqual(ran.returncode, 0, ran.stdout)

    def test_macos_knows_every_language_of_the_app(self):
        """A language the app speaks and does not declare has its menus and
        panels in another one."""
        with open(os.path.join(ROOT, "apple", "Support", "Info.plist"), "rb") as f:
            info = plistlib.load(f)
        spoken = {"it", "en"} | {f[:-5] for f in os.listdir(os.path.join(ROOT, "i18n", "app")) if f.endswith(".json") and f not in ("keys.json", "xx.json")}
        self.assertEqual(sorted(info["CFBundleLocalizations"]), sorted(spoken))
        self.assertIn(info["CFBundleDevelopmentRegion"], spoken)

    def test_a_transmute_is_a_craft_of_the_plan(self):
        """A craft with a cooldown has a kind of its own in the plan: whoever
        asks for the crafts asks isCraft, or names both."""
        with open(os.path.join(ROOT, "apple", "Sources", "AzerothCapital", "Views", "TodayView.swift"), encoding="utf-8") as f:
            lines = f.read().split("\n")
        alone = [line.strip() for line in lines if 'kind == "craft"' in line and '"cooldown"' not in line]
        # (The stock for the reset has crafts and sales only.)
        self.assertEqual(alone, ['let craft = l.kind == "craft"'])


if __name__ == "__main__":
    unittest.main()
