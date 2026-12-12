#!/bin/sh
# Copies the pictures of the tools from the application's assets into the help book
# (macgui/RevBayes.help), at the size the help pages show them. Run it after adding a tool
# or changing the picture of one, and then run make-help-index.sh.
set -e
cd "$(dirname "$0")/.."
tools="macgui/Assets.xcassets/tools"
images="macgui/RevBayes.help/Contents/Resources/en.lproj/images"
mkdir -p "$images"
for set in "$tools"/*.imageset; do
    name="$(basename "$set" .imageset)"
    picture="$(ls "$set"/*.png | head -1)"
    # (128 pixels: shown at 64 points at the head of a page, and at 28 in the list of pages)
    sips -s format png -Z 128 "$picture" --out "$images/$name.png" > /dev/null
done
echo "$(ls "$images" | wc -l | tr -d ' ') pictures in $images"
