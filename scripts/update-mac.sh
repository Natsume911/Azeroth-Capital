#!/bin/bash
# Azeroth Capital: installs the latest version on this Mac.
#
#   bash "/Applications/Azeroth Capital.app/Contents/Resources/update-mac.sh"
#
# The app itself shows this command when a new version is out, with a Copy
# button. The sandboxed app cannot replace itself, and a disk image it
# downloads is quarantined, so macOS refuses to open the app copied from
# it; a file this script downloads with curl is not, so the new version
# opens at once.
#
# By default it installs the latest published release: it reads the
# release's SHA256SUMS.txt, downloads the disk image named there for this
# Mac (AzerothCapital-<version>.dmg on Apple silicon,
# AzerothCapital-<version>-intel.dmg on an Intel Mac), checks its
# SHA-256 against that list (as the app's own update check does), copies
# the app out of it, quits the app, replaces it and opens it again. Your
# data lives outside the app
# (~/Library/Containers/com.natsume911.AzerothCapital) and stays.
#
# --ci installs instead the macOS build of the newest green CI run on main
# (a test build) with GitHub CLI (GitHub asks for a sign-in to download
# build artifacts: `gh auth login` once). On an Intel Mac that is the
# newest Intel build, made when the CI workflow is run by hand.
#
# Before a test build is installed, the archive must prove where it comes from:
# for every build of main, GitHub keeps a signed statement (build
# provenance) that those exact bytes were built by this repository's CI
# workflow. An archive without one is refused. The code signature is checked
# too, but that alone only says the app was not altered after signing, not
# who built it.
#
# CI builds are signed ad hoc, so to the Keychain every build looks like a
# different app and it asks again for the saved credentials. The script
# re-signs each build with one certificate that exists only in this Mac's
# login keychain, created on first use: from then on the Keychain
# recognises every update. If that fails, the CI signature is kept. A
# release signed with the project's Developer ID (and notarized by Apple,
# docs/SIGNING.md) keeps its own signature: Gatekeeper must accept it as it
# is, or nothing is installed.
#
# Going back: --version X installs release X even when it is older than the
# one installed, checked the same way; --previous installs the newest
# release older than the one installed. For when a new version does not
# start: the app's own way back (Settings › About, or the question it asks
# at launch) also sets your data back to the copy taken before the update
# when the older version cannot read it; this script cannot reach the
# app's data, and the older app offers that copy itself when it opens
# (0.15.0 and later).
#
# A release's disk image must also prove where it comes from, when GitHub
# CLI is installed and signed in: the release workflow records a
# build-provenance statement for it (as CI does for test builds), checked
# with `gh attestation verify` against the exact identity of the release
# workflow for that version's tag. Without GitHub CLI the checksum is the
# only check, and the script says so.
#
# Options: --ci (the latest test build), --version X (release X, older or
# not), --previous (the release before the installed one), --no-provenance
# (a release on its checksum alone, e.g. one whose statement could not be
# made), --dmg FILE (a release's disk image already on disk, for testing: no
# download, checksum or provenance check), --zip FILE (a test build's
# archive, for testing: no download or provenance check), --dest APP,
# --no-open, --force, --verify-only (with --zip: check the file's provenance
# and stop). AC_KEYCHAIN / AC_KEYCHAIN_PASSWORD: keychain for the signing
# identity (default: the login keychain).
set -euo pipefail

REPO="Natsume911/Azeroth-Capital"
WORKFLOW="ci.yml"
ARTIFACT="AzerothCapital-macOS"
# This Mac's processor: an Intel Mac takes the Intel build. A shell under
# Rosetta on Apple silicon reports x86_64 but is translated: Apple silicon.
INTEL=0
if [[ "$(uname -m)" == "x86_64" && "$(sysctl -in sysctl.proc_translated 2>/dev/null || echo 0)" != "1" ]]; then INTEL=1; fi
DMG_SUFFIX=""
CI_EVENT="push"
if [[ $INTEL == 1 ]]; then
  DMG_SUFFIX="-intel"
  ARTIFACT="AzerothCapital-macOS-intel"
  # Intel test builds are made when the CI workflow is run by hand.
  CI_EVENT="workflow_dispatch"
fi
BUNDLE_ID="com.natsume911.AzerothCapital"
APP_NAME="Azeroth Capital.app"
IDENTITY_NAME="Azeroth Capital Local Signing"

# A variable right before a letter that is not plain ASCII, "…" included, is
# written ${NAME}: in a Mac's bash (3.2) and a UTF-8 terminal the first byte
# of such a letter counts as part of the name, and the script stops with
# "unbound variable" (scripts/test_update_mac.py looks for it).
say() { printf '%s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || fail "this script updates the macOS app and must run on a Mac."

ZIP=""
DMG=""
CI=0
PROVENANCE=1
DEST=""
OPEN=1
FORCE=0
VERIFY_ONLY=0
WANTED=""
PREVIOUS=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) WANTED="${2#v}"; shift 2 ;;
    --previous) PREVIOUS=1; shift ;;
    --zip) ZIP="$2"; CI=1; shift 2 ;;
    --dmg) DMG="$2"; shift 2 ;;
    --ci) CI=1; shift ;;
    --no-provenance) PROVENANCE=0; shift ;;
    --dest) DEST="$2"; shift 2 ;;
    --no-open) OPEN=0; shift ;;
    --force) FORCE=1; shift ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    -h|--help) sed -n '2,66p' "$0"; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done

if [[ $CI == 1 && ( -n "$WANTED" || $PREVIOUS == 1 ) ]]; then
  fail "--version and --previous install releases; --ci and --zip install test builds."
fi

# Run from inside the app: update that copy of the app.
if [[ -z "$DEST" ]]; then
  case "$0" in
    *"/$APP_NAME/Contents/Resources/"*) DEST="${0%%/Contents/Resources/*}" ;;
    *) DEST="/Applications/$APP_NAME" ;;
  esac
fi

TMP="$(mktemp -d -t azerothcapital-update)"
trap 'rm -rf "$TMP"' EXIT

plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }

# Fails unless GitHub holds a build-provenance statement for these exact
# bytes, signed by this repository's CI workflow running on main (the exact
# identity, not a prefix: a workflow of another branch or file is refused),
# on GitHub's own runners. With a run id, the statement must also be that
# run's.
provenance() {
  command -v gh >/dev/null 2>&1 || fail "GitHub CLI is needed to check where the build comes from."
  gh attestation verify --help >/dev/null 2>&1 \
    || fail "this GitHub CLI is too old to check where the build comes from. Update it (brew upgrade gh) and run this command again."
  if ! gh attestation verify "$1" -R "$REPO" --cert-identity "https://github.com/$REPO/.github/workflows/$WORKFLOW@refs/heads/main" \
      --deny-self-hosted-runners --format json --jq '.[].verificationResult.signature.certificate.runInvocationURI' \
      > "$TMP/provenance.out" 2> "$TMP/provenance.log"; then
    sed 's/^/  /' "$TMP/provenance.log" >&2 || true
    fail "this archive is not a build made by the project's own CI ($REPO). Nothing was installed."
  fi
  # The run the statement names, when this CLI reports it.
  if [[ -n "${2:-}" ]] && grep -q "/actions/runs/" "$TMP/provenance.out" && ! grep -q "/actions/runs/$2/" "$TMP/provenance.out"; then
    fail "this archive's provenance is not from the build chosen ($2). Nothing was installed."
  fi
}

if [[ $VERIFY_ONLY == 1 ]]; then
  [[ -f "$ZIP" ]] || fail "--verify-only needs --zip FILE."
  provenance "$ZIP"
  say "Provenance verified: built by the CI of $REPO."
  exit 0
fi

# A version as a number that sorts: 0.8.0 -> 800, 1.2.10 -> 1002010.
version_number() {
  local IFS=. a b c
  read -r a b c <<< "$1"
  [[ "${a:-}" =~ ^[0-9]+$ && "${b:-0}" =~ ^[0-9]+$ && "${c:-0}" =~ ^[0-9]+$ ]] || { echo 0; return; }
  echo $(( a * 1000000 + ${b:-0} * 1000 + ${c:-0} ))
}

# A release's disk image: GitHub's statement that the release workflow of
# this repository built these exact bytes for that version's tag. Without
# GitHub CLI (or signed out), said and skipped: the checksum stands alone.
release_provenance() {
  if ! command -v gh >/dev/null 2>&1 || ! gh auth status -h github.com >/dev/null 2>&1 || ! gh attestation verify --help >/dev/null 2>&1; then
    say "Note: checked against the release's checksums only. To check where it was built too: brew install gh, then gh auth login."
    return 0
  fi
  if ! gh attestation verify "$1" -R "$REPO" \
      --cert-identity "https://github.com/$REPO/.github/workflows/release.yml@refs/tags/v$2" \
      --deny-self-hosted-runners > "$TMP/provenance.out" 2> "$TMP/provenance.log"; then
    sed 's/^/  /' "$TMP/provenance.log" >&2 || true
    fail "this disk image has no statement that the project's release workflow built it for v$2. Nothing was installed (--no-provenance installs it on the checksum alone)."
  fi
  say "Provenance verified: built by the release workflow of $REPO for v$2."
}

# ------------------------------------------------------- release (default)
RELEASE_VERSION=""
if [[ $CI == 0 ]]; then
  BASE="https://github.com/$REPO/releases/latest/download"
  INSTALLED_VERSION=""
  if [[ -d "$DEST" ]]; then INSTALLED_VERSION="$(plist "$DEST" CFBundleShortVersionString)"; fi
  # Going back: the release before the installed one, from the list of
  # releases (published ones only: GitHub lists no drafts to anyone else).
  if [[ $PREVIOUS == 1 ]]; then
    [[ -n "$INSTALLED_VERSION" ]] || fail "no app at $DEST: --previous goes back from the version installed."
    say "Looking for the version before ${INSTALLED_VERSION}…"
    curl -fsSL --retry 2 "https://api.github.com/repos/$REPO/releases?per_page=50" -o "$TMP/releases.json" \
      || fail "cannot reach GitHub's releases: check the connection and try again."
    BEST=0
    for tag in $(grep -oE '"tag_name": *"v[0-9]+\.[0-9]+\.[0-9]+"' "$TMP/releases.json" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+'); do
      n="$(version_number "$tag")"
      if (( n < $(version_number "$INSTALLED_VERSION") && n > BEST )); then BEST="$n"; WANTED="$tag"; fi
    done
    [[ -n "$WANTED" ]] || fail "no release older than $INSTALLED_VERSION was found."
  fi
  if [[ -n "$WANTED" ]]; then
    [[ "$WANTED" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "not a version: $WANTED (for example --version 0.15.0)."
    BASE="https://github.com/$REPO/releases/download/v$WANTED"
    # Going back on purpose: an older version is what was asked for.
    FORCE=1
  fi
  if [[ -z "$DMG" ]]; then
    if [[ -n "$WANTED" ]]; then
      say "Looking for version ${WANTED}…"
      curl -fsSL --retry 2 -o "$TMP/SHA256SUMS.txt" "$BASE/SHA256SUMS.txt" \
        || fail "version $WANTED has no release with disk images for the Mac (or GitHub cannot be reached)."
    else
      say "Looking for the latest version…"
      if ! curl -fsSL --retry 2 -o "$TMP/SHA256SUMS.txt" "$BASE/SHA256SUMS.txt"; then
        # The latest release is out but its files are still being built (it
        # takes about half an hour): wait for them, up to an hour. Or GitHub
        # cannot be reached.
        curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null | grep -q '"tag_name"' \
          || fail "cannot reach GitHub's releases: check the connection and try again."
        say "The latest version has just been published and GitHub is still building its files (about half an hour): waiting for them. Ctrl+C stops."
        WAITED=0
        until curl -fsSL -o "$TMP/SHA256SUMS.txt" "$BASE/SHA256SUMS.txt" 2>/dev/null; do
          if [[ $WAITED -ge 60 ]]; then fail "the latest version's files are still not there after an hour: try again later."; fi
          sleep 60
          WAITED=$((WAITED + 1))
          if [[ $((WAITED % 5)) -eq 0 ]]; then say "Still being built… ($WAITED minutes)"; fi
        done
      fi
    fi
    LINE="$(grep -E "^[0-9a-f]{64}  AzerothCapital-[0-9]+\.[0-9]+\.[0-9]+${DMG_SUFFIX}\.dmg\$" "$TMP/SHA256SUMS.txt" | head -1)"
    if [[ -n "$WANTED" && "$LINE" != *"AzerothCapital-${WANTED}${DMG_SUFFIX}.dmg" ]]; then
      fail "the release of $WANTED lists no disk image of $WANTED for this Mac."
    fi
    if [[ -z "$LINE" ]]; then
      [[ $INTEL == 1 ]] && fail "the latest release lists no disk image for Intel Macs (they have one from 0.14.3)."
      fail "the latest release lists no disk image for the Mac."
    fi
    SUM="${LINE%% *}"
    NAME="${LINE##* }"
    RELEASE_VERSION="${NAME#AzerothCapital-}"
    RELEASE_VERSION="${RELEASE_VERSION%.dmg}"
    RELEASE_VERSION="${RELEASE_VERSION%-intel}"
    if [[ -n "$INSTALLED_VERSION" && $FORCE == 0 ]] \
        && (( $(version_number "$INSTALLED_VERSION") >= $(version_number "$RELEASE_VERSION") )); then
      say "You already have the latest version ($INSTALLED_VERSION)."
      if (( $(version_number "$INSTALLED_VERSION") == $(version_number "$RELEASE_VERSION") )); then
        say "(If it is a test build, --version $RELEASE_VERSION puts the release in its place.)"
      fi
      exit 0
    fi
    say "Downloading Azeroth Capital ${RELEASE_VERSION}…"
    curl -fL --retry 2 --progress-bar -o "$TMP/$NAME" "$BASE/$NAME" || fail "the download failed: try again."
    [[ "$(shasum -a 256 "$TMP/$NAME" | awk '{ print $1 }')" == "$SUM" ]] \
      || fail "the downloaded disk image does not match the release's checksum. Nothing was installed."
    say "Checksum verified."
    DMG="$TMP/$NAME"
    if [[ $PROVENANCE == 1 ]]; then release_provenance "$DMG" "$RELEASE_VERSION"; fi
  else
    say "Note: a disk image given by hand is not checked (testing option)."
  fi
  [[ -f "$DMG" ]] || fail "disk image not found: $DMG"
  mkdir -p "$TMP/mnt" "$TMP/new"
  hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$TMP/mnt" "$DMG" >/dev/null \
    || fail "cannot open the disk image."
  ditto "$TMP/mnt/$APP_NAME" "$TMP/new/$APP_NAME" || { hdiutil detach "$TMP/mnt" -quiet || true; fail "the disk image does not contain $APP_NAME."; }
  hdiutil detach "$TMP/mnt" -quiet || hdiutil detach "$TMP/mnt" -force -quiet || true
  if [[ -z "$RELEASE_VERSION" ]]; then RELEASE_VERSION="$(plist "$TMP/new/$APP_NAME" CFBundleShortVersionString)"; fi
fi

# ---------------------------------------------------------------- download
if [[ $CI == 1 && -z "$ZIP" ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    say "GitHub CLI is needed (one-time setup):"
    say "  brew install gh        (or the installer from https://cli.github.com)"
    say "  gh auth login          (sign in with your GitHub account)"
    say "Then run this command again."
    exit 1
  fi
  if ! gh auth status -h github.com >/dev/null 2>&1; then
    say "Sign in to GitHub (only once):"
    gh auth login -h github.com -w
  fi

  say "Looking for the latest verified build…"
  RUN=""
  while read -r id number sha; do
    [[ -n "$id" ]] || continue
    has="$(gh api "repos/$REPO/actions/runs/$id/artifacts" --jq ".artifacts[] | select(.name == \"$ARTIFACT\" and .expired == false) | .id" 2>/dev/null | head -1)"
    if [[ -n "$has" ]]; then RUN="$id"; RUN_NUMBER="$number"; RUN_SHA="$sha"; break; fi
  # Only pushes to this repository's own main: a pull request from a fork
  # whose branch is also called "main" is not a build of main.
  done < <(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?branch=main&event=$CI_EVENT&status=success&per_page=10" \
             --jq ".workflow_runs[] | select(.head_repository.full_name == \"$REPO\" and .event == \"$CI_EVENT\") | \"\(.id) \(.run_number) \(.head_sha[0:7])\"")
  [[ -n "$RUN" ]] || fail "no build available on GitHub (builds are kept for 14 days)."

  INSTALLED=""
  if [[ -d "$DEST" ]]; then INSTALLED="$(plist "$DEST" CFBundleVersion)"; fi
  if [[ "$INSTALLED" == "$RUN_NUMBER" && $FORCE == 0 ]]; then
    say "You already have the latest version (build $RUN_NUMBER, $RUN_SHA)."
    exit 0
  fi
  say "Downloading build $RUN_NUMBER ($RUN_SHA)…"
  gh run download "$RUN" -R "$REPO" -n "$ARTIFACT" -D "$TMP/download"
  ZIP="$TMP/download/$ARTIFACT.zip"
  [[ -f "$ZIP" ]] || fail "archive not found: $ZIP"
  say "Checking where the build comes from…"
  provenance "$ZIP" "$RUN"
fi
if [[ $CI == 1 ]]; then
  [[ -f "$ZIP" ]] || fail "archive not found: $ZIP"
  ditto -x -k "$ZIP" "$TMP/new"
fi

# ------------------------------------------------------------------ checks
NEW="$TMP/new/$APP_NAME"
[[ -d "$NEW" ]] || fail "the archive does not contain $APP_NAME."
[[ "$(plist "$NEW" CFBundleIdentifier)" == "$BUNDLE_ID" ]] || fail "the archive does not contain Azeroth Capital."
codesign --verify --strict "$NEW" || fail "the downloaded build's signature is not valid."
# The build number is the CI run's: the archive must be the build chosen,
# and never older than the one installed (a genuine old build re-uploaded
# elsewhere would otherwise take the app back to it).
NEW_BUILD="$(plist "$NEW" CFBundleVersion)"
if [[ -n "${RUN_NUMBER:-}" && "$NEW_BUILD" != "$RUN_NUMBER" ]]; then
  fail "the archive holds build $NEW_BUILD, not the build chosen ($RUN_NUMBER). Nothing was installed."
fi
# A release must be the version its file is named after and never older
# than the one installed; a test build is ordered by its build number.
if [[ $CI == 0 ]]; then
  [[ "$(plist "$NEW" CFBundleShortVersionString)" == "$RELEASE_VERSION" ]] \
    || fail "the disk image holds version $(plist "$NEW" CFBundleShortVersionString), not $RELEASE_VERSION. Nothing was installed."
  OLD_VERSION=""
  if [[ -d "$DEST" ]]; then OLD_VERSION="$(plist "$DEST" CFBundleShortVersionString)"; fi
  if [[ $FORCE == 0 && -n "$OLD_VERSION" ]] && (( $(version_number "$RELEASE_VERSION") < $(version_number "$OLD_VERSION") )); then
    fail "version $RELEASE_VERSION is older than the installed $OLD_VERSION. Nothing was installed (--force to go back on purpose)."
  fi
elif [[ $FORCE == 0 && -d "$DEST" ]]; then
  OLD_BUILD="$(plist "$DEST" CFBundleVersion)"
  if [[ "$NEW_BUILD" =~ ^[0-9]+$ && "$OLD_BUILD" =~ ^[0-9]+$ && "$NEW_BUILD" -lt "$OLD_BUILD" ]]; then
    fail "the archive holds build $NEW_BUILD, older than the installed $OLD_BUILD. Nothing was installed (--force to go back on purpose)."
  fi
fi
xattr -dr com.apple.quarantine "$NEW" 2>/dev/null || true

# A release signed with the project's Developer ID keeps that signature (the
# same to the Keychain from one version to the next): Gatekeeper's own check
# must accept it, which also says Apple notarized it.
DEVELOPER_ID=0
if codesign -dvv "$NEW" 2>&1 | grep -q "^Authority=Developer ID Application:"; then
  DEVELOPER_ID=1
  spctl --assess --type execute "$NEW" 2>"$TMP/spctl.log" || {
    sed 's/^/  /' "$TMP/spctl.log" >&2 || true
    fail "macOS's Gatekeeper refuses this build's signature. Nothing was installed."
  }
  say "Signature verified: Developer ID, notarized by Apple."
fi

# ------------------------------------------------- stable local signature
KEYCHAIN="${AC_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

identity_hash() {
  security find-certificate -c "$IDENTITY_NAME" -Z "$KEYCHAIN" 2>/dev/null | awk '/SHA-1 hash:/ { print $NF; exit }'
}

create_identity() {
  local dir="$TMP/identity" pass
  mkdir -p "$dir"
  pass="$(/usr/bin/openssl rand -hex 16)"
  cat > "$dir/req.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
[dn]
CN = $IDENTITY_NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
  # The system's LibreSSL: its PKCS#12 encoding is the one `security` reads.
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$dir/req.cnf" -extensions ext \
    -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$dir/key.pem" -in "$dir/cert.pem" -name "$IDENTITY_NAME" \
    -out "$dir/id.p12" -passout "pass:$pass"
  # Only codesign may use the key without asking.
  security import "$dir/id.p12" -k "$KEYCHAIN" -f pkcs12 -P "$pass" -T /usr/bin/codesign >/dev/null
  if [[ -n "${AC_KEYCHAIN_PASSWORD:-}" ]]; then
    security set-key-partition-list -S apple-tool:,apple: -s -k "$AC_KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
  fi
  rm -f "$dir/key.pem" "$dir/id.p12"
}

SIGN_LOG="$TMP/sign.log"

local_sign() {
  local app="$1" hash
  hash="$(identity_hash)"
  if [[ -z "$hash" ]]; then
    say "Creating this Mac's signing certificate (only once)…"
    create_identity >> "$SIGN_LOG" 2>&1 || return 1
    hash="$(identity_hash)"
    [[ -n "$hash" ]] || { echo "certificate not found in $KEYCHAIN" >> "$SIGN_LOG"; return 1; }
  fi
  codesign -d --entitlements - --xml "$app" > "$TMP/entitlements.plist" 2>> "$SIGN_LOG" || return 1
  grep -q "com.apple.security.app-sandbox" "$TMP/entitlements.plist" || { echo "entitlements missing" >> "$SIGN_LOG"; return 1; }
  # codesign looks for the identity in the keychain search list, where the
  # login keychain always is (a --keychain outside that list is ignored).
  codesign --force --options runtime --timestamp=none --entitlements "$TMP/entitlements.plist" \
    --sign "$hash" "$app" >> "$SIGN_LOG" 2>&1 || return 1
  codesign --verify --strict "$app" >> "$SIGN_LOG" 2>&1 || return 1
  codesign -d --entitlements - --xml "$app" 2>> "$SIGN_LOG" | grep -q "com.apple.security.app-sandbox"
}

if [[ $DEVELOPER_ID == 0 ]]; then
  mkdir -p "$TMP/signed"
  ditto "$NEW" "$TMP/signed/$APP_NAME"
  if local_sign "$TMP/signed/$APP_NAME"; then
    NEW="$TMP/signed/$APP_NAME"
  else
    say "Note: local signing failed, keeping the build's own signature (the Keychain may ask for permission again)."
    if [[ -s "$SIGN_LOG" ]]; then sed 's/^/  /' "$SIGN_LOG" | tail -5; fi
  fi
fi

# ----------------------------------------------------------------- replace
if pgrep -f "$DEST/Contents/MacOS/AzerothCapital" >/dev/null 2>&1; then
  say "Quitting Azeroth Capital…"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    pgrep -f "$DEST/Contents/MacOS/AzerothCapital" >/dev/null 2>&1 || break
    sleep 0.5
  done
  pkill -f "$DEST/Contents/MacOS/AzerothCapital" 2>/dev/null || true
fi

OLD="$DEST.previous"
rm -rf "$OLD"
if [[ -d "$DEST" ]]; then
  mv "$DEST" "$OLD" || fail "cannot replace $DEST: check the folder's permissions."
fi
if ! ditto "$NEW" "$DEST"; then
  rm -rf "$DEST"
  [[ -d "$OLD" ]] && mv "$OLD" "$DEST"
  fail "copy failed: the previous version has been restored."
fi
rm -rf "$OLD"

say "Azeroth Capital updated: $(plist "$DEST" CFBundleShortVersionString) (build $(plist "$DEST" CFBundleVersion))."
if [[ $OPEN == 1 ]]; then open "$DEST"; fi
