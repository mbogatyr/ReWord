#!/bin/bash
# Builds a Release ReWord.app and packs it for download from a website:
#   dist/ReWord.dmg and dist/ReWord.dmg.sha256 (no version in the names or the window title:
#   the download link and the DMG window stay the same from release to release), plus
#   dist/ReWord.dmg.commit: the commit it was built from and whether the tree was dirty
#   (scripts/publish-release.sh refuses a DMG that isn't built from a clean HEAD).
#
# The DMG window shows the app, an Applications link and a background with an arrow between
# them (scripts/make-dmg-background.swift). Finder lays the window out through AppleScript, so
# the first run asks to let the terminal control Finder.
#
# - Universal (arm64 + x86_64), Hardened Runtime, signed as set in Config/Signing*.xcconfig.
# - Symbols stripped as in an Xcode archive (a plain build keeps them: twice the size).
# - Without com.apple.security.get-task-allow, which Xcode adds to every build signed with a
#   development certificate (it lets debuggers attach and weakens the Hardened Runtime).
# - Not notarized: that needs a Developer ID certificate. Users open it the first time through
#   System Settings → Privacy & Security → Open Anyway.
#
# Run from anywhere: scripts/make-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
WORK=$(mktemp -d "${TMPDIR:-/tmp}/reword-release.XXXXXX")
APP="$WORK/dd/Build/Products/Release/ReWord.app"
STAGE="$WORK/stage"
MNT="$WORK/mnt"
RW_VOLUME=""   # the writable image's mount point while Finder lays it out

# Unregisters every ReWord.app record whose path is gone (ejected volumes, deleted temp copies).
# Finder and Spotlight may register a mounted volume asynchronously, after an explicit
# `lsregister -u`, so this runs last. Stale records give notifications a blank icon.
sweep_stale_records() {
    local path
    while IFS= read -r path; do
        if [[ ! -e "$path" ]]; then
            "$LSREGISTER" -u "$path" 2>/dev/null || true
            echo "$path"
        fi
    done < <("$LSREGISTER" -dump 2>/dev/null | sed -n 's/^path: *\(.*ReWord\.app\) (0x[0-9a-f]*)$/\1/p' | sort -u)
}

cleanup() {
    hdiutil detach "$MNT" -quiet 2>/dev/null || true
    if [[ -n "$RW_VOLUME" ]]; then
        hdiutil detach "$RW_VOLUME" -force -quiet 2>/dev/null || true
        "$LSREGISTER" -u "$RW_VOLUME/ReWord.app" 2>/dev/null || true
    fi
    # The temporary copies share the bundle id with the installed app: unregister them, or
    # LaunchServices may resolve com.reword.app to a deleted copy (blank notification icon).
    for copy in "$APP" "$STAGE/ReWord.app" "$MNT/ReWord.app"; do
        "$LSREGISTER" -u "$copy" 2>/dev/null || true
    done
    rm -rf "$WORK"
    # SwiftPM leaves lock files named after the derived-data path next to the work folder.
    rm -f "$(dirname "$WORK")"/*"$(basename "$WORK")"*
    sleep 1
    sweep_stale_records >/dev/null
}
trap cleanup EXIT

DMG="dist/ReWord.dmg"
VOLUME="ReWord"
# A DMG opened in Finder would keep serving the old image after it is overwritten, and a mounted
# volume with the same name would make the new one "ReWord 1".
MOUNTED=$(hdiutil info) # captured first: `cmd | grep -q` under pipefail can fail spuriously
if [[ -e "$DMG" ]] && grep -Fq "$PWD/$DMG" <<<"$MOUNTED"; then
    echo "error: $DMG is mounted; eject it first" >&2
    exit 1
fi
if [[ -e "/Volumes/$VOLUME" ]]; then
    echo "error: a volume named $VOLUME is mounted; eject it first" >&2
    exit 1
fi

# Recorded before the build: xcodegen rewrites tracked files such as ReWord/Info.plist.
COMMIT=$(git rev-parse HEAD)
[[ -n "$(git status --porcelain)" ]] && DIRTY=yes || DIRTY=no

echo "==> Building Release"
xcodegen generate --quiet
xcodebuild -project ReWord.xcodeproj -scheme ReWord -configuration Release \
    -derivedDataPath "$WORK/dd" -destination "generic/platform=macOS" \
    ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES \
    -quiet build

echo "==> Checking the app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
codesign --verify --deep --strict "$APP"
# Captured first: `cmd | grep -q` under pipefail fails when grep stops reading early.
ENTITLEMENTS=$(codesign -d --entitlements - "$APP" 2>/dev/null || true)
SIGNATURE=$(codesign -dvv "$APP" 2>&1)
if [[ "$ENTITLEMENTS" == *get-task-allow* ]]; then
    echo "error: the app still has com.apple.security.get-task-allow" >&2
    exit 1
fi
if ! grep -Eq "flags=.*runtime" <<<"$SIGNATURE"; then
    echo "error: the app is not signed with the Hardened Runtime" >&2
    exit 1
fi
ARCHS=$(lipo -archs "$APP/Contents/MacOS/ReWord")
# First Authority line is the signing certificate; none means ad hoc.
AUTHORITY=$(awk '/^Authority=/ { sub(/^Authority=/, ""); print; exit }' <<<"$SIGNATURE")

echo "==> Packing the DMG"
mkdir -p dist "$STAGE/.background" "$MNT"
ditto "$APP" "$STAGE/ReWord.app"
ln -s /Applications "$STAGE/Applications"
swift scripts/make-dmg-background.swift "$STAGE/.background/background.tiff"

# A writable image first: Finder lays out its window and saves the layout in .DS_Store.
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 10 ))
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${SIZE_MB}m" \
    -ov -quiet "$WORK/rw.dmg"
hdiutil attach "$WORK/rw.dmg" -readwrite -noverify -noautoopen -mountpoint "/Volumes/$VOLUME" -quiet
RW_VOLUME="/Volumes/$VOLUME"

echo "==> Laying out the window in Finder"
# Window content 540×380 pt (plus the title bar); positions are icon centres and must match
# scripts/make-dmg-background.swift.
osascript - "$VOLUME" <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    tell application "Finder"
        tell disk volumeName
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set bounds of container window to {200, 120, 740, 528}
            set options to the icon view options of container window
            set arrangement of options to not arranged
            set icon size of options to 128
            set text size of options to 13
            set background picture of options to file ".background:background.tiff"
            set position of item "ReWord.app" of container window to {140, 200}
            set position of item "Applications" of container window to {400, 200}
            close
            open
            update without registering applications
            delay 1
            close
        end tell
    end tell
end run
APPLESCRIPT
[[ -f "$RW_VOLUME/.DS_Store" ]] || { echo "error: Finder saved no window layout" >&2; exit 1; }
rm -rf "$RW_VOLUME/.fseventsd"
sync
hdiutil detach "$RW_VOLUME" -quiet
"$LSREGISTER" -u "$RW_VOLUME/ReWord.app" 2>/dev/null || true
RW_VOLUME=""

rm -f "$DMG" "$DMG.sha256" "$DMG.commit"
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -ov -quiet -o "$DMG"
if [[ -n "$AUTHORITY" ]]; then
    codesign --sign "$AUTHORITY" --timestamp=none "$DMG"
fi

echo "==> Checking the DMG"
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MNT" -quiet
codesign --verify --deep --strict "$MNT/ReWord.app"
for f in .DS_Store .background/background.tiff Applications; do
    [[ -e "$MNT/$f" ]] || { echo "error: $f is missing from the DMG" >&2; exit 1; }
done
hdiutil detach "$MNT" -quiet

(cd dist && shasum -a 256 ReWord.dmg > ReWord.dmg.sha256)
printf 'commit %s\ndirty %s\n' "$COMMIT" "$DIRTY" > "$DMG.commit"

echo
echo "Done: $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
echo "  version   $VERSION ($BUILD)"
echo "  archs     $ARCHS"
echo "  signed    ${AUTHORITY:-ad hoc}"
echo "  sha256    $(cut -d' ' -f1 "$DMG.sha256")"
echo "  commit    $(git rev-parse --short "$COMMIT")$([[ "$DIRTY" == yes ]] && echo ' + uncommitted changes')"
if [[ "$AUTHORITY" != Developer\ ID\ Application:* ]]; then
    echo "  note      not notarized: first launch needs System Settings → Privacy & Security → Open Anyway"
fi
