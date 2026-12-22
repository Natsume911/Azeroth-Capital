#!/usr/bin/env bash
# Builds the Windows companion package: dist/AzerothCapital-Windows.zip with
# capital.exe (background sync and command line), the addon, install.cmd and
# install-windows.ps1, and a README. Runs on Windows (Git Bash, as in CI).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
COMMIT="$(git rev-parse --short=7 HEAD 2>/dev/null || echo unknown)"

# (The packages' own build scripts do not see the signing secret.)
env -u AZURE_CLIENT_SECRET cargo build --release --locked -p capital-cli
OUT="$ROOT/dist/AzerothCapital-Windows"
rm -rf "$OUT" "$ROOT/dist/AzerothCapital-Windows.zip"
mkdir -p "$OUT/Addon"
cp target/release/capital.exe "$OUT/"
# Signed when the Release workflow set signing up (scripts/sign-windows.ps1,
# docs/SIGNING.md).
if [[ -n "${AC_WINDOWS_SIGN:-}" ]]; then
  pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File scripts/sign-windows.ps1 -Path "$OUT/capital.exe"
fi
cp -R addon/AzerothCapital "$OUT/Addon/"
if [[ -f addon/AzerothCapital_World/WorldData.lua ]]; then
  cp -R addon/AzerothCapital_World "$OUT/Addon/"
fi
# Stamped with this build, like the macOS app's copy.
sed -i -e "s/^ns.build = \"dev\"\$/ns.build = \"${BUILD_NUMBER}-${COMMIT}\"/" "$OUT/Addon/AzerothCapital/Core.lua"
grep -q "^ns.build = \"${BUILD_NUMBER}-${COMMIT}\"\$" "$OUT/Addon/AzerothCapital/Core.lua" || { echo "addon build stamp failed" >&2; exit 1; }
cp packaging/windows/install-windows.ps1 packaging/windows/install.cmd packaging/windows/README.txt "$OUT/"

cd "$ROOT/dist"
if command -v 7z >/dev/null; then
  7z a -tzip -bso0 AzerothCapital-Windows.zip AzerothCapital-Windows
elif command -v zip >/dev/null; then
  zip -qr AzerothCapital-Windows.zip AzerothCapital-Windows
else
  powershell -NoProfile -Command "Compress-Archive -Path AzerothCapital-Windows -DestinationPath AzerothCapital-Windows.zip"
fi
ls -la AzerothCapital-Windows.zip
