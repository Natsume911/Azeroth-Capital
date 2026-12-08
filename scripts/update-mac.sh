#!/bin/bash
# Azeroth Capital: installs the latest build on this Mac.
#
#   bash "/Applications/Azeroth Capital.app/Contents/Resources/update-mac.sh"
#
# The app itself shows this command in Settings, with a Copy button.
#
# Downloads the macOS build of the newest green CI run on main with GitHub
# CLI (GitHub asks for a sign-in to download build artifacts: `gh auth login` once), checks it, quits
# the app, replaces it and opens it again. Your data lives outside the app
# (~/Library/Containers/com.natsume911.AzerothCapital) and stays.
#
# Before anything is installed, the archive must prove where it comes from:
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
# recognises every update. If that fails, the CI signature is kept.
#
# Options (for testing): --zip FILE (skip the download and the provenance
# check), --dest APP, --no-open, --force, --verify-only (with --zip: check
# the file's provenance and stop). AC_KEYCHAIN / AC_KEYCHAIN_PASSWORD:
# keychain for the signing identity (default: the login keychain).
set -euo pipefail

REPO="Natsume911/Azeroth-Capital"
WORKFLOW="ci.yml"
ARTIFACT="AzerothCapital-macOS"
BUNDLE_ID="com.natsume911.AzerothCapital"
APP_NAME="Azeroth Capital.app"
IDENTITY_NAME="Azeroth Capital Local Signing"

say() { printf '%s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || fail "this script updates the macOS app and must run on a Mac."

ZIP=""
DEST=""
OPEN=1
FORCE=0
VERIFY_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --zip) ZIP="$2"; shift 2 ;;
    --dest) DEST="$2"; shift 2 ;;
    --no-open) OPEN=0; shift ;;
    --force) FORCE=1; shift ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done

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

# ---------------------------------------------------------------- download
if [[ -z "$ZIP" ]]; then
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
  done < <(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?branch=main&event=push&status=success&per_page=10" \
             --jq ".workflow_runs[] | select(.head_repository.full_name == \"$REPO\" and .event == \"push\") | \"\(.id) \(.run_number) \(.head_sha[0:7])\"")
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
[[ -f "$ZIP" ]] || fail "archive not found: $ZIP"

# ------------------------------------------------------------------ checks
ditto -x -k "$ZIP" "$TMP/new"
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
if [[ $FORCE == 0 && -d "$DEST" ]]; then
  OLD_BUILD="$(plist "$DEST" CFBundleVersion)"
  if [[ "$NEW_BUILD" =~ ^[0-9]+$ && "$OLD_BUILD" =~ ^[0-9]+$ && "$NEW_BUILD" -lt "$OLD_BUILD" ]]; then
    fail "the archive holds build $NEW_BUILD, older than the installed $OLD_BUILD. Nothing was installed (--force to go back on purpose)."
  fi
fi
xattr -dr com.apple.quarantine "$NEW" 2>/dev/null || true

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

mkdir -p "$TMP/signed"
ditto "$NEW" "$TMP/signed/$APP_NAME"
if local_sign "$TMP/signed/$APP_NAME"; then
  NEW="$TMP/signed/$APP_NAME"
else
  say "Note: local signing failed, keeping the build's own signature (the Keychain may ask for permission again)."
  if [[ -s "$SIGN_LOG" ]]; then sed 's/^/  /' "$SIGN_LOG" | tail -5; fi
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
