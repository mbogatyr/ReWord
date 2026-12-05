#!/bin/bash
# Checks dist/ReWord.dmg independently of scripts/make-release.sh and prints a summary.
# Exit status 0 when every check passes; each failure is printed as "FAIL: …".
#
# Run from anywhere: scripts/verify-release.sh
set -uo pipefail
cd "$(dirname "$0")/.."

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
DMG="dist/ReWord.dmg"
MNT=$(mktemp -d "${TMPDIR:-/tmp}/reword-verify.XXXXXX")
failures=0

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

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
ok() { echo "ok:   $*"; }

cleanup() {
    hdiutil detach "$MNT" -quiet 2>/dev/null || true
    "$LSREGISTER" -u "$MNT/ReWord.app" 2>/dev/null || true
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

[[ -f "$DMG" ]] || { fail "$DMG not found"; exit 1; }
[[ -f "$DMG.sha256" ]] || fail "$DMG.sha256 not found"

if (cd dist && shasum -a 256 -c ReWord.dmg.sha256 >/dev/null 2>&1); then ok "checksum matches"; else fail "checksum does not match $DMG.sha256"; fi
if hdiutil verify "$DMG" -quiet 2>/dev/null; then ok "image verifies"; else fail "hdiutil verify failed"; fi
if codesign --verify "$DMG" 2>/dev/null; then ok "DMG signature valid"; else echo "note: the DMG itself is unsigned (ad hoc build)"; fi

if ! hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MNT" -quiet; then
    fail "cannot mount $DMG"
    exit 1
fi
APP="$MNT/ReWord.app"

for f in ReWord.app Applications .DS_Store .background/background.tiff; do
    [[ -e "$MNT/$f" ]] || fail "$f missing from the DMG"
done
[[ "$(readlink "$MNT/Applications")" == "/Applications" ]] || fail "Applications is not a link to /Applications"

if codesign --verify --deep --strict "$APP" 2>/dev/null; then ok "app signature valid"; else fail "app signature invalid"; fi
SIGNATURE=$(codesign -dvv "$APP" 2>&1)
ENTITLEMENTS=$(codesign -d --entitlements - "$APP" 2>/dev/null || true)
grep -Eq "flags=.*runtime" <<<"$SIGNATURE" && ok "Hardened Runtime on" || fail "Hardened Runtime off"
[[ "$ENTITLEMENTS" == *get-task-allow* ]] && fail "app has get-task-allow" || ok "no get-task-allow"

ARCHS=$(lipo -archs "$APP/Contents/MacOS/ReWord" 2>/dev/null)
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] && ok "universal ($ARCHS)" || fail "not universal ($ARCHS)"

PLIST="$APP/Contents/Info.plist"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null)
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST" 2>/dev/null)
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$PLIST" 2>/dev/null)
[[ "$BUNDLE_ID" == "com.reword.app" ]] && ok "bundle id $BUNDLE_ID" || fail "bundle id is $BUNDLE_ID"
AUTHORITY=$(awk '/^Authority=/ { sub(/^Authority=/, ""); print; exit }' <<<"$SIGNATURE")

echo
echo "version   $VERSION ($BUILD)"
echo "size      $(du -h "$DMG" | cut -f1 | tr -d ' ')"
echo "sha256    $(cut -d' ' -f1 "$DMG.sha256" 2>/dev/null)"
echo "signed    ${AUTHORITY:-ad hoc}"
echo "built     $(stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$DMG")"
if [[ -f "$DMG.commit" ]]; then
    COMMIT=$(awk '$1 == "commit" { print $2 }' "$DMG.commit")
    DIRTY=$(awk '$1 == "dirty" { print $2 }' "$DMG.commit")
    echo "commit    ${COMMIT:0:7}$([[ "$DIRTY" == yes ]] && echo ' + uncommitted changes')"
else
    echo "note: $DMG.commit not found (built by an older make-release.sh)"
fi
if [[ "$AUTHORITY" == Developer\ ID\ Application:* ]]; then
    if xcrun stapler validate "$DMG" >/dev/null 2>&1; then echo "notarized yes"; else echo "notarized no (Developer ID, but no stapled ticket)"; fi
else
    echo "notarized no (needs a Developer ID certificate)"
fi
hdiutil detach "$MNT" -quiet 2>/dev/null || true
sleep 1
while IFS= read -r path; do
    echo "note: removed a stale LaunchServices record: $path"
done < <(sweep_stale_records)
while IFS= read -r path; do
    fail "LaunchServices still lists a deleted copy: $path"
done < <(sweep_stale_records)

echo
if (( failures > 0 )); then
    echo "RESULT: $failures check(s) failed"
    exit 1
fi
echo "RESULT: all checks passed"
