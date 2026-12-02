#!/bin/sh
# Makes the search indexes of the help book (macgui/RevBayes.help), which the Help Viewer uses to
# find a page by its anchor and to search the book. Run it after adding or changing a page.
set -e
cd "$(dirname "$0")/../macgui/RevBayes.help/Contents/Resources/en.lproj"
rm -f search.helpindex search.cshelpindex
hiutil -I lsm -Caf search.helpindex -vv .
hiutil -I corespotlight -Caf search.cshelpindex -vv .
# The system's help service (helpd) keeps its own copy of the book, and its own list of the book's
# anchors, filed under the version of the APPLICATION. It makes them once and goes on using them
# for as long as the application's version is the same, whatever has changed in the book: a page
# added since is then "currently unavailable" in the Help Viewer. People who use the application
# get a fresh copy with each new version. On the machine the pages are written on, the copy has to
# be thrown away by hand, which is done here: the service makes everything again the next time the
# application starts.
rm -rf "$HOME/Library/Caches/com.apple.helpd"
rm -rf "$HOME/Library/Group Containers/group.com.apple.helpviewer.content/Library/Caches/"ucb.macgui.*
killall helpd 2>/dev/null || true
hiutil -I corespotlight -Af search.cshelpindex
