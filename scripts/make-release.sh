#!/bin/sh
#
# make-release.sh
#
# Builds the Release app for Intel and Apple Silicon and signs it with a Developer ID
# certificate, so that it can be sent to Apple to be notarized and then given to other people.
#
#   sh scripts/make-release.sh              build and sign
#   sh scripts/make-release.sh --notarize   build, sign, and have Apple notarize it
#
# The app is left at build/release/RevBayes.app; with --notarize, the file to give to people
# is build/release/RevBayes.zip.
#
# To notarize, Apple has to know who is sending the app. Store that once in the keychain,
# under the name RevBayes-notary (it asks for an app-specific password, made at
# account.apple.com):
#
#   xcrun notarytool store-credentials "RevBayes-notary" --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
#
# The app holds other programs (the alignment programs and the TensorPhylo library).
# Apple notarizes an app only if every program in it is signed with the Developer ID, with
# the hardened runtime on and a timestamp. Xcode signs only the app itself, so this script
# signs the programs inside first and the app last. (A signature of the app covers what is
# inside it, so the order matters.)
#
# The certificate is found in the keychain by its name, "Developer ID Application: ...". If
# there are several, name the one to use:
#
#   SIGN_IDENTITY="Developer ID Application: A Name (TEAMID)" sh scripts/make-release.sh
#
# The first time, macOS asks whether codesign may use the key of the certificate. Answer
# Always Allow.

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DERIVED="$ROOT/build/DerivedData"
BUILT="$DERIVED/Build/Products/Release/macgui.app"
OUT="$ROOT/build/release"
APP="$OUT/RevBayes.app"
ENTITLEMENTS="$ROOT/macgui/macgui.entitlements"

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

# Build.
echo "Building the Release app (this takes a few minutes)..."
xcodebuild -project macgui.xcodeproj -scheme macgui -configuration Release \
    -derivedDataPath "$DERIVED" build > "$ROOT/build/release-build.log" 2>&1 || {
    echo "error: the build failed. See build/release-build.log." >&2
    grep -a -E " error: |\*\* BUILD" "$ROOT/build/release-build.log" | head -20 >&2
    exit 1
}

# A copy of the app to work on, under the name people see.
rm -rf "$APP"
mkdir -p "$OUT"
ditto "$BUILT" "$APP"

# The tutorial documents are those of the last commit: one that was opened and saved again
# while working is not given out as it happens to be on this disk.
TUTORIALS="$APP/Contents/Resources/Tutorials"
if [ -d "$TUTORIALS" ] && git rev-parse --git-dir > /dev/null 2>&1; then
    git diff --name-only HEAD -- TutorialDocuments/runs | while IFS= read -r CHANGED; do
        NAME="$(basename "$CHANGED")"
        [ -f "$TUTORIALS/$NAME" ] || continue
        git show "HEAD:$CHANGED" > "$TUTORIALS/$NAME"
        echo "  took the committed $NAME"
    done
fi

# The programs and libraries inside: every Mach-O file but the app's own program.
MAIN="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
find "$APP/Contents" -type f | while IFS= read -r FILE; do
    [ "$FILE" = "$MAIN" ] && continue
    file -b "$FILE" | grep -q "Mach-O" || continue
    # (macOS has not run 32-bit Intel programs since 10.15, and Apple does not notarize them)
    if lipo -archs "$FILE" 2>/dev/null | grep -q -w i386; then
        lipo -remove i386 "$FILE" -output "$FILE.thin" && mv -f "$FILE.thin" "$FILE"
        chmod +x "$FILE"
    fi
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$FILE" 2>/dev/null || {
        echo "error: could not sign ${FILE#$APP/}" >&2
        codesign --force --options runtime --timestamp --sign "$IDENTITY" "$FILE" >&2 || true
        exit 1
    }
    echo "  signed ${FILE#$APP/Contents/}"
done

# The app itself, last.
codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
echo "  signed RevBayes.app"

# Check.
echo "Checking..."
codesign --verify --deep --strict "$APP"
find "$APP/Contents" -type f | while IFS= read -r FILE; do
    file -b "$FILE" | grep -q "Mach-O" || continue
    INFO="$(codesign -dv "$FILE" 2>&1 || true)"
    echo "$INFO" | grep -q "TeamIdentifier=not set" && { echo "  not signed with the Developer ID: ${FILE#$APP/}"; exit 1; }
    echo "$INFO" | grep -q "runtime" || { echo "  hardened runtime is off: ${FILE#$APP/}"; exit 1; }
    echo "$INFO" | grep -q "^Timestamp=" || { echo "  no timestamp: ${FILE#$APP/}"; exit 1; }
done
echo "The app is signed: $APP"
echo "Architectures: $(lipo -archs "$MAIN")"
# (which build it is: written into the app by scripts/stamp-build.sh when it was built)
echo "Version $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"), build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print :RBGitCommit' "$APP/Contents/Info.plist" 2>/dev/null || echo "no commit"))"

# Notarize, if asked to: send the app to Apple, wait for the answer, and attach the answer to
# the app, so that it opens on a Mac that is not on the network.
if [ "${1:-}" != "--notarize" ]; then
    echo "It is not notarized. To notarize it as well: sh scripts/make-release.sh --notarize"
    exit 0
fi
PROFILE="${NOTARY_PROFILE:-RevBayes-notary}"
ZIP="$OUT/RevBayes.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Sending the app to Apple (this takes a few minutes)..."
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait --timeout 30m > "$OUT/notary-submit.log" 2>&1 || true
ID="$(sed -n 's/^ *id: //p' "$OUT/notary-submit.log" | tail -1)"
if ! grep -q "status: Accepted" "$OUT/notary-submit.log"; then
    echo "error: Apple did not accept the app. What it found is in build/release/notary-log.json." >&2
    [ -n "$ID" ] && xcrun notarytool log "$ID" --keychain-profile "$PROFILE" "$OUT/notary-log.json" > /dev/null 2>&1 || true
    tail -5 "$OUT/notary-submit.log" >&2
    exit 1
fi
xcrun stapler staple "$APP" > /dev/null
spctl -a -vv "$APP" 2>&1 | head -2
# (the zip is made again, of the app with the answer attached: this is the file to give out)
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "The app is notarized. The file to give to people: $ZIP"
