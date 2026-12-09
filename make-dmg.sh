#!/usr/bin/env bash
#
# Packages todo.app into the disk image people download.
#
#   ./make-dmg.sh    writes build/todo-<version>.dmg (Apple Silicon and Intel)
#
# The app inside is ad-hoc signed, not notarized, so macOS asks whoever
# downloads it to approve it once. The README says how.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/build/todo.app"

"$ROOT/build-app.sh" --universal

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$ROOT/build/todo-$VERSION.dmg"

# A folder holding only what the mounted image should show: the app, and a
# shortcut to drag it onto.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname todo -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

# Same reason as in build-app.sh: a copy left here shows up in Spotlight next to
# the installed one.
rm -rf "$APP"

echo "Built $DMG"
