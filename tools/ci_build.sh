#!/usr/bin/env bash
# Build one checkout of the game (used by CI for both main and the 3d branch).
#   tools/ci_build.sh <checkout dir> <web out dir> [windows .exe path] [version prefix]
# Smoke-tests every start mode first and fails on any script error.
set -e
SRC=$(cd "$1" && pwd); WEB=$(mkdir -p "$2" && cd "$2" && pwd); WIN=${3:-}; PREFIX=${4:-}
GODOT=${GODOT:-~/godot/godot}
cd "$SRC"
BUILD_NO=${PREFIX}v$(git rev-list --count HEAD)
sed -i "s/const BUILD := \"dev\"/const BUILD := \"$BUILD_NO\"/" scripts/net_host.gd
grep -n "const BUILD" scripts/net_host.gd
$GODOT --headless --import || true
# smoke test: run the game for a few seconds (menu, then straight into each mode)
LOG=$(mktemp)
for MODE in "" setup single single-phone multi editor mountain bodies lobby; do
  echo "--- smoke: ${MODE:-menu}" | tee -a "$LOG"
  ARGS=""; [ -n "$MODE" ] && ARGS="-- --autostart=$MODE"
  timeout 60 $GODOT --headless --quit-after 420 $ARGS 2>&1 | tee -a "$LOG" || true
done
if grep -E "SCRIPT ERROR|Parse Error|Failed to load script|Failed loading resource|Invalid call|Invalid access|triangulation failed" "$LOG"; then
  echo "::error::Script errors while running the game (see above)"; exit 1
fi
$GODOT --headless --export-release "Web" "$WEB/index.html"
# the 3d branch: its 3D car models are a separate file the game fetches in the background
# (scripts/car_models.gd), so the game itself opens without waiting for them
if grep -q 'name="WebCars"' export_presets.cfg; then
  # every model and texture under assets/models/cars (not just what the exporter traces from the models)
  python3 tools/cars_pack_files.py
  $GODOT --headless --export-pack "WebCars" "$WEB/cars.pck"
  ls -la "$WEB/index.pck" "$WEB/cars.pck"
fi
# Browsers cache GitHub Pages files for ~10 min: version the game data so a refresh gets the new one
sed -i "s/\"executable\":\"index\",/\"executable\":\"index\",\"mainPack\":\"index.pck?v=$BUILD_NO\",/" "$WEB/index.html"
grep -o '"mainPack":"[^"]*"' "$WEB/index.html"
# web/sw.js in this checkout (the 3d branch): keep the engine and game data in the browser
if [ -f web/sw.js ]; then
  ENGINE=$($GODOT --version | tr -d '\r\n' | tr -c 'A-Za-z0-9.' '-')
  sed -e "s/__BUILD__/$BUILD_NO/" -e "s/__ENGINE__/$ENGINE/" web/sw.js > "$WEB/sw.js"
  sed -i "s#</head>#<script>if('serviceWorker' in navigator){navigator.serviceWorker.register('sw.js').catch(()=>{});}</script></head>#" "$WEB/index.html"
  grep -c "serviceWorker" "$WEB/index.html"; head -c 300 "$WEB/sw.js" | tail -c 120
fi
if [ -n "$WIN" ]; then
  mkdir -p "$(dirname "$WIN")"
  $GODOT --headless --export-release "Windows" "$WIN"
fi
git checkout -- scripts/net_host.gd
