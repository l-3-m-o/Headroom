#!/bin/bash
# Builds Headroom.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Headroom
APP=Headroom.app; TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TMP/AppIcon.iconset"
cp "$(swift build -c release --show-bin-path)/Headroom" "$APP/Contents/MacOS/"
cp Resources/read_sizes.py Resources/requirements.txt LICENSE "$APP/Contents/Resources/"
swift make_icon.swift "$TMP/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.headroom.app</string>
<key>CFBundleName</key><string>Headroom</string>
<key>CFBundleExecutable</key><string>Headroom</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Headroom connects to your Vision Pro over Wi-Fi to list, measure and remove apps.</string>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
