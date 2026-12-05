#!/bin/bash
# Publishes dist/ReWord.dmg as a GitHub release: tag v<version> on the commit the DMG was built
# from, title "ReWord <version>", assets ReWord.dmg and ReWord.dmg.sha256.
#
#   scripts/publish-release.sh --check   checks everything and prints the release notes; changes nothing
#   scripts/publish-release.sh           checks again, then creates the tag and the release
#
# Refuses unless: the tree is clean, the DMG was built from a clean HEAD (dist/ReWord.dmg.commit),
# HEAD is pushed to origin/main, the app version in the DMG matches project.yml, and neither the
# tag nor the release exists yet (bump CFBundleShortVersionString in project.yml for a new release).
set -uo pipefail
cd "$(dirname "$0")/.."

MODE=publish
case "${1:-}" in
    --check) MODE=check ;;
    "") ;;
    *) echo "usage: scripts/publish-release.sh [--check]" >&2; exit 2 ;;
esac

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
DMG="dist/ReWord.dmg"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/reword-publish.XXXXXX")
MNT="$WORK/mnt"
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
ok() { echo "ok:   $*"; }

cleanup() {
    hdiutil detach "$MNT" -quiet 2>/dev/null || true
    "$LSREGISTER" -u "$MNT/ReWord.app" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

# --- GitHub
if gh auth status >/dev/null 2>&1; then ok "gh is signed in"; else fail "gh is not signed in (run: gh auth login)"; fi

# --- Files
for f in "$DMG" "$DMG.sha256" "$DMG.commit"; do
    [[ -f "$f" ]] || fail "$f not found (run scripts/make-release.sh)"
done
if [[ -f "$DMG" && -f "$DMG.sha256" ]]; then
    if (cd dist && shasum -a 256 -c ReWord.dmg.sha256 >/dev/null 2>&1); then ok "checksum matches"; else fail "checksum does not match $DMG.sha256"; fi
fi

# --- Source state
HEAD=$(git rev-parse HEAD)
STATUS=$(git status --porcelain)
[[ -z "$STATUS" ]] && ok "working tree clean" || fail "uncommitted changes: commit them and rebuild"
if [[ -f "$DMG.commit" ]]; then
    BUILT=$(awk '$1 == "commit" { print $2 }' "$DMG.commit")
    BUILT_DIRTY=$(awk '$1 == "dirty" { print $2 }' "$DMG.commit")
    [[ "$BUILT" == "$HEAD" ]] && ok "DMG built from HEAD (${HEAD:0:7})" \
        || fail "DMG built from ${BUILT:0:7}, HEAD is ${HEAD:0:7}: rebuild"
    [[ "$BUILT_DIRTY" == no ]] && ok "DMG built from a clean tree" || fail "DMG built with uncommitted changes: rebuild"
fi
if git fetch --quiet origin main 2>/dev/null; then
    if git merge-base --is-ancestor "$HEAD" origin/main; then ok "HEAD is on origin/main"; else fail "HEAD is not pushed to origin/main"; fi
else
    fail "cannot fetch origin/main"
fi

# --- Version
PROJECT_VERSION=$(sed -n 's/^ *CFBundleShortVersionString: *"\(.*\)"$/\1/p' project.yml | head -1)
VERSION=""
if [[ -f "$DMG" ]] && mkdir -p "$MNT" && hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MNT" -quiet; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MNT/ReWord.app/Contents/Info.plist" 2>/dev/null)
    hdiutil detach "$MNT" -quiet 2>/dev/null || true
else
    fail "cannot mount $DMG"
fi
if [[ -n "$VERSION" && "$VERSION" == "$PROJECT_VERSION" ]]; then
    ok "version $VERSION"
else
    fail "DMG version '$VERSION' differs from project.yml '$PROJECT_VERSION'"
fi
TAG="v$VERSION"
if [[ -n "$VERSION" ]]; then
    if [[ -n "$(git ls-remote --tags origin "refs/tags/$TAG" 2>/dev/null)" ]]; then
        fail "tag $TAG already exists on GitHub: bump CFBundleShortVersionString in project.yml"
    elif gh release view "$TAG" >/dev/null 2>&1; then
        fail "release $TAG already exists on GitHub: bump CFBundleShortVersionString in project.yml"
    else
        ok "tag $TAG is free"
    fi
fi

# --- Release notes
# Previous release: the newest v* tag that is an ancestor of HEAD.
PREVIOUS=""
git fetch --quiet --tags origin 2>/dev/null || true
for t in $(git tag -l 'v*' --sort=-v:refname); do
    if [[ "$t" != "$TAG" ]] && git merge-base --is-ancestor "$t" "$HEAD" 2>/dev/null; then PREVIOUS=$t; break; fi
done
SHA=$(cut -d' ' -f1 "$DMG.sha256" 2>/dev/null)
NOTES="$WORK/notes.md"
{
    echo "Download **ReWord.dmg**, open it and drag ReWord to Applications."
    echo
    echo "**First launch.** This build isn't notarized by Apple, so macOS blocks it the first time. Open ReWord, then go to System Settings → Privacy & Security and click **Open Anyway**."
    echo
    echo "Requires macOS 26 on Apple silicon or Intel."
    echo
    echo "SHA-256: \`$SHA\`"
    echo
    echo "### What's new"
    echo
    if [[ -z "$PREVIOUS" ]]; then
        echo "First public release. See the README for features and setup."
    else
        # Commit subjects without the conventional prefix; features and fixes first, all if none.
        PREFIX='^(feat|fix|perf|docs|chore|refactor|test|build|ci|style)(\([^)]*\))?!?: *'
        SUBJECTS=$(git log --no-merges --format=%s "$PREVIOUS..$HEAD" | grep -E '^(feat|fix|perf)(\(|:|!)' || true)
        [[ -z "$SUBJECTS" ]] && SUBJECTS=$(git log --no-merges --format=%s "$PREVIOUS..$HEAD")
        sed -E "s/$PREFIX//" <<<"$SUBJECTS" | awk 'NF { print "- " toupper(substr($0, 1, 1)) substr($0, 2) }'
        echo
        REPO_URL=$(gh repo view --json url -q .url 2>/dev/null)
        [[ -n "$REPO_URL" ]] && echo "Full list: [$PREVIOUS...$TAG]($REPO_URL/compare/$PREVIOUS...$TAG)"
    fi
} > "$NOTES"

echo
echo "release   ReWord $VERSION ($TAG on ${HEAD:0:7})"
echo "previous  ${PREVIOUS:-none}"
echo "----- notes"
cat "$NOTES"
echo "-----"
echo

if (( failures > 0 )); then
    echo "RESULT: $failures check(s) failed; nothing published"
    exit 1
fi
if [[ "$MODE" == check ]]; then
    echo "RESULT: ready to publish $TAG"
    exit 0
fi

echo "==> Publishing $TAG"
if ! gh release create "$TAG" "$DMG" "$DMG.sha256" --target "$HEAD" --title "ReWord $VERSION" \
        --notes-file "$NOTES"; then
    echo "RESULT: gh release create failed; check GitHub for a partial release or tag" >&2
    exit 1
fi
git fetch --quiet --tags origin 2>/dev/null || true

# Check what GitHub serves: the tag commit and the uploaded asset's digest.
TAG_COMMIT=$(git rev-list -n 1 "$TAG" 2>/dev/null)
[[ "$TAG_COMMIT" == "$HEAD" ]] && ok "tag $TAG points to ${HEAD:0:7}" || fail "tag $TAG points to '${TAG_COMMIT:0:7}'"
DIGEST=$(gh release view "$TAG" --json assets -q '.assets[] | select(.name == "ReWord.dmg") | .digest' 2>/dev/null)
[[ "$DIGEST" == "sha256:$SHA" ]] && ok "uploaded ReWord.dmg matches (sha256)" || fail "uploaded ReWord.dmg digest is '$DIGEST'"
URL=$(gh release view "$TAG" --json url -q .url 2>/dev/null)
echo "url       $URL"
echo
if (( failures > 0 )); then
    echo "RESULT: published, but $failures check(s) failed"
    exit 1
fi
echo "RESULT: published $TAG"
