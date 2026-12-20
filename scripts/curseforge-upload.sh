#!/usr/bin/env bash
# Uploads a packaged addon to CurseForge through its Upload API.
#
#   CF_TOKEN=… PROJECT=… scripts/curseforge-upload.sh dist/AzerothCapital-<version>.zip
#
# Environment:
#   CF_TOKEN       CurseForge API token (Account → API tokens)
#   PROJECT        the CurseForge project id
#   GAME_VERSIONS  optional, comma-separated CurseForge game version ids;
#                  without it, the version named after the TOC's interface
#                  (16001 → 1.60.1) is looked up
#   RELEASE_TYPE   optional: release (default), beta or alpha
#   DISPLAY_VERSION optional: the version the file is shown as (a beta's tag,
#                  0.17.0-beta.1); the changelog is still this version's
#                  section of CHANGELOG.md
#
# The changelog is the section of CHANGELOG.md for this version.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ZIP="${1:?usage: curseforge-upload.sh <addon zip>}"
[[ -f "$ZIP" ]] || { echo "Error: $ZIP not found" >&2; exit 1; }
: "${CF_TOKEN:?CF_TOKEN is not set}" "${PROJECT:?PROJECT is not set}"
[[ "$PROJECT" =~ ^[0-9]+$ ]] || { echo "Error: PROJECT must be the numeric project id" >&2; exit 1; }
API="https://wow.curseforge.com/api"
TOC="$ROOT/addon/AzerothCapital/AzerothCapital.toc"
VERSION="$(sed -n 's/^## Version: *//p' "$TOC" | tr -d '\r' | head -1)"
INTERFACE="$(sed -n 's/^## Interface: *//p' "$TOC" | tr -d '\r' | head -1 | cut -d, -f1 | tr -d ' ')"

ids="${GAME_VERSIONS:-}"
if [[ -z "$ids" ]]; then
  # 16001 → 1.60.1: major, then two digits of minor, then two of patch.
  name="$((INTERFACE / 10000)).$(((INTERFACE / 100) % 100)).$((INTERFACE % 100))"
  # The token goes to curl through standard input, never on its command
  # line (where other processes could read it).
  versions="$(curl -fsS -H @- "$API/game/versions" <<<"X-Api-Token: $CF_TOKEN")"
  ids="$(python3 -c '
import json, sys
name = sys.argv[1]
found = [str(v["id"]) for v in json.loads(sys.stdin.read()) if v.get("name") == name]
print(",".join(found))
' "$name" <<<"$versions")"
  if [[ -z "$ids" ]]; then
    echo "Error: no CurseForge game version named $name. Close matches:" >&2
    python3 -c '
import json, sys
major_minor = sys.argv[1].rsplit(".", 1)[0]
for v in json.loads(sys.stdin.read()):
    if str(v.get("name", "")).startswith(major_minor):
        print(f"  {v[\"id\"]}  {v[\"name\"]}")
' "$name" <<<"$versions" >&2
    echo "Set GAME_VERSIONS (repository variable CURSEFORGE_GAME_VERSION_IDS) to the right id." >&2
    exit 1
  fi
fi

changelog="$(awk -v v="## $VERSION" '$0 ~ "^## " { if (found) exit; if (index($0, v) == 1) { found = 1; next } } found' "$ROOT/CHANGELOG.md" 2>/dev/null || true)"
# A beta is built before its version's heading exists: its notes are the
# "## Unreleased" section (the site leaves that section out until release).
if [[ -z "$changelog" && -n "${DISPLAY_VERSION:-}" ]]; then
  changelog="$(awk '$0 ~ "^## " { if (found) exit; if ($0 == "## Unreleased") { found = 1; next } } found' "$ROOT/CHANGELOG.md" 2>/dev/null || true)"
fi
metadata="$(python3 -c '
import json, sys
log, version, ids, kind = sys.argv[1:5]
print(json.dumps({
    "changelog": log.strip() or f"Azeroth Capital {version}",
    "changelogType": "markdown",
    "displayName": f"Azeroth Capital {version}",
    "gameVersions": [int(x) for x in ids.split(",") if x.strip()],
    "releaseType": kind,
}))
' "$changelog" "${DISPLAY_VERSION:-$VERSION}" "$ids" "${RELEASE_TYPE:-release}")"

curl -fsS -H @- --form-string "metadata=$metadata" -F "file=@$ZIP" "$API/projects/$PROJECT/upload-file" <<<"X-Api-Token: $CF_TOKEN"
echo
echo "Uploaded $(basename "$ZIP") to CurseForge project $PROJECT."
