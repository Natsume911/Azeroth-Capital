#!/usr/bin/env bash
# Regenerates the Azeroth Capital brand (mark, macOS icon, logotype) from
# code. Needs python3 with fonttools+brotli, node with playwright, npm.
#   scripts/brand/build.sh            → docs/brand + apple/Support/AppIcon.png
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
(cd "$WORK" && npm pack -s @fontsource/cinzel@5 >/dev/null && tar -xzf fontsource-cinzel-*.tgz)
export CINZEL_DIR="$WORK/package/files" BRAND_OUT="$WORK/out"
python3 "$ROOT/scripts/brand/gen.py" >/dev/null
node "$ROOT/scripts/brand/render.js" >/dev/null
# The chosen palette: Obsidian, gold and emerald.
cp "$BRAND_OUT/icon-obsidian.svg" "$ROOT/docs/brand/icon.svg"
cp "$BRAND_OUT/icon-obsidian-1024.png" "$ROOT/docs/brand/icon-1024.png"
cp "$BRAND_OUT/mark-obsidian.svg" "$ROOT/docs/brand/mark.svg"
for t in dark light; do
  cp "$BRAND_OUT/logo-obsidian-$t.svg" "$ROOT/docs/brand/logo-$t.svg"
  cp "$BRAND_OUT/logo-obsidian-$t.png" "$ROOT/docs/brand/logo-$t.png"
done
cp "$BRAND_OUT/icon-obsidian-1024.png" "$ROOT/apple/Support/AppIcon.png"
echo "brand written to docs/brand and apple/Support/AppIcon.png"
