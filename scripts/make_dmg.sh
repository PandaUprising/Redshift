#!/bin/bash
# Packages the Inbetween.app built by build.sh into a double-clickable .dmg.
# Run from this folder, after ./build.sh:  ./scripts/make_dmg.sh
set -e

DMG="Inbetween.dmg"
STAGE="dist/Inbetween"

if [ ! -d "Inbetween.app" ]; then
    echo "error: Inbetween.app not found. Run ./build.sh first." >&2
    exit 1
fi

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "Inbetween.app" "$STAGE/"

# A note.txt next to the app inside the mounted volume.
cat > "$STAGE/README.txt" <<'NOTE'
Inbetween — frame-rate interpolation for macOS.

Drag Inbetween.app to your Applications folder, then open it.

The build is not signed with an Apple developer certificate, so Gatekeeper
will ask you to confirm the first launch: right-click the app and choose Open,
or run:  xattr -dr com.apple.quarantine Inbetween.app

Requires macOS 15.4+ on Apple Silicon.
NOTE

hdiutil create -volname "Inbetween" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
echo "Packaged $DMG"
