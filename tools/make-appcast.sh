#!/bin/bash
# make appcast NOTES=FILE: build/release/appcast.xml, Sparkle's update feed, for the notarized
# build/release/Halliday-<version>.dmg (make release notarize). Sparkle's generate_appcast signs
# the DMG with the EdDSA key the person releasing made once with
# reference/sparkle/bin/generate_keys, which keeps it in their login keychain (it never leaves
# it); the app checks that signature with Info.plist's SUPublicEDKey, and Halliday's Developer ID
# signature as well.
#
# The feed goes up with the DMG as files of the GitHub release (make publish): the app reads
# releases/latest/download/appcast.xml, so the newest release's feed is the one every copy sees.
#
# NOTES is the release's notes in Markdown, the same file `make publish` puts on the release's
# page. They go into the feed itself (`<description sparkle:format="markdown">`), so the update's
# window and the companion show what changed without fetching anything more. The feed's dates
# are in UTC: the time zone of the Mac that made it would say where the person releasing is.
set -euo pipefail
cd "$(dirname "$0")/.."

NOTES=${1:?usage: tools/make-appcast.sh NOTES.md, the notes of the release in Markdown}
[ -s "$NOTES" ] || { echo "$NOTES is missing or empty: the update's window shows these notes"; exit 1; }

APP=build/release/Halliday.app
[ -d "$APP" ] || { echo "no signed app: make release notarize first"; exit 1; }
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="build/release/Halliday-$version.dmg"
[ -f "$DMG" ] || { echo "no $DMG: make notarize first"; exit 1; }
xcrun stapler validate "$DMG" >/dev/null || { echo "$DMG isn't notarized: make notarize first"; exit 1; }
grep -q PUBLIC_KEY_PENDING app/Info.plist && { echo "Info.plist has no SUPublicEDKey yet (reference/sparkle/bin/generate_keys)"; exit 1; }

# The repository, from the feed's address in Info.plist.
feed=$(/usr/libexec/PlistBuddy -c 'Print SUFeedURL' app/Info.plist)
repo=${feed%/releases/latest/download/appcast.xml}

WORK=build/release/appcast-work
rm -rf "$WORK"
mkdir -p "$WORK"
cp "$DMG" "$WORK/"
# Release notes beside the archive, with its name, are taken as that update's notes.
cp "$NOTES" "$WORK/Halliday-$version.md"
TZ=UTC reference/sparkle/bin/generate_appcast "$WORK" \
    --download-url-prefix "$repo/releases/download/v$version/" \
    --link "$repo/releases/tag/v$version" \
    --embed-release-notes \
    --full-release-notes-url "$repo/releases" \
    -o build/release/appcast.xml
rm -rf "$WORK"
grep -q 'sparkle:edSignature' build/release/appcast.xml || { echo "the feed came out unsigned"; exit 1; }
grep -q 'sparkle:format="markdown"' build/release/appcast.xml || { echo "the feed came out without its notes"; exit 1; }
grep -q '<pubDate>.*+0000</pubDate>' build/release/appcast.xml || { echo "the feed's date isn't in UTC"; exit 1; }
echo "made: build/release/appcast.xml (Halliday $version, with its notes); next: make publish NOTES=$NOTES"
