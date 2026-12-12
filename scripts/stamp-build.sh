#!/bin/sh
# Writes into the application which build it is: the number of commits of this repository as
# its build number (CFBundleVersion), and the commit it was built from (RBGitCommit, with a +
# after it when files had been changed since that commit). The About window shows both, so
# that someone who reports a problem can say which copy they have. Only the built
# application is changed, not macgui/Info.plist.
set -e
PLIST="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
[ -f "$PLIST" ] || exit 0
cd "$SRCROOT"
git rev-parse --git-dir > /dev/null 2>&1 || exit 0
COUNT="$(git rev-list --count HEAD)"
COMMIT="$(git rev-parse --short HEAD)"
# (files git does not follow, such as the build folder, do not count as changes)
[ -z "$(git status --porcelain --untracked-files=no)" ] || COMMIT="$COMMIT+"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $COUNT" "$PLIST"
/usr/libexec/PlistBuddy -c "Delete :RBGitCommit" "$PLIST" > /dev/null 2>&1 || true
/usr/libexec/PlistBuddy -c "Add :RBGitCommit string $COMMIT" "$PLIST"
echo "Build $COUNT ($COMMIT)"
