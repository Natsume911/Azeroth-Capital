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
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORKFLOWS = os.path.join(ROOT, ".github", "workflows")


def workflow(name):
    with open(os.path.join(WORKFLOWS, name), encoding="utf-8") as f:
        return f.read()


def read(path, absent=""):
    if not os.path.exists(path):
        return absent
    with open(path, encoding="utf-8") as f:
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
        self.assertEqual(out["flags"], 4, "no preview of a stranger's link")
        self.assertEqual(self.post("a\u202eb", "c\u2066d")["thread_name"], "[GitHub] ab")

    def test_a_release_names_its_first_eight_changes(self):
        """However long the version's section: nothing may close the pipe."""
        script = re.search(r"\n( *POINTS=\$\(awk .*?CHANGELOG\.md\))\n", workflow("discord.yml"), re.S).group(1)
        with tempfile.TemporaryDirectory() as folder:
            with open(os.path.join(folder, "CHANGELOG.md"), "w", encoding="utf-8") as f:
                f.write("# Changelog\n\n## 2.0.0\n\n### Added\n" + "".join(f"- **Change {i}.** {'words ' * 40}\n" for i in range(3000)) + "\n## 1.0.0\n- **Old.** x\n")
            run = lambda version: subprocess.run(["bash", "-c", f"set -euo pipefail\n{script}\nprintf '%s' \"$POINTS\""], cwd=folder, env={**os.environ, "VERSION": version}, capture_output=True, text=True, encoding="utf-8")
            new, old = run("2.0.0"), run("1.0.0")
        self.assertEqual((new.returncode, new.stdout), (0, "\n".join(f"• Change {i}" for i in range(8))), new.stderr)
        self.assertEqual((old.returncode, old.stdout), (0, "• Old"), old.stderr)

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
            # (They go in the catalogue's file, which comes first.)
            self.assertLess(jobs[name].index("scripts/build-world-pack.py"), jobs[name].index("scripts/release-prices.sh"), name)
        text = workflow("addon-release.yml")
        jobs = dict(re.findall(r"(?ms)^  ([a-z]+):\n(.*?)(?=^  [a-z]+:\n|\Z)", text[text.index("\njobs:"):]))
        self.assertIn("contents: write", jobs["prices"])
        self.assertIn("if-no-files-found: error", jobs["prices"])
        self.assertIn("needs: prices", jobs["addon"])
        self.assertNotIn("GH_TOKEN", jobs["addon"], "the tests and the packaging never see the token")
        with open(os.path.join(ROOT, "scripts", "package-addon.sh"), encoding="utf-8") as f:
            self.assertIn("the starting prices are missing", f.read())


@unittest.skipUnless(shutil.which("bash") and os.name == "posix", "needs bash")
class StartingPrices(unittest.TestCase):
    """scripts/release-prices.sh as a job runs it, with a gh and a python of
    its own: what each download finds on the release."""

    def run_script(self, finds, learned=True, scored=True):
        """`finds`: the files of each download of the prices, in order (the
        last one again after those). Returns the script's end, what the pack
        was built from and how many downloads it took."""
        with tempfile.TemporaryDirectory() as tmp:
            bin_, out = os.path.join(tmp, "bin"), os.path.join(tmp, "market")
            os.mkdir(bin_)
            for n, names in enumerate(finds, 1):
                with open(os.path.join(tmp, f"finds.{n}"), "w", encoding="utf-8") as f:
                    f.write(" ".join(names))
            programs = {
                # The files asked for that are there; gh fails when none is.
                "gh": f"""cd "{tmp}"
dir= ; asked=" "
while [ $# -gt 0 ]; do case "$1" in --dir) dir="$2"; shift;; --pattern) asked="$asked$2 "; shift;; esac; shift; done
case "$asked" in *learned.json*) [ "{int(learned)}" = 1 ] && echo '{{}}' > "$dir/learned.json" && exit 0; echo "no assets match the file pattern" >&2; exit 1;;
*scorecard.json.gz*) [ "{int(scored)}" = 1 ] && echo x > "$dir/scorecard.json.gz" && exit 0; echo "no assets match the file pattern" >&2; exit 1;; esac
n=$(( $(cat tries 2>/dev/null || echo 0) + 1 )); echo $n > tries
[ -f finds.$n ] || n={len(finds)}
found=1
for name in $(cat finds.$n); do case "$asked" in *" $name "*) echo x > "$dir/$name"; found=0;; esac; done
exit $found
""",
                "python": f"""ls "{out}" > "{tmp}/built"\n""",
                "sleep": "exit 0\n",
            }
            for name, text in programs.items():
                path = os.path.join(bin_, name)
                with open(path, "w", encoding="utf-8") as f:
                    f.write("#!/bin/sh\n" + text)
                os.chmod(path, 0o755)
            done = subprocess.run(["bash", os.path.join(ROOT, "scripts", "release-prices.sh"), out], capture_output=True, text=True,
                                  env={**os.environ, "PATH": bin_ + os.pathsep + os.environ["PATH"], "GH_TOKEN": "x"})
            def read(name):
                path = os.path.join(tmp, name)
                if not os.path.exists(path):
                    return None
                with open(path, encoding="utf-8") as f:
                    return f.read().split()
            return done.returncode, read("built"), int((read("tries") or ["0"])[0])

    WHOLE = ("index.json.gz", "current.json.gz", "history.json.gz", "state.json.gz")

    def test_all_there(self):
        self.assertEqual(self.run_script([self.WHOLE]), (0, ["current.json.gz", "history.json.gz", "index.json.gz", "learned.json", "scorecard.json.gz"], 1))

    def test_nothing_learned_stops_nothing(self):
        self.assertEqual(self.run_script([self.WHOLE], learned=False), (0, ["current.json.gz", "history.json.gz", "index.json.gz", "scorecard.json.gz"], 1))
        self.assertEqual(self.run_script([self.WHOLE], scored=False), (0, ["current.json.gz", "history.json.gz", "index.json.gz", "learned.json"], 1), "nor do the bargains' results")

    def test_a_download_while_the_hour_is_published_is_asked_again(self):
        """The collector replaces its files every hour: for a while one of
        them is not on the release (market.yml, "Publish the files")."""
        code, built, tries = self.run_script([("index.json.gz", "current.json.gz"), (), self.WHOLE])
        self.assertEqual((code, built, tries), (0, ["current.json.gz", "history.json.gz", "index.json.gz", "learned.json", "scorecard.json.gz"], 3))

    def test_without_the_files_there_is_no_release(self):
        code, built, tries = self.run_script([("index.json.gz", "current.json.gz")])
        self.assertNotEqual(code, 0)
        self.assertIsNone(built)
        self.assertLessEqual(tries, 6)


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


class News(unittest.TestCase):
    """The project's first page, CurseForge's text and the site say what is
    new in the version of the code, not in one of months ago."""

    def text(self, name):
        with open(os.path.join(ROOT, name), encoding="utf-8") as f:
            return f.read()

    def test_what_is_new_is_this_version(self):
        version = re.search(r'^version = "(\d+\.\d+)\.', self.text("Cargo.toml"), re.M).group(1)
        for name, words in (("README.md", r"^## New in ([\d.]+)"), ("docs/CURSEFORGE.md", r"^## New in ([\d.]+)"),
                            ("site/content.py", r'"addon_new_title": "(?:New in|Novità della) (\d+\.\d+)')):
            with self.subTest(name):
                self.assertEqual(set(re.findall(words, self.text(name), re.M)), {version})


class ForksRuns(unittest.TestCase):
    def test_a_forks_run_starts_and_stops_nothing(self):
        """A pull request from a fork can bring a workflow called "Release":
        its runs start ours, which must do nothing, nor cancel anything."""
        ours = "github.event.workflow_run.head_repository.full_name"
        started = [n for n in sorted(os.listdir(os.path.join(ROOT, ".github", "workflows"))) if re.search(r"^  workflow_run:", workflow(n), re.M)]
        self.assertEqual(started, ["discord.yml", "release-retry.yml", "site.yml"])
        for name in started:
            text = workflow(name)
            jobs = re.split(r"^  (?=[a-z-]+:$)", text[re.search(r"^jobs:\n", text, re.M).end():], flags=re.M)[1:]
            self.assertTrue(jobs)
            for job in jobs:
                cond = re.search(r"^    if: (?:>-\n((?:      .*\n)+)|(.*))", job, re.M)
                needs = re.search(r"^    needs: ", job, re.M)
                self.assertTrue(needs or cond, f"{name}: {job[:30]!r} runs for anybody")
                if cond and "workflow_run" in cond.group(0):
                    self.assertIn(f"{ours} == github.repository", cond.group(0), name)
            group = re.search(r"^  group: (.*)$", text, re.M)
            if "cancel-in-progress: true" in text:
                self.assertIn(f"{ours} != github.repository && github.run_id", group.group(1), name)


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
        self.assertEqual(re.findall(r"scripts/market-upload\.sh (\S+)", text), ["learned.json"])
        self.assertNotIn("gh release upload", text)


class MarketFiles(unittest.TestCase):
    """What the market data's release keeps between one run and the next."""

    def upload(self, files, errors):
        """scripts/market-upload.sh with a gh that answers an error at the
        calls numbered in `errors`, after the delete as GitHub did: (exit
        code, what the release holds, calls)."""
        with tempfile.TemporaryDirectory() as folder:
            bin_, store = os.path.join(folder, "bin"), os.path.join(folder, "store")
            os.mkdir(bin_), os.mkdir(store)
            for name in ("gh", "sleep"):
                with open(os.path.join(bin_, name), "w", encoding="utf-8") as f:
                    f.write("#!/bin/sh\n" + ("exit 0\n" if name == "sleep" else f"""n=$(($(cat "{folder}/n" 2>/dev/null || echo 0) + 1)); echo $n > "{folder}/n"
[ "$1 $2 $3 $4 $5 $6" = "release upload market-data --repo a/b --clobber" ] || exit 9
rm -f "{store}/$(basename "$7")"
case " {' '.join(map(str, errors))} " in *" $n "*) echo "HTTP 500" >&2; exit 1;; esac
cp "$7" "{store}/"
"""))
                os.chmod(os.path.join(bin_, name), 0o755)
            paths = []
            for name, text in files.items():
                paths.append(os.path.join(folder, name))
                with open(paths[-1], "w", encoding="utf-8") as f:
                    f.write(text)
                with open(os.path.join(store, name), "w", encoding="utf-8") as f:
                    f.write("old")
            env = {**os.environ, "PATH": bin_ + os.pathsep + os.environ["PATH"], "GITHUB_REPOSITORY": "a/b"}
            env.pop("TAG", None)
            r = subprocess.run(["bash", os.path.join(ROOT, "scripts", "market-upload.sh"), *paths], env=env, capture_output=True, text=True, encoding="utf-8")
            held = {n: read(os.path.join(store, n)) for n in sorted(os.listdir(store))}
            return r.returncode, held, int(read(os.path.join(folder, "n"), "0"))

    def test_an_error_after_the_delete_loses_nothing(self):
        files = {"a.gz": "new a", "b.gz": "new b"}
        self.assertEqual(self.upload(files, []), (0, files, 2))
        self.assertEqual(self.upload(files, [1, 2, 4]), (0, files, 5))

    def test_a_first_copy_that_never_goes_up_leaves_the_second(self):
        code, held, calls = self.upload({"scorecard.json.gz": "new", "scorecard-copy.json.gz": "new"}, [1, 2, 3, 4, 5])
        self.assertEqual((code, held, calls), (1, {"scorecard-copy.json.gz": "old"}, 5))

    def test_a_file_not_made_takes_no_place(self):
        self.assertEqual(self.upload({"a.gz": ""}, []), (1, {"a.gz": "old"}, 0))

    def test_every_file_goes_up_this_way(self):
        for name in ("market.yml", "site.yml", "learned.yml"):
            self.assertNotIn("gh release upload", workflow(name), name)
        self.assertIn('scripts/market-upload.sh "$SCORECARD" scorecard-copy.json.gz', workflow("site.yml"))

    def test_what_cannot_be_made_again_goes_up_twice(self):
        """Each copy after its file, and the older copy put there by hand goes
        only once they are up."""
        text = workflow("market.yml")
        up = text[text.index("name: Publish the files"):text.index("name: The older copy, once used")]
        order = [up.index(f"out/{n}.json.gz") for n in ("history", "state", "history-copy", "state-copy")]
        self.assertEqual(order, sorted(order))
        self.assertIn("--pattern '*.json.gz' --pattern older-prices.dat", text)
        self.assertEqual(text.count("delete-asset"), 1)

    def scorecard(self, held, broken=()):
        """Which record a build starts from: the steps of site.yml, with a
        release that holds `held` and cannot send those of `broken`."""
        script = re.search(r"\n( *record\(\) \{\n.*?\n            fi\n)", workflow("site.yml"), re.S).group(1)
        with tempfile.TemporaryDirectory() as folder:
            os.mkdir(os.path.join(folder, "bin")), os.mkdir(os.path.join(folder, "market"))
            with open(os.path.join(folder, "bin", "gh"), "w", encoding="utf-8") as f:
                f.write(f"""#!/bin/sh
if [ "$2" = view ]; then printf '%s\\n' {' '.join(held) or '""'}; exit 0; fi
for last; do :; done
for h in {' '.join(h for h in held if h not in broken) or 'none'}; do [ "$h" = "$last" ] && echo "$h" > "market/$h" && exit 0; done
exit 1
""")
            with open(os.path.join(folder, "bin", "curl"), "w", encoding="utf-8") as f:
                f.write("#!/bin/sh\nexit 1\n")
            with open(os.path.join(folder, "bin", "sleep"), "w", encoding="utf-8") as f:
                f.write("#!/bin/sh\n")
            for name in ("gh", "curl", "sleep"):
                os.chmod(os.path.join(folder, "bin", name), 0o755)
            out = os.path.join(folder, "out")
            open(out, "w").close()
            env = {**os.environ, "PATH": os.path.join(folder, "bin") + os.pathsep + os.environ["PATH"], "GITHUB_REPOSITORY": "a/b", "GITHUB_OUTPUT": out, "SITE_URL": "x/"}
            r = subprocess.run(["bash", "-c", "set -e\n" + script], cwd=folder, env=env, capture_output=True, text=True, encoding="utf-8")
            self.assertEqual(r.returncode, 0, r.stderr)
            return read(os.path.join(folder, "market", "scorecard.json.gz")).strip() or None, "scorecard=" in read(out)

    def test_the_scorecards_record_is_never_started_again_by_mistake(self):
        one, two = "scorecard.json.gz", "scorecard-copy.json.gz"
        self.assertEqual(self.scorecard([one, two, "index.json.gz"]), (one, True))
        self.assertEqual(self.scorecard([two, "index.json.gz"]), (two, True), "the first was lost: the second")
        self.assertEqual(self.scorecard(["index.json.gz"]), (None, True), "neither: it starts here")
        self.assertEqual(self.scorecard([one, two], broken=[one]), (two, True), "there but not read: the second, put back in both places")
        self.assertEqual(self.scorecard([one, two], broken=[one, two]), (None, False), "neither read: nothing is put back")
        self.assertEqual(self.scorecard([one, "index.json.gz"], broken=[one]), (None, False))
        self.assertEqual(self.scorecard([two], broken=[two]), (None, False))


if __name__ == "__main__":
    unittest.main()
