---
name: release
description: Build the ReWord release DMG with scripts/make-release.sh, verify it with scripts/verify-release.sh, report the result and, after the user confirms, publish it as a GitHub release with scripts/publish-release.sh. Only when the user types /release.
disable-model-invocation: true
allowed-tools: Bash(scripts/make-release.sh), Bash(scripts/verify-release.sh), Bash(scripts/publish-release.sh --check), Bash(git status:*), Bash(git log:*), Bash(git rev-parse:*)
---

# /release — build, verify, report and publish the release DMG

Talk to the user in Russian (project rule). This command produces `dist/ReWord.dmg`,
`dist/ReWord.dmg.sha256` and `dist/ReWord.dmg.commit` (gitignored) and may publish them as a
GitHub release, only after the user says yes in chat (step 5). Never commit or push, and never
change the version: those are the user's calls.

## 1. Note what is being released

Run from the repository root:

```sh
git rev-parse --abbrev-ref HEAD
git log -1 --format='%h %s'
git status --short
```

If `git status` shows changes, the release includes uncommitted work: go on, but say so in the
report. Do not stash, commit or discard anything.

## 2. Build

Run `scripts/make-release.sh` with a 10-minute timeout (the build takes 1–3 minutes). Before
running it, tell the user in one line that macOS may ask to let the terminal control Finder
(needed once to lay out the DMG window) and that they should allow it.

If it fails, stop here and report: the step that failed (`==> …` line) and the error lines, then
the likely cause and fix:

- `… is mounted; eject it first` or `a volume named ReWord is mounted` — eject the ReWord disk
  in Finder and run /release again.
- `Finder saved no window layout` or an AppleScript error such as "Not authorized to send Apple
  events" — allow control of Finder in System Settings → Privacy & Security → Automation.
- A compiler or signing error — quote it; do not change code or settings to make it pass.

Do not retry automatically.

## 3. Verify

Run `scripts/verify-release.sh`. It checks the files independently and ends with
`RESULT: all checks passed` (exit 0) or `RESULT: N check(s) failed` with `FAIL:` lines. Lines
starting with `note:` are informational.

## 4. Report

A short message in Russian:

- First line: ✅ «Релиз готов» or ❌ «Релиз не прошёл проверку» / «Сборка не удалась».
- Version and build, branch and commit (plus «с незакоммиченными изменениями» if any).
- `dist/ReWord.dmg` as a link, its size and SHA-256, architectures, the signing certificate.
- Notarization: if not notarized, remind that on first launch users open the app through
  System Settings → Privacy & Security → «Всё равно открыть».
- Every `FAIL:` line explained in plain words with what to do; mention `note:` lines briefly.

Say plainly what was not checked: the DMG was not opened on another Mac, and the window's look
is not checked visually.

If the build or the verification failed, stop after the report.

## 5. Publish to GitHub (only after a yes)

Run `scripts/publish-release.sh --check`. It changes nothing: it checks that the tree is clean,
the DMG was built from a clean HEAD, HEAD is pushed to origin/main, the DMG version matches
`project.yml` and the tag `v<version>` is free, then prints the release notes.

- `RESULT: … check(s) failed` — explain each `FAIL:` line with the fix and stop: uncommitted
  changes → commit, push and run /release again; HEAD not on origin/main → push main; tag
  already exists → raise `CFBundleShortVersionString` in `project.yml` (ask the user for the
  number, do not pick it), commit, push, run /release again. Do not publish.
- `RESULT: ready to publish v<version>` — show the release notes and ask in chat, each time:
  «Опубликовать ReWord <version> на GitHub (тег v<version>)?» Publishing is public and
  outward-facing: an earlier yes, in this or another run, does not count.

On a clear yes, run `scripts/publish-release.sh` (no flag). It checks again, creates the tag on
the built commit and the release with `ReWord.dmg` and `ReWord.dmg.sha256`, then checks that the
tag points to HEAD and that GitHub's digest of the uploaded DMG matches. Report the release URL
and the result. If `gh release create` failed, quote the error and say whether a partial release
or tag may exist on GitHub; do not delete anything there yourself.
