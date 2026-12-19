#!/bin/bash
# Builds Redshift and wraps it into a double-clickable Redshift.app.
# Run from this folder: ./build.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"
VERSION="$(tr -d '[:space:]' < VERSION)"
APP="Redshift.app"

swift build -c release

# --- icon ------------------------------------------------------------
# The iconset (three redshifted stars) is committed under Icons/. iconutil
# turns it into the .icns that the bundle loads.
ICONSET="Icons/Redshift.iconset"
ICON_KEY=""
if [ -d "$ICONSET" ] && command -v iconutil >/dev/null 2>&1; then
    iconutil -c icns -o "Icons/Redshift.icns" "$ICONSET"
    ICON_KEY="<key>CFBundleIconFile</key><string>Redshift.icns</string>"
fi

# --- bundle ----------------------------------------------------------
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Redshift "$APP/Contents/MacOS/Redshift"
[ -f Icons/Redshift.icns ] && cp Icons/Redshift.icns "$APP/Contents/Resources/Redshift.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Redshift</string>
<key>CFBundleDisplayName</key><string>Redshift</string>
<key>CFBundleIdentifier</key><string>local.redshift.app</string>
<key>CFBundleExecutable</key><string>Redshift</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>CFBundleVersion</key><string>${VERSION}</string>
${ICON_KEY}
<key>LSMinimumSystemVersion</key><string>15.4</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP (v$VERSION). Open it with: open $APP"
echo "CLI is at .build/release/redshift-cli — try: .build/release/redshift-cli --list clip.mp4"
