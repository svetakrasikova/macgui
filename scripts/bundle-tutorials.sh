#!/bin/sh
# Puts the documents of the tutorials into the application, in a folder called Tutorials among
# its resources: the documents that run (TutorialDocuments/runs), without the scripts beside
# them, and a list (index.tsv) with the name of each document and the files it reads, taken from
# TutorialDocuments/index.md, and the list of their titles (TutorialDocuments/titles.tsv). Open Tutorial in the File menu shows what is in that folder.
set -e
SOURCE="$SRCROOT/TutorialDocuments"
DESTINATION="$BUILT_PRODUCTS_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Tutorials"
mkdir -p "$DESTINATION"
rsync -a --delete --include='*.revgui' --exclude='*' "$SOURCE/runs/" "$DESTINATION/"
# a row of the table in index.md is: | [ ] | `runs/name.revgui` | the files it reads | what a trial gave |
awk -F' [|] ' '/^[|] \[.\] [|] `runs\//{ name = $2; gsub(/`/, "", name); sub(/^runs\//, "", name); print name "\t" $3 }' "$SOURCE/index.md" > "$DESTINATION/index.tsv"
# the title of each document, as Open Tutorial lists it
cp "$SOURCE/titles.tsv" "$DESTINATION/titles.tsv"
# what a document needs of RevBayes, if it needs something not every RevBayes has: Open Tutorial
# does not list a document when the RevBayes in the application lacks what it needs
cp "$SOURCE/needs.tsv" "$DESTINATION/needs.tsv"
