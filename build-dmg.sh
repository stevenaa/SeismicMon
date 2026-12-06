#!/usr/bin/env zsh
set -euo pipefail

cd "$(dirname "$0")"

./build-app.sh

APP_PATH="dist/SeismicMon.app"
DMG_PATH="dist/SeismicMon.dmg"
STAGE_DIR="$(mktemp -d /tmp/seismicmon-dmg.XXXXXX)"

trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_PATH" "$STAGE_DIR/SeismicMon.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH"
hdiutil create \
  -volname "SeismicMon" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "Built $DMG_PATH"
ls -lh "$DMG_PATH"
