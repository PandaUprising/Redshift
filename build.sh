#!/bin/bash
# Builds Inbetween and wraps it into a double-clickable Inbetween.app.
# Run from this folder: ./build.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"
VERSION="$(tr -d '[:space:]' < VERSION)"
APP="Inbetween.app"

swift build -c release

# --- icon ------------------------------------------------------------
# Three frame ticks on a dark panel, i.e. the frames the app inserts.
# Rendered with ffmpeg if it is available; otherwise the bundle ships without
# a custom icon.
FFMPEG=""
for candidate in $(command -v ffmpeg) /opt/homebrew/bin/ffmpeg /usr/local/bin/ffmpeg; do
    if [ -x "$candidate" ]; then FFMPEG="$candidate"; break; fi
done

if [ -n "$FFMPEG" ]; then
    ICONSET="Icons/Inbetween.iconset"
    mkdir -p "$ICONSET"
    "$FFMPEG" -y -f lavfi -i "color=c=0x0B1220:s=512x512:d=1" \
        -vf "drawbox=x=110:y=120:w=60:h=272:color=0x7AA2FF:t=fill,\
            drawbox=x=226:y=120:w=60:h=272:color=0x7AA2FF:t=fill,\
            drawbox=x=342:y=120:w=60:h=272:color=0x7AA2FF:t=fill" \
        -frames:v 1 "$ICONSET/icon_512x512.png"
    for size in 16 32 64 128 256; do
        "$FFMPEG" -y -i "$ICONSET/icon_512x512.png" -vf "scale=$size:$size" "$ICONSET/icon_${size}x${size}.png"
        "$FFMPEG" -y -i "$ICONSET/icon_512x512.png" -vf "scale=$((size * 2)):$((size * 2))" "$ICONSET/icon_${size}x${size}@2x.png"
    done
    iconutil -c icns -o "Icons/Inbetween.icns" "$ICONSET"
    ICON_KEY="<key>CFBundleIconFile</key><string>Inbetween.icns</string>"
else
    ICON_KEY=""
fi

# --- bundle ----------------------------------------------------------
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Inbetween "$APP/Contents/MacOS/Inbetween"
[ -f Icons/Inbetween.icns ] && cp Icons/Inbetween.icns "$APP/Contents/Resources/Inbetween.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Inbetween</string>
<key>CFBundleDisplayName</key><string>Inbetween</string>
<key>CFBundleIdentifier</key><string>local.inbetween.app</string>
<key>CFBundleExecutable</key><string>Inbetween</string>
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
echo "CLI is at .build/release/inbetween-cli — try: .build/release/inbetween-cli --list clip.mp4"
