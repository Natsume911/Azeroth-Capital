#!/usr/bin/env python3
"""Tests of what the GitHub workflows do with text and pull requests from
outside: the jq programs written in them, run on hostile input, and where
the programs that hold a publishing secret come from.

  python3 -I scripts/test_workflows.py

Needs jq for the first ones (on GitHub's runners; skipped without it).
"""

import json
import os
import re
import shutil
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORKFLOWS = os.path.join(ROOT, ".github", "workflows")


def workflow(name):
    with open(os.path.join(WORKFLOWS, name), encoding="utf-8") as f:
        return f.read()


def jq(program, *args, given="null"):
    return subprocess.run(["jq", *args, program], input=given, capture_output=True, text=True, check=True, encoding="utf-8").stdout


@unittest.skipUnless(shutil.which("jq"), "jq is not installed")
class Discord(unittest.TestCase):
    def post(self, title, body, labels=""):
        program = re.search(r"jq -n --arg title .*? '\n(.*?)' > payload\.json", workflow("discord.yml"), re.S).group(1)
        return json.loads(jq(program, "-n", "--arg", "title", title, "--arg", "body", body, "--arg", "url", "https://github.com/x/y/issues/1", "--arg", "labels", labels))

    def test_an_issue_shows_where_its_links_go(self):
        out = self.post("[Download 0.19](https://evil.example)", "Fixed in [the new version](https://evil.example/setup.exe) @everyone")
        for text in (out["thread_name"], out["content"]):
            self.assertNotIn("](", text, "a masked link hides its address")
            self.assertIn("evil.example", text)
            self.assertNotIn("@everyone", text)
        self.assertEqual(out["allowed_mentions"], {"parse": []})

    def test_a_plain_issue_is_whole(self):
        out = self.post("Tooltip (Dream Dust) [EU]", "Line one\n- [ ] a (b)\n`x[1]`", "bug")
        self.assertEqual(out["thread_name"], "[GitHub] Tooltip (Dream Dust) [EU]")
        self.assertTrue(out["content"].endswith("Line one\n- [ ] a (b)\n`x[1]`"))


@unittest.skipUnless(shutil.which("jq"), "jq is not installed")
class CalendarNews(unittest.TestCase):
    def test_a_forks_pull_request_is_not_ours(self):
        """Anyone may open a pull request from a branch of their fork called
        calendar/news-<article>: it must not stand for the workflow's own."""
        asked = re.findall(r"gh pr list [^\n]*--json (\S+) --jq (?:'([^']+)'|(\w+))", workflow("calendar-news.yml"))
        self.assertEqual(len(asked), 2)
        for fields, quoted, bare in asked:
            self.assertIn("isCrossRepository", fields.split(","))
            row = {"headRefName": "calendar/news-1", "number": 1}
            fork = json.dumps([{**row, "isCrossRepository": True}])
            own = json.dumps([{**row, "isCrossRepository": False}])
            self.assertIn(jq(quoted or bare, "-r", given=fork).strip(), ("", "0"))
            self.assertIn(jq(quoted or bare, "-r", given=own).strip(), ("calendar/news-1", "1"))


class Release(unittest.TestCase):
    @unittest.skipUnless(shutil.which("jq"), "jq is not installed")
    def test_only_a_job_no_machine_took_is_asked_for_again(self):
        """0.19.0's Mac job ended "cancelled" with no runner at all."""
        program = re.search(r"jq -r '(.*?)'\)", workflow("release-retry.yml"), re.S).group(1)

        def answer(*jobs):
            return jq(program, "-r", given=json.dumps({"jobs": [{"conclusion": c, "runner_id": r} for c, r in jobs]})).strip()
        self.assertEqual(answer(("cancelled", 0), ("success", 5), ("skipped", None)), "again")
        self.assertEqual(answer(("cancelled", 0), ("failure", 5)), "failed")
        self.assertEqual(answer(("cancelled", 7), ("success", 5)), "nothing", "stopped by hand")
        self.assertEqual(answer(("success", 7), ("skipped", None)), "nothing")

    def test_no_part_of_a_release_waits_for_another(self):
        """The addon's zip needs no Mac, and either Mac's disk image is
        published without the other."""
        text = workflow("release.yml")
        jobs = dict(re.findall(r"(?ms)^  ([a-z]+):\n(.*?)(?=^  [a-z]+:\n|\Z)", text[text.index("\njobs:"):]))
        self.assertEqual(set(jobs), {"once", "addon", "release", "intel", "publish", "windows"})
        self.assertIn("runs-on: ubuntu-latest", jobs["addon"])
        for name in ("addon", "release", "intel", "windows"):
            self.assertIn("    needs: once\n", jobs[name], name)
            self.assertIn("git merge-base --is-ancestor HEAD origin/main", jobs[name], name)
        self.assertIn("needs.release.result == 'success' || needs.intel.result == 'success'", jobs["publish"])
        # Every list of sums names only files its own job made: the apps and
        # the update script look a file up in any SHA256SUMS*.txt.
        for name, sums in (("addon", "SHA256SUMS-addon.txt"), ("publish", "SHA256SUMS.txt"), ("windows", "SHA256SUMS-windows.txt")):
            self.assertIn(sums, jobs[name], name)
        self.assertNotIn("AzerothCapital-addon.zip", jobs["publish"])

    def test_every_part_carries_the_starting_prices(self):
        """Each job that packs the addon makes its prices first, and stops
        without them; only the step that downloads them holds a token."""
        text = workflow("release.yml")
        jobs = dict(re.findall(r"(?ms)^  ([a-z]+):\n(.*?)(?=^  [a-z]+:\n|\Z)", text[text.index("\njobs:"):]))
        for name, pack in (("addon", "scripts/package-addon.sh"), ("release", "scripts/build-macos.sh"), ("intel", "scripts/build-macos.sh"),
                           ("windows", "scripts/package-windows.sh")):
            self.assertRegex(jobs[name], r"name: Starting prices\n(?:        shell: bash\n)?        env:\n          GH_TOKEN: \$\{\{ github\.token \}\}\n"
                             r"        run: scripts/release-prices\.sh", name)
            self.assertLess(jobs[name].index("scripts/release-prices.sh"), jobs[name].index(pack + (" --dmg" if "macos" in pack else "")), name)
        text = workflow("addon-release.yml")
        jobs = dict(re.findall(r"(?ms)^  ([a-z]+):\n(.*?)(?=^  [a-z]+:\n|\Z)", text[text.index("\njobs:"):]))
        self.assertIn("contents: write", jobs["prices"])
        self.assertIn("if-no-files-found: error", jobs["prices"])
        self.assertIn("needs: prices", jobs["addon"])
        self.assertNotIn("GH_TOKEN", jobs["addon"], "the tests and the packaging never see the token")
        with open(os.path.join(ROOT, "scripts", "package-addon.sh"), encoding="utf-8") as f:
            self.assertIn("Prices.lua is missing", f.read())


class Packages(unittest.TestCase):
    def test_what_runs_with_a_secret_is_locked(self):
        """npx takes the newest version of every package a program needs: a
        workflow installs from a lock, with each package's hash."""
        for name in os.listdir(WORKFLOWS):
            self.assertNotRegex(re.sub(r"(?m)^\s*#.*$", "", workflow(name)), r"\bnpx\b|npm (?:install|i|exec)\b", name)
        with open(os.path.join(ROOT, "site", "deploy", "package-lock.json"), encoding="utf-8") as f:
            packages = json.load(f)["packages"]
        self.assertIn("node_modules/wrangler", packages)
        for path, p in packages.items():
            if path:
                self.assertTrue(p["resolved"].startswith("https://registry.npmjs.org/") and p["integrity"].startswith("sha512-"), path)

    def test_other_peoples_build_scripts_see_no_secret(self):
        """A build runs the scripts of every package it compiles or
        installs: none of them finds a key in its environment."""
        def step(text, name):
            return re.search(r"- [^\n]*(?:\n +)?name: " + re.escape(name) + r"\n(.*?)(?=\n      - |\Z)", text, re.S).group(1)
        market = step(workflow("market.yml"), "Build the collector")
        for key in ("MARKET_ID", "MARKET_SECRET", "GH_TOKEN"):
            self.assertRegex(market, rf'\n +{key}: ""')
        self.assertRegex(workflow("calendar-news.yml"), r"env -u GH_TOKEN cargo test")
        for script, command in (("package-windows.sh", "cargo build"), ("build-windows-app.sh", "npm ci")):
            with open(os.path.join(ROOT, "scripts", script), encoding="utf-8") as f:
                self.assertRegex(f.read(), rf"(?m)^env -u AZURE_CLIENT_SECRET {command}\b", script)


class SharedResults(unittest.TestCase):
    def test_the_read_key_is_seen_by_the_step_that_reads_alone(self):
        """Players' cards are read with a key: no other step of the job has
        it, nothing runs without it, and no card is published or kept."""
        text = workflow("learned.yml")
        self.assertIn("HAS_KEY: ${{ secrets.SHARE_READ_KEY != '' }}", text)
        self.assertEqual(len(re.findall(r"\$\{\{ secrets\.SHARE_READ_KEY \}\}", text)), 1)
        steps = text[text.index("    steps:"):].split("\n      - ")[1:]
        self.assertTrue(all("steps.ready.outputs.ok == 'true'" in s for s in steps[1:]))
        self.assertNotRegex(text, r"upload-artifact|actions/cache|pull_request|--cards")
        self.assertEqual(re.findall(r"gh release upload market-data (\S+)", text), ["learned.json"])


if __name__ == "__main__":
    unittest.main()
