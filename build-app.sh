#!/usr/bin/env zsh
set -euo pipefail

cd "$(dirname "$0")"

echo "Building SeismicMon (Release)..."
swift build -c release --disable-sandbox --product SeismicMon

BIN_PATH=".build/release/SeismicMon"
if [[ ! -f "$BIN_PATH" ]]; then
  BIN_PATH="$(find .build -type f -name SeismicMon -path '*/release/*' | head -n 1)"
fi

APP_DIR="dist/SeismicMon.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/SeismicMon"
chmod +x "$APP_DIR/Contents/MacOS/SeismicMon"

# Generate AppIcon.icns directly
swift scripts/generate_icon.swift "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>SeismicMon</string>
    <key>CFBundleIdentifier</key>
    <string>com.seismicmon.app</string>
    <key>CFBundleName</key>
    <string>SeismicMon</string>
    <key>CFBundleDisplayName</key>
    <string>SeismicMon</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "Built $APP_DIR"
echo "Launch fast with: open $APP_DIR"
