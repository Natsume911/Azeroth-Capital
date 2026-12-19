#!/usr/bin/env bash
# Prepares the signing and notarization of the Mac app on a GitHub runner,
# from the repository's secrets (docs/SIGNING.md). The Release workflow runs
# it only when MACOS_CERTIFICATE_P12 exists; without it the app is signed
# ad hoc, as always.
#
#   MACOS_CERTIFICATE_P12        the "Developer ID Application" certificate
#                                with its private key, exported as .p12,
#                                in base64
#   MACOS_CERTIFICATE_PASSWORD   the .p12's password
#
# and, for notarization, an App Store Connect API key (preferred):
#
#   APPLE_API_KEY_P8             the key file AuthKey_<id>.p8 (its text, or
#                                the file in base64)
#   APPLE_API_KEY_ID             its Key ID
#   APPLE_API_ISSUER_ID          the Issuer ID of the team's keys
#
# or an Apple ID with an app-specific password:
#
#   APPLE_ID, APPLE_APP_PASSWORD, APPLE_TEAM_ID
#
# The certificate goes into a keychain of its own, made here with a random
# password, and the notarization credentials into the same keychain as a
# notarytool profile. Only names reach the next steps ($GITHUB_ENV):
# CODESIGN_IDENTITY (the certificate's SHA-1) and CODESIGN_KEYCHAIN, and
# NOTARY_PROFILE and NOTARY_KEYCHAIN once notarization is set up; they are
# what scripts/build-macos.sh reads. No secret is written to a file that
# stays, to the environment or to the log.
#
#   scripts/ci-macos-signing.sh            set up
#   scripts/ci-macos-signing.sh --check    the app and the disk images in
#                                          dist/ are signed with the Developer
#                                          ID (and notarized when set up)
#   scripts/ci-macos-signing.sh --cleanup  delete the keychain
set -euo pipefail
: "${RUNNER_TEMP:?RUNNER_TEMP is not set (a GitHub runner)}"
KC="$RUNNER_TEMP/azerothcapital-signing.keychain-db"
PROFILE="azerothcapital-notary"

case "${1:-}" in
  --cleanup)
    if [[ -f "$KC" ]]; then security delete-keychain "$KC" || true; fi
    rm -f "$RUNNER_TEMP/AuthKey.p8" "$RUNNER_TEMP/certificate.p12"
    exit 0
    ;;
  --check)
    APP="dist/Azeroth Capital.app"
    codesign --verify --strict --verbose=2 "$APP"
    codesign -dvv "$APP" 2>&1 | grep -q "^Authority=Developer ID Application:" \
      || { echo "::error::The app is not signed with the Developer ID." >&2; exit 1; }
    codesign -d --entitlements - --xml "$APP" | grep -q com.apple.security.app-sandbox
    for dmg in dist/AzerothCapital-*.dmg; do
      [[ -e "$dmg" ]] || continue
      codesign --verify --verbose=2 "$dmg"
    done
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
      # Gatekeeper's own verdict, offline: the tickets are stapled.
      xcrun stapler validate "$APP"
      spctl --assess --type execute --verbose=2 "$APP"
      for dmg in dist/AzerothCapital-*.dmg; do
        [[ -e "$dmg" ]] || continue
        xcrun stapler validate "$dmg"
        spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
      done
      echo "Signed with the Developer ID and notarized."
    else
      echo "Signed with the Developer ID (not notarized)."
    fi
    exit 0
    ;;
  "") ;;
  *) echo "usage: ci-macos-signing.sh [--check|--cleanup]" >&2; exit 2 ;;
esac

: "${GITHUB_ENV:?GITHUB_ENV is not set (a GitHub runner)}"
: "${MACOS_CERTIFICATE_P12:?MACOS_CERTIFICATE_P12 is not set}" "${MACOS_CERTIFICATE_PASSWORD:?MACOS_CERTIFICATE_PASSWORD is not set}"

# A keychain of this run's own, unlocked for six hours (a notarization can
# wait in Apple's queue).
KC_PASS="$(openssl rand -hex 24)"
security create-keychain -p "$KC_PASS" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KC_PASS" "$KC"

P12="$RUNNER_TEMP/certificate.p12"
printf '%s' "$MACOS_CERTIFICATE_P12" | base64 --decode > "$P12"
# Only codesign (and security, to read it back) may use the key.
security import "$P12" -k "$KC" -f pkcs12 -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
rm -f "$P12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KC_PASS" "$KC" >/dev/null
# In the search list, where codesign looks for identities.
# shellcheck disable=SC2046
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')

IDENTITY="$(security find-identity -v -p codesigning "$KC" | awk '/"Developer ID Application: / { print $2; exit }')"
if [[ -z "$IDENTITY" ]]; then
  echo "::error::MACOS_CERTIFICATE_P12 holds no valid \"Developer ID Application\" certificate with its key (docs/SIGNING.md)." >&2
  exit 1
fi
{
  echo "CODESIGN_IDENTITY=$IDENTITY"
  echo "CODESIGN_KEYCHAIN=$KC"
} >> "$GITHUB_ENV"
echo "Developer ID certificate ready ($IDENTITY)."

# Notarization: the credentials are checked with Apple and kept as a
# profile in the keychain of this run.
if [[ -n "${APPLE_API_KEY_P8:-}" ]]; then
  : "${APPLE_API_KEY_ID:?APPLE_API_KEY_ID is not set}" "${APPLE_API_ISSUER_ID:?APPLE_API_ISSUER_ID is not set}"
  KEY="$RUNNER_TEMP/AuthKey.p8"
  if [[ "$APPLE_API_KEY_P8" == *"-----BEGIN"* ]]; then
    printf '%s\n' "$APPLE_API_KEY_P8" > "$KEY"
  else
    printf '%s' "$APPLE_API_KEY_P8" | base64 --decode > "$KEY"
  fi
  xcrun notarytool store-credentials "$PROFILE" --key "$KEY" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" --keychain "$KC" >/dev/null
  rm -f "$KEY"
elif [[ -n "${APPLE_ID:-}" ]]; then
  : "${APPLE_APP_PASSWORD:?APPLE_APP_PASSWORD is not set}" "${APPLE_TEAM_ID:?APPLE_TEAM_ID is not set}"
  xcrun notarytool store-credentials "$PROFILE" --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID" --keychain "$KC" >/dev/null
else
  echo "::warning::The app will be signed but not notarized: macOS still asks for Open Anyway until APPLE_API_KEY_P8 (or APPLE_ID) is set (docs/SIGNING.md)."
  exit 0
fi
{
  echo "NOTARY_PROFILE=$PROFILE"
  echo "NOTARY_KEYCHAIN=$KC"
} >> "$GITHUB_ENV"
echo "Notarization credentials ready."
