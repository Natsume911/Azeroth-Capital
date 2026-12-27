#!/usr/bin/env python3
"""Tests of scripts/update-mac.sh, the command a Mac player pastes into
Terminal to update the app: from the release's list to the app replaced, on
an invented release. The Mac's own tools (ditto, hdiutil, codesign…) and the
network are small stand-ins, so it runs on Linux too; CI's Mac job runs the
script for real.

  python3 -I scripts/test_update_mac.py
"""

import glob
import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPT = os.path.join(HERE, "update-mac.sh")
APP = "Azeroth Capital.app"

# $1… are the tool's own arguments; @NET@ is the folder that plays GitHub.
TOOLS = {
    "uname": '[ "$1" = -m ] && echo arm64 || echo Darwin',
    "sysctl": "echo 0",
    "mktemp": 'case "$2" in */*) exec "@MKTEMP@" "$@";; esac; exec "@MKTEMP@" -d "@NET@/../tmp.XXXXXX"',
    "PlistBuddy": 'exec "@PYTHON@" -I -c \'import plistlib,sys; print(plistlib.load(open(sys.argv[2],"rb"))[sys.argv[1].split(":")[1]])\' "$2" "$3"',
    # @NET@/curl-says-0: curl 8.14, which says 0 after a "404" when --retry is there.
    "curl": '''out=""; url=""; retry=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2;; --retry) retry=1; shift 2;; -*) shift;; *) url="$1"; shift;; esac; done
echo "$url" >> "@NET@/asked"
case "$url" in
  */releases?per_page=*) f="@NET@/releases.json";;
  */releases/latest) echo '"tag_name": "v0.21.0"'; exit 0;;
  */latest/download/*) f="@NET@/0.21.0/${url##*/}";;
  */releases/download/v*) v="${url%/*}"; f="@NET@/${v##*/v}/${url##*/}";;
esac
[ -f "$f" ] && cp "$f" "$out" && exit 0
[ -n "$retry" ] && [ -f "@NET@/curl-says-0" ] && exit 0
exit 22''',
    # @NET@/later: the files a release still being built gets meanwhile.
    "sleep": '''[ -d "@NET@/later" ] && mv "@NET@/later/"* "@NET@/0.21.0/"; exit 0''',
    # A disk image here is a text file that names the folder it "holds".
    "hdiutil": '''[ "$1" = attach ] || exit 0
while [ $# -gt 1 ]; do [ "$1" = -mountpoint ] && mnt="$2"; shift; done
cp -R "$(cat "$1")/." "$mnt/"''',
    # A tool refuses when the file @NET@/no-<tool> holds a word of its command.
    "ditto": '[ -f "@NET@/no-ditto" ] && [[ "$*" == *"$(cat "@NET@/no-ditto")"* ]] && exit 1; cp -R "$1" "$2"',
    "mv": '[ -f "@NET@/no-mv" ] && [[ "$1" == *"$(cat "@NET@/no-mv")" ]] && exit 1; exec "@MV@" "$@"',
    "codesign": 'case "$*" in *--xml*) echo com.apple.security.app-sandbox;; esac',
    "security": 'echo "SHA-1 hash: ABCD"',
    "shasum": 'exec "@PYTHON@" -I -c \'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), sys.argv[1])\' "$3"',
    "xattr": "exit 0",
    "spctl": "exit 0",
    # @NET@/running: the app is open.
    "osascript": 'rm -f "@NET@/running"',
    "pgrep": '[ -f "@NET@/running" ]',
    "pkill": "exit 1",
    "gh": "exit 1",
    "open": 'echo "$1" >> "@NET@/opened"',
}


def bundle(path, version, build):
    os.makedirs(os.path.join(path, "Contents"))
    with open(os.path.join(path, "Contents", "Info.plist"), "wb") as f:
        plistlib.dump({"CFBundleIdentifier": "com.natsume911.AzerothCapital",
                       "CFBundleShortVersionString": version, "CFBundleVersion": build}, f)


class Update(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        """The plain locale, and one in which the first byte of "…" is a
        letter: what a Mac's bash sees in a UTF-8 terminal."""
        cls.locales = tempfile.mkdtemp()
        cls.kinds = [{"LC_ALL": "C"}]
        if shutil.which("localedef"):
            subprocess.run(["localedef", "--no-archive", "-i", "en_US", "-f", "ISO-8859-1", os.path.join(cls.locales, "en_US.ISO-8859-1")],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
        letter = {"LC_ALL": "en_US.ISO-8859-1", "LOCPATH": cls.locales}
        probe = subprocess.run(["bash", "-c", b'[[ "\xe2" == [[:alpha:]] ]]'], env={**os.environ, **letter}, stderr=subprocess.DEVNULL, check=False)
        if probe.returncode == 0:
            cls.kinds.append(letter)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.locales)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = tmp.name
        self.net = os.path.join(self.tmp, "net")
        self.dest = os.path.join(self.tmp, APP)
        tools = os.path.join(self.tmp, "bin")
        os.makedirs(tools)
        for name, body in TOOLS.items():
            path = os.path.join(tools, name)
            for a, b in (("@NET@", self.net), ("@PYTHON@", shutil.which("python3")), ("@MKTEMP@", shutil.which("mktemp")), ("@MV@", shutil.which("mv"))):
                body = body.replace(a, b)
            with open(path, "w", encoding="utf-8") as f:
                f.write("#!/bin/bash\n" + body + "\n")
            os.chmod(path, 0o755)
        self.path = tools + os.pathsep + os.environ["PATH"]
        for build, version in enumerate(("0.19.0", "0.20.0", "0.21.0"), 80):
            holds = os.path.join(self.net, version, "holds")
            bundle(os.path.join(holds, APP), version, str(build))
            image = os.path.join(self.net, version, f"AzerothCapital-{version}.dmg")
            with open(image, "w", encoding="utf-8") as f:
                f.write(holds)
            with open(image, "rb") as f:
                digest = hashlib.sha256(f.read()).hexdigest()
            with open(os.path.join(self.net, version, "SHA256SUMS.txt"), "w", encoding="utf-8") as f:
                f.write(f"{'0' * 64}  AzerothCapital-{version}-intel.dmg\n{digest}  AzerothCapital-{version}.dmg\n")
        with open(os.path.join(self.net, "releases.json"), "w", encoding="utf-8") as f:
            f.write('[{"tag_name": "v0.21.0"}, {"tag_name": "v0.20.0"}, {"tag_name": "v0.19.0"}]')
        with open(SCRIPT, encoding="utf-8") as f:
            text = f.read()
        self.assertIn("/usr/libexec/PlistBuddy", text)
        self.script = os.path.join(self.tmp, "update-mac.sh")
        with open(self.script, "w", encoding="utf-8") as f:
            f.write(text.replace("/usr/libexec/PlistBuddy", "PlistBuddy"))

    def put(self, name, text):
        with open(os.path.join(self.net, name), "w", encoding="utf-8") as f:
            f.write(text)

    def lines(self, name):
        """What a stand-in wrote (`opened`, `asked`), line by line."""
        try:
            with open(os.path.join(self.net, name), encoding="utf-8") as f:
                return f.read().splitlines()
        except FileNotFoundError:
            return []

    def version(self, app):
        with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
            return plistlib.load(f)["CFBundleShortVersionString"]

    def update(self, installed, *args, running=False, script=None):
        """The version there after the command, and what it said, the same in
        every locale."""
        said = set()
        for kind in self.kinds:
            shutil.rmtree(self.dest, ignore_errors=True)
            for name in ("opened", "asked"):
                if self.lines(name):
                    os.remove(os.path.join(self.net, name))
            bundle(self.dest, installed, "277")
            if running:
                self.put("running", "")
            where = [] if script else ["--dest", self.dest]
            r = subprocess.run(["bash", script or self.script, *where, *args], env={**os.environ, **kind, "PATH": self.path},
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False)
            said.add((r.returncode, self.version(self.dest), r.stdout.decode("utf-8", "replace")))
            # Nothing is left beside the app, whatever happened.
            self.assertEqual([n for n in os.listdir(os.path.dirname(self.dest)) if n.startswith((APP + ".", "tmp.", ".azeroth"))], [])
        self.assertEqual(len(said), 1, said)
        return said.pop()

    def test_the_command_the_app_copies(self):
        code, version, said = self.update("0.20.0")
        self.assertEqual((code, version), (0, "0.21.0"), said)
        self.assertIn("Downloading Azeroth Capital 0.21.0…", said)
        self.assertIn("Checksum verified.", said)
        self.assertIn("Azeroth Capital updated: 0.21.0", said)
        self.assertEqual(self.lines("opened"), [self.dest])

    def test_one_version_and_the_one_before(self):
        code, version, said = self.update("0.21.0", "--version", "0.20.0")
        self.assertEqual((code, version), (0, "0.20.0"), said)
        code, version, said = self.update("0.21.0", "--previous")
        self.assertEqual((code, version), (0, "0.20.0"), said)
        self.assertIn("the version before 0.21.0…", said)

    def test_a_release_over_a_test_build_of_the_same_version(self):
        code, version, said = self.update("0.21.0")
        self.assertEqual((code, version), (0, "0.21.0"), said)
        self.assertIn("--version 0.21.0", said)
        self.assertNotIn("Downloading", said)
        code, _, said = self.update("0.21.0", "--version", "0.21.0")
        self.assertEqual(code, 0, said)
        with open(os.path.join(self.dest, "Contents", "Info.plist"), "rb") as f:
            self.assertEqual(plistlib.load(f)["CFBundleVersion"], "82")

    def test_a_wrong_file_leaves_the_app_as_it_is(self):
        with open(os.path.join(self.net, "0.21.0", "AzerothCapital-0.21.0.dmg"), "a", encoding="utf-8") as f:
            f.write("x")
        code, version, said = self.update("0.20.0")
        self.assertEqual((code, version), (1, "0.20.0"), said)
        self.assertIn("does not match the release's checksum", said)

    def test_a_release_without_this_macs_image_says_so(self):
        """One processor's image alone: the other's build had no Mac to run on."""
        with open(os.path.join(self.net, "0.21.0", "SHA256SUMS.txt"), "w", encoding="utf-8") as f:
            f.write(f"{'0' * 64}  AzerothCapital-0.21.0-intel.dmg\n")
        for args in ((), ("--version", "0.21.0")):
            code, version, said = self.update("0.20.0", *args, running=True)
            self.assertEqual((code, version), (1, "0.20.0"), said)
            self.assertIn("no disk image for this Mac's processor", said)
            # The app was never quit.
            self.assertEqual((self.lines("opened"), os.path.exists(os.path.join(self.net, "running"))), ([], True))

    def test_a_release_still_being_built_is_waited_for(self):
        """Its list of files is not there yet, whatever curl says of it."""
        sums = os.path.join(self.net, "0.21.0", "SHA256SUMS.txt")
        later = os.path.join(self.net, "later")
        os.makedirs(later)
        for curl in ("says 22", "says 0"):
            if curl == "says 0":
                self.put("curl-says-0", "")
            for kind in self.kinds:
                os.rename(sums, os.path.join(later, "SHA256SUMS.txt"))
                with mock.patch.object(self, "kinds", [kind]):
                    code, version, said = self.update("0.20.0")
                self.assertEqual((code, version), (0, "0.21.0"), curl + said)
                self.assertIn("still building its files", said)

    def test_a_file_that_is_not_there_is_never_taken_for_one(self):
        self.put("curl-says-0", "")
        code, version, said = self.update("0.20.0", "--version", "0.18.0")
        self.assertEqual((code, version), (1, "0.20.0"), said)
        self.assertIn("has no release with disk images", said)
        os.remove(os.path.join(self.net, "0.21.0", "AzerothCapital-0.21.0.dmg"))
        code, version, said = self.update("0.20.0")
        self.assertEqual((code, version), (1, "0.20.0"), said)
        self.assertIn("the download failed", said)

    def test_an_app_that_cannot_be_replaced_is_back_and_open(self):
        """The folder refuses the old app's move, then the new one's."""
        for refused, words in ((APP, "App Management"), (APP + ".new", "the previous one is back")):
            self.put("no-mv", refused)
            code, version, said = self.update("0.20.0", running=True)
            self.assertEqual((code, version), (1, "0.20.0"), said)
            self.assertIn(words, said)
            self.assertEqual(self.lines("opened"), [self.dest], said)

    def test_a_full_disk_stops_before_the_app_is_quit(self):
        self.put("no-ditto", APP + ".new")
        code, version, said = self.update("0.20.0", running=True)
        self.assertEqual((code, version), (1, "0.20.0"), said)
        self.assertIn("is the disk full?", said)
        self.assertNotIn("Quitting", said)
        self.assertEqual(self.lines("opened"), [])

    def test_a_stop_nobody_foresaw_says_so(self):
        """A tool that fails where the script has no words of its own."""
        with open(os.path.join(self.tmp, "bin", "mkdir"), "w", encoding="utf-8") as f:
            f.write("#!/bin/bash\nexit 1\n")
        os.chmod(os.path.join(self.tmp, "bin", "mkdir"), 0o755)
        code, version, said = self.update("0.20.0")
        self.assertEqual((code, version), (1, "0.20.0"), said)
        self.assertEqual([x for x in said.splitlines() if x.startswith("Error: ")],
                         ["Error: the update stopped before the end. The app is as it was: try again, or install it by hand from azerothcapital.com/download."])

    def test_a_place_that_cannot_be_written_is_refused_before_the_download(self):
        r = subprocess.run(["bash", self.script, "--dest", os.path.join(self.tmp, "nowhere", APP)], env={**os.environ, "PATH": self.path},
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False)
        self.assertEqual(r.returncode, 1)
        self.assertIn(b"cannot replace the app in", r.stdout)
        self.assertEqual(self.lines("asked"), [])

    def test_an_app_opened_from_downloads_goes_to_applications(self):
        """macOS runs it from a read-only copy, and the script with it."""
        copy = os.path.join(self.tmp, "AppTranslocation", "1A2B", "d", APP)
        bundle(copy, "0.20.0", "277")
        script = os.path.join(copy, "Contents", "Resources", "update-mac.sh")
        os.makedirs(os.path.dirname(script))
        with open(self.script, encoding="utf-8") as f:
            text = f.read()
        applications = os.path.join(self.tmp, "Applications")
        os.makedirs(applications)
        self.assertIn('DEST="/Applications/$APP_NAME"', text)
        with open(script, "w", encoding="utf-8") as f:
            f.write(text.replace('DEST="/Applications/$APP_NAME"', f'DEST="{applications}/$APP_NAME"'))
        self.dest = os.path.join(applications, APP)
        code, version, said = self.update("0.19.0", running=True, script=script)
        self.assertEqual((code, version, self.version(copy)), (0, "0.21.0", "0.20.0"), said)
        self.assertIn("the new version goes in Applications", said)
        self.assertEqual(self.lines("opened"), [self.dest])

    def test_an_update_cut_short_is_put_back(self):
        """The Mac went off between the two moves: only the old app is there."""
        bundle(self.dest + ".previous", "0.20.0", "277")
        r = subprocess.run(["bash", self.script, "--dest", self.dest, "--version", "0.99.0"], env={**os.environ, "PATH": self.path},
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False)
        self.assertEqual((r.returncode, self.version(self.dest)), (1, "0.20.0"), r.stdout)

    def test_an_option_without_its_value(self):
        code, version, said = self.update("0.20.0", "--version")
        self.assertEqual((code, version, said), (1, "0.20.0", "Error: --version needs a value after it.\n"))


class Names(unittest.TestCase):
    def test_no_name_runs_into_a_letter_that_is_not_ascii(self):
        """"$NAME…" is another variable to a Mac's bash: "${NAME}…"."""
        files = glob.glob(os.path.join(ROOT, "**", "*.sh"), recursive=True) + glob.glob(os.path.join(ROOT, ".github", "workflows", "*.yml"))
        files = [f for f in files if not re.search(r"/(target|node_modules|\.build|dist)/", f)]
        self.assertIn(SCRIPT, files)
        bad = []
        for path in files:
            with open(path, "rb") as f:
                for n, line in enumerate(f, 1):
                    if re.search(rb"\$[A-Za-z_][A-Za-z0-9_]*[\x80-\xff]", line):
                        bad.append(f"{os.path.relpath(path, ROOT)}:{n}")
        self.assertEqual(bad, [])


if __name__ == "__main__":
    unittest.main()
