---
name: release
description: Build the ReWord release DMG with scripts/make-release.sh, verify it with scripts/verify-release.sh and report the result. Only when the user types /release.
disable-model-invocation: true
allowed-tools: Bash(scripts/make-release.sh), Bash(scripts/verify-release.sh), Bash(git status:*), Bash(git log:*), Bash(git rev-parse:*)
---

# /release — build, verify and report the release DMG

Talk to the user in Russian (project rule). Do not commit, push, upload or publish anything: this
command only produces `dist/ReWord.dmg` and `dist/ReWord.dmg.sha256` (gitignored).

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
