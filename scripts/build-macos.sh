#!/usr/bin/env bash
# Builds "Azeroth Capital.app" on macOS from source.
#
#   scripts/build-macos.sh               # this Mac's architecture, release
#   scripts/build-macos.sh --universal   # Apple Silicon + Intel
#   scripts/build-macos.sh --dmg         # also create a .dmg in dist/
#
# The disk image is AzerothCapital-<version>.dmg (Apple silicon, or
# universal), or AzerothCapital-<version>-intel.dmg when built on an Intel
# Mac for Intel alone: the release carries both, the update picks this
# Mac's.
#
# Requirements: macOS 14+, Xcode 15+ (full Xcode, for xcodebuild), Rust
# (https://rustup.rs). Signing: ad-hoc by default (runs on this Mac). Set
# CODESIGN_IDENTITY="Developer ID Application: …" (or its SHA-1) to sign
# for distribution, CODESIGN_KEYCHAIN to look for it in one keychain, and
# NOTARY_PROFILE=<notarytool keychain profile> (NOTARY_KEYCHAIN: the
# keychain holding it) to notarize: the app is notarized and stapled first,
# then the disk image made from it is, so Gatekeeper accepts both offline.
# The Release workflow sets these from the repository's secrets
# (scripts/ci-macos-signing.sh, docs/SIGNING.md).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

UNIVERSAL=0
DMG=0
for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --dmg) DMG=1 ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

[[ "$(uname -s)" == "Darwin" ]] || { echo "This script builds the macOS app and must run on macOS." >&2; exit 1; }
command -v cargo >/dev/null || { echo "Rust is required: https://rustup.rs" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Xcode is required (xcode-select -s /Applications/Xcode.app)." >&2; exit 1; }

VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)"
# The CI run number on GitHub (the update script compares it), else the
# commit count of this checkout.
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
COMMIT="$(git rev-parse --short=7 HEAD 2>/dev/null || echo unknown)"
export MACOSX_DEPLOYMENT_TARGET=14.0

if [[ $UNIVERSAL == 1 ]]; then
  TARGETS=(aarch64-apple-darwin x86_64-apple-darwin)
  SWIFT_ARCHS=(--arch arm64 --arch x86_64)
else
  case "$(uname -m)" in
    arm64) TARGETS=(aarch64-apple-darwin) ;;
    *) TARGETS=(x86_64-apple-darwin) ;;
  esac
  SWIFT_ARCHS=()
fi

echo "==> Rust engine ${VERSION} for ${TARGETS[*]}"
for t in "${TARGETS[@]}"; do
  rustup target add "$t" >/dev/null 2>&1 || true
  cargo build --release --locked -p capital-ffi --lib --target "$t"
done

WORK="$ROOT/target/apple"
rm -rf "$WORK" && mkdir -p "$WORK/include" "$WORK/bindings"

echo "==> Swift bindings (UniFFI)"
cargo run --quiet --locked -p capital-ffi --features bindgen --bin uniffi-bindgen -- \
  generate --library "target/${TARGETS[0]}/release/libcapital_ffi.dylib" --language swift --out-dir "$WORK/bindings"
mkdir -p apple/Generated
cp "$WORK/bindings/CapitalCore.swift" apple/Generated/CapitalCore.swift
cp "$WORK/bindings/CapitalCoreFFI.h" "$WORK/include/"
cp "$WORK/bindings/CapitalCoreFFI.modulemap" "$WORK/include/module.modulemap"

echo "==> XCFramework"
LIBS=()
for t in "${TARGETS[@]}"; do LIBS+=("target/$t/release/libcapital_ffi.a"); done
lipo -create "${LIBS[@]}" -output "$WORK/libcapital_ffi.a"
rm -rf apple/Frameworks/CapitalCoreFFI.xcframework
mkdir -p apple/Frameworks
xcodebuild -create-xcframework -library "$WORK/libcapital_ffi.a" -headers "$WORK/include" \
  -output apple/Frameworks/CapitalCoreFFI.xcframework >/dev/null

echo "==> SwiftUI app"
swift build -c release --package-path apple ${SWIFT_ARCHS[@]+"${SWIFT_ARCHS[@]}"}
BIN="$(swift build -c release --package-path apple ${SWIFT_ARCHS[@]+"${SWIFT_ARCHS[@]}"} --show-bin-path)"

APP="$ROOT/dist/Azeroth Capital.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Addon"
cp "$BIN/AzerothCapital" "$APP/Contents/MacOS/AzerothCapital"
sed -e "s/__VERSION__/${VERSION}/" -e "s/__BUILD__/${BUILD_NUMBER}/" -e "s/__COMMIT__/${COMMIT}/" apple/Support/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# The addon travels inside the app so it can be installed from Settings.
cp -R addon/AzerothCapital "$APP/Contents/Resources/Addon/"
# The world catalogue beside it, when its data was generated (at release).
if [[ -f addon/AzerothCapital_World/WorldData.lua ]]; then
  cp -R addon/AzerothCapital_World "$APP/Contents/Resources/Addon/"
fi
# Stamped with this build, so the addon's self-test says which code the game
# runs ("<build>-<commit>", as the app's Settings compare it).
ADDON_BUILD="${BUILD_NUMBER}-${COMMIT}"
sed -e "s/^ns.build = \"dev\"\$/ns.build = \"${ADDON_BUILD}\"/" addon/AzerothCapital/Core.lua > "$APP/Contents/Resources/Addon/AzerothCapital/Core.lua"
grep -q "^ns.build = \"${ADDON_BUILD}\"\$" "$APP/Contents/Resources/Addon/AzerothCapital/Core.lua" || { echo "addon build stamp failed" >&2; exit 1; }
# The update script, shown in Settings: the sandboxed app cannot replace
# itself.
install -m 0755 scripts/update-mac.sh "$APP/Contents/Resources/update-mac.sh"
# Brand typeface (Cinzel, SIL OFL 1.1), registered via ATSApplicationFontsPath.
mkdir -p "$APP/Contents/Resources/Fonts"
cp apple/Support/Fonts/*.ttf apple/Support/Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"
# Translations: the app's catalogues, shared with the Windows app
# (i18n/app/<lang>.json, docs/TRANSLATING.md); Italian and English are in
# the code.
mkdir -p "$APP/Contents/Resources/i18n"
find i18n/app -maxdepth 1 -name '*.json' ! -name keys.json -exec cp {} "$APP/Contents/Resources/i18n/" \;

# Accent colour (brand gold) for selection, focus and links: compiled asset
# catalog, referenced by NSAccentColorName.
xcrun actool apple/Support/Assets.xcassets --compile "$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.0 --accent-color AccentColor \
  --output-partial-info-plist "$WORK/assets-info.plist" >/dev/null

ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s apple/Support/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) apple/Support/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Code signing (hardened runtime, sandbox)"
IDENTITY="${CODESIGN_IDENTITY:--}"
TIMESTAMP=(--timestamp=none)
[[ "$IDENTITY" != "-" ]] && TIMESTAMP=(--timestamp)
KEYCHAIN=()
[[ -n "${CODESIGN_KEYCHAIN:-}" ]] && KEYCHAIN=(--keychain "$CODESIGN_KEYCHAIN")
codesign --force --options runtime "${TIMESTAMP[@]}" ${KEYCHAIN[@]+"${KEYCHAIN[@]}"} \
  --entitlements apple/Support/AzerothCapital.entitlements \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=1 "$APP"

# Notarization: Apple scans what was signed with the Developer ID and
# issues a ticket, stapled to the file so Gatekeeper accepts it offline
# too. Only with a Developer ID and a notarytool profile.
NOTARIZE=0
NOTARY=()
if [[ "$IDENTITY" != "-" && -n "${NOTARY_PROFILE:-}" ]]; then
  NOTARIZE=1
  NOTARY=(--keychain-profile "$NOTARY_PROFILE")
  [[ -n "${NOTARY_KEYCHAIN:-}" ]] && NOTARY+=(--keychain "$NOTARY_KEYCHAIN")
fi

# Submits FILE and waits for Apple's answer; anything but Accepted prints
# Apple's log and stops the build.
notarize() {
  local file="$1" out status id
  out="$WORK/notary-$(basename "$file").json"
  xcrun notarytool submit "$file" "${NOTARY[@]}" --wait --timeout 2h --output-format json > "$out" || true
  status="$(plutil -extract status raw -o - "$out" 2>/dev/null || echo unknown)"
  id="$(plutil -extract id raw -o - "$out" 2>/dev/null || true)"
  if [[ "$status" != "Accepted" ]]; then
    echo "Notarization of $(basename "$file"): $status" >&2
    cat "$out" >&2 || true
    if [[ -n "$id" ]]; then xcrun notarytool log "$id" "${NOTARY[@]}" >&2 || true; fi
    exit 1
  fi
  echo "Notarized: $(basename "$file") ($id)"
}

if [[ $NOTARIZE == 1 ]]; then
  echo "==> Notarization of the app"
  ditto -c -k --keepParent "$APP" "$WORK/notarize-app.zip"
  notarize "$WORK/notarize-app.zip"
  rm -f "$WORK/notarize-app.zip"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

if [[ $DMG == 1 ]]; then
  echo "==> DMG"
  STAGE="$WORK/dmg"
  rm -rf "$STAGE" && mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  DMG_SUFFIX=""
  [[ "${TARGETS[*]}" == "x86_64-apple-darwin" ]] && DMG_SUFFIX="-intel"
  DMG_PATH="$ROOT/dist/AzerothCapital-${VERSION}${DMG_SUFFIX}.dmg"
  rm -f "$DMG_PATH"
  hdiutil create -volname "Azeroth Capital" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
  if [[ "$IDENTITY" != "-" ]]; then
    codesign --force --timestamp ${KEYCHAIN[@]+"${KEYCHAIN[@]}"} --sign "$IDENTITY" "$DMG_PATH"
    if [[ $NOTARIZE == 1 ]]; then
      echo "==> Notarization of the disk image"
      notarize "$DMG_PATH"
      xcrun stapler staple "$DMG_PATH"
      xcrun stapler validate "$DMG_PATH"
      spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
    fi
  fi
  echo "DMG: $DMG_PATH"
fi

echo
echo "Built: $APP"
echo "Run:   open \"dist/Azeroth Capital.app\""
