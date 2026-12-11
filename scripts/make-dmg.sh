#!/bin/sh
#
# make-dmg.sh
#
# Makes the disk image people install the app from: a window with RevBayes.app and the
# Applications folder beside it, to drag the one onto the other.
#
#   sh scripts/make-dmg.sh              make the disk image and sign it
#   sh scripts/make-dmg.sh --notarize   make it, sign it, and have Apple notarize it
#
# The app is the one make-release.sh left at build/release/RevBayes.app: run that first
# (with --notarize, so that the app in the image is notarized itself). The disk image is
# left at build/release/RevBayes.dmg.
#
# The certificate and the name Apple knows the sender by are those of make-release.sh.

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="$ROOT/build/release"
APP="$OUT/RevBayes.app"
DMG="$OUT/RevBayes.dmg"
STAGE="$OUT/dmg-stage"

if [ ! -d "$APP" ]; then
    echo "error: there is no app at build/release/RevBayes.app. Run scripts/make-release.sh first." >&2
    exit 1
fi
codesign --verify --deep --strict "$APP" || {
    echo "error: the app at build/release/RevBayes.app is not signed. Run scripts/make-release.sh first." >&2
    exit 1
}

# The certificate.
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -1)"
fi
if [ -z "$IDENTITY" ]; then
    echo "error: there is no valid Developer ID Application certificate in the keychain." >&2
    exit 1
fi
echo "Signing as: $IDENTITY"

# What the window of the disk image shows: the app, and the Applications folder to drag it to.
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/RevBayes.app"
ln -s /Applications "$STAGE/Applications"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo "")"
echo "Making the disk image${VERSION:+ of version $VERSION}..."
hdiutil create -volname "RevBayes" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" > /dev/null
rm -rf "$STAGE"

codesign --force --timestamp --sign "$IDENTITY" "$DMG"
codesign --verify --strict "$DMG"
echo "The disk image is signed: $DMG"

if [ "${1:-}" != "--notarize" ]; then
    echo "It is not notarized. To notarize it as well: sh scripts/make-dmg.sh --notarize"
    exit 0
fi
PROFILE="${NOTARY_PROFILE:-RevBayes-notary}"
echo "Sending the disk image to Apple (this takes a few minutes)..."
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait --timeout 30m > "$OUT/notary-submit-dmg.log" 2>&1 || true
ID="$(sed -n 's/^ *id: //p' "$OUT/notary-submit-dmg.log" | tail -1)"
if ! grep -q "status: Accepted" "$OUT/notary-submit-dmg.log"; then
    echo "error: Apple did not accept the disk image. What it found is in build/release/notary-log-dmg.json." >&2
    [ -n "$ID" ] && xcrun notarytool log "$ID" --keychain-profile "$PROFILE" "$OUT/notary-log-dmg.json" > /dev/null 2>&1 || true
    tail -5 "$OUT/notary-submit-dmg.log" >&2
    exit 1
fi
xcrun stapler staple "$DMG" > /dev/null
spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | head -2
echo "The disk image is notarized. The file to give to people: $DMG"
