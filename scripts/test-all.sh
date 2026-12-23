#!/usr/bin/env bash
# Runs every test that does not need a Mac: Rust workspace (engine, store,
# sources, FFI), clippy, the addon suite under Lua 5.1 and the cross-language
# contract checks. Requires Rust, lua5.1/luac5.1 and python3; luacheck for
# the addon's static checks (apt-get install lua-check, or luarocks install
# luacheck): skipped with a notice when missing, required when
# REQUIRE_LUACHECK=1 (the CI sets it).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Rust tests"
cargo test --workspace --locked
echo "==> Clippy"
cargo clippy --workspace --all-targets --locked -- -D warnings

LUA="${LUA:-lua5.1}"
LUAC="${LUAC:-luac5.1}"
echo "==> Addon syntax (Lua 5.1)"
for f in addon/AzerothCapital/*.lua addon/AzerothCapital/Data/*.lua addon/AzerothCapital/Locales/*.lua addon/tests/world_fixture.lua; do [[ -e "$f" ]] || continue; "$LUAC" -p "$f"; done
echo "==> Addon static checks (luacheck: .luacheckrc)"
if command -v luacheck >/dev/null 2>&1; then
  luacheck --no-color -q addon/AzerothCapital addon/AzerothCapital_World
elif [[ "${REQUIRE_LUACHECK:-0}" == "1" ]]; then
  echo "luacheck is not installed (apt-get install lua-check, or luarocks install luacheck)" >&2
  exit 1
else
  echo "    skipped: luacheck is not installed (apt-get install lua-check, or luarocks install luacheck)"
fi
echo "==> Addon tests"
(cd addon/tests && "$LUA" test_addon.lua && "$LUA" test_auction.lua && "$LUA" test_guard.lua && "$LUA" test_crafting.lua && "$LUA" test_recipes.lua && "$LUA" test_leveling.lua && "$LUA" test_planner.lua && "$LUA" test_security.lua && "$LUA" test_maps.lua && "$LUA" test_places.lua && "$LUA" test_windows.lua && "$LUA" test_parity.lua && "$LUA" test_history.lua && "$LUA" test_pack.lua && "$LUA" test_scan.lua && "$LUA" test_auctions.lua && "$LUA" test_native.lua && "$LUA" test_sets.lua && "$LUA" test_never_half_recipe.lua && "$LUA" test_shop.lua && "$LUA" test_economy.lua && "$LUA" test_disenchant.lua && "$LUA" test_resale.lua && "$LUA" test_calendar.lua && "$LUA" test_firstrun.lua && "$LUA" test_welcome.lua && "$LUA" test_world.lua && "$LUA" test_sessions.lua && "$LUA" test_services.lua && "$LUA" test_vendor.lua && "$LUA" test_updates.lua && "$LUA" test_caches.lua && "$LUA" test_rivals.lua && "$LUA" test_options.lua && "$LUA" test_firstsession.lua && "$LUA" test_home.lua && "$LUA" test_today.lua && "$LUA" test_commands.lua && "$LUA" test_raid.lua && "$LUA" test_facts.lua && "$LUA" test_cratefavor.lua && "$LUA" test_anomaly.lua && "$LUA" test_i18n.lua && "$LUA" test_coexist.lua && "$LUA" test_tooltip.lua && "$LUA" test_pathbar.lua && "$LUA" test_glyphs.lua && "$LUA" test_ahflow.lua && "$LUA" test_craftage.lua && "$LUA" test_terminal_tobuy.lua && "$LUA" test_sellside.lua && "$LUA" test_errors.lua && "$LUA" test_learn.lua && "$LUA" test_goal.lua && "$LUA" test_goalui.lua && "$LUA" test_goal_app.lua && "$LUA" test_goal_scenarios.lua && "$LUA" test_want.lua && "$LUA" test_firsthour.lua)

echo "==> Addon invariants on generated cases (seeded: the same cases each run)"
(cd addon/tests && "$LUA" test_invariants.lua)
echo "==> Replay suite: the fixtures' saves and fixtures/replay/ played through the addon"
(cd addon/tests && "$LUA" test_replay.lua)

echo "==> Addon work spread over frames, the figures it keeps, and what it costs (/ac perf)"
(cd addon/tests && "$LUA" test_frames.lua && "$LUA" test_perf.lua)

echo "==> Replay suite's saves: the anonymising script leaves nothing personal, and neither do the saves"
python3 -I scripts/test_anonymise_save.py

echo "==> Calendar from Blizzard's news: the parser on saved pages"
python3 -I scripts/test_calendar_news.py
python3 -I scripts/test_workflows.py

echo "==> World catalogue and starting prices: their scripts on synthetic data, their shape in Lua"
WORLD_TMP="$(mktemp -d)"
python3 -I scripts/test_build_world_pack.py "$WORLD_TMP/WorldData.lua"
(cd addon/tests && "$LUA" test_world.lua "$WORLD_TMP/WorldData.lua")
python3 -I scripts/test_build_price_pack.py "$WORLD_TMP/Prices.lua"
(cd addon/tests && "$LUA" test_pack.lua "$WORLD_TMP/Prices.lua")
rm -rf "$WORLD_TMP"

echo "==> Contract: the addon's rank guide = the engine's"
python3 scripts/gen-skill-data.py --check

echo "==> Contract: the addon's calendar of hotfixes = data/hotfixes.json"
python3 -I scripts/gen-hotfixes.py --check

echo "==> Contract: the apps' illustrations = the drawings (the window's SVG files, the Mac app's paths)"
python3 -I scripts/gen-illustrations.py --check

echo "==> Contract: the translation keys = the code's, the catalogues' placeholders = the keys'"
python3 -I scripts/i18n.py --check

echo "==> Accessibility: the apps' text colours meet WCAG AA (4.5:1) on both themes"
python3 -I scripts/check-contrast.py >/dev/null

echo "==> Contract: addon output = golden file read by the engine tests"
diff -u fixtures/addon_harness_output.lua addon/tests/out/AzerothCapital.lua
diff -u fixtures/vendor_harness_output.lua addon/tests/out/Vendor.lua

echo "==> Contract: engine-generated AppData.lua loads in Lua 5.1"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/_forever_/Interface/AddOns" "$TMP/_forever_/WTF"
cargo run --quiet --locked -p capital-cli -- --db "$TMP/db.sqlite" install-addon addon/AzerothCapital "$TMP/_forever_"
cargo run --quiet --locked -p capital-cli -- --db "$TMP/db.sqlite" demo
cargo run --quiet --locked -p capital-cli -- --db "$TMP/db.sqlite" export-addon "$TMP/_forever_"
"$LUA" addon/tests/test_appdata.lua "$TMP/_forever_/Interface/AddOns/AzerothCapital/Data/AppData.lua"

echo "==> Swift bindings generate"
cargo build --quiet --locked -p capital-ffi --lib
# (A shared build directory, CARGO_TARGET_DIR, holds the library there.)
TARGET="${CARGO_TARGET_DIR:-target}"
LIB="$TARGET/debug/libcapital_ffi.so"
[[ "$(uname -s)" == "Darwin" ]] && LIB="$TARGET/debug/libcapital_ffi.dylib"
cargo run --quiet --locked -p capital-ffi --features bindgen --bin uniffi-bindgen -- generate --library "$LIB" --language swift --out-dir "$TMP/bindings"
test -s "$TMP/bindings/CapitalCore.swift"

echo "==> Contract: the desktop window's engine bridge = the engine"
python3 scripts/gen-desktop-api.py --check

if command -v npm >/dev/null 2>&1; then
  echo "==> Desktop window (Windows app): types and build"
  (cd desktop && npm ci --no-audit --no-fund --silent && npx tsc --noEmit && npx vite build --logLevel warn --outDir "$TMP/desktop-dist")
  echo "==> Desktop window: its languages (catalogues, plurals, coins, numbers)"
  (cd desktop && npx vite build --ssr ../scripts/desktop-i18n-check.ts --outDir "$TMP/i18n-check" --emptyOutDir --logLevel warn)
  node "$TMP/i18n-check/desktop-i18n-check.js"
  echo "==> Desktop window: the first steps (nothing said to be missing while it loads, the addon asked for once)"
  (cd desktop && npx vite build --ssr ../scripts/desktop-start-check.ts --outDir "$TMP/start-check" --emptyOutDir --logLevel warn)
  node "$TMP/start-check/desktop-start-check.js"
fi

echo "==> Website on the test data: built and checked (links, pages, the changelog's notes)"
python3 site/tests/test_slugs.py >/dev/null
python3 site/tests/test_flips.py >/dev/null
python3 site/tests/test_freshness.py >/dev/null
python3 site/tests/test_scorecard.py >/dev/null
python3 site/tests/test_reliability.py >/dev/null 2>&1
python3 site/tests/test_hotfixes.py >/dev/null
python3 site/tests/test_sales.py >/dev/null 2>&1
python3 site/tests/test_security.py >/dev/null 2>&1
MARKET_DATA=site/tests/fixtures/market SITE_DIST="$TMP/site" python3 site/build.py >/dev/null
SITE_DIST="$TMP/site" python3 site/check.py
if command -v node >/dev/null; then node site/test_item.mjs "$TMP/site"; fi

echo
echo "All checks passed."
