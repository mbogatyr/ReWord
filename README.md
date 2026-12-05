# ReWord

A macOS menu bar app: select text in any app, press a hotkey, and ReWord sends the text to a language model (OpenAI, Claude, Gemini, LM Studio or any OpenAI-compatible server) and replaces the selection with the result. Actions ("Paraphrase", "Fix the errors", "Translate RU↔EN", "Corporate style" and your own) are configurable: each has its own instruction, provider, model and hotkey.

Local models through LM Studio are free, need no API keys, and your text never leaves your Mac.

## Download

**[Download ReWord.dmg](https://github.com/mbogatyr/ReWord/releases/latest/download/ReWord.dmg)** — the latest release, for macOS 26 on Apple silicon or Intel. Other versions and checksums are on the [Releases](https://github.com/mbogatyr/ReWord/releases) page.

Open the DMG and drag ReWord to Applications. The build isn't notarized by Apple, so macOS blocks it the first time: open ReWord, then go to System Settings → Privacy & Security and click **Open Anyway**. Then continue with [First launch](#first-launch).

## Build requirements

- macOS 26, Xcode
- XcodeGen: `brew install xcodegen`

## Build and run

```sh
swift test --package-path Packages/ReWordKit
xcodegen generate && xcodebuild -project ReWord.xcodeproj -scheme ReWord -configuration Debug -derivedDataPath build build
python3 scripts/check-translations.py
open build/Build/Products/Debug/ReWord.app
```

## First launch

1. Grant access: System Settings → Privacy & Security → Accessibility → turn on ReWord.
2. Allow notifications: errors and LM Studio start-up messages arrive through them. Their status is shown in Settings → General.
3. Open Settings (menu bar icon → "Settings…") and set up:
   - **AI Providers** — API keys (stored only in the Keychain), addresses, default models. A green check in the list means the provider is ready.
   - **LM Studio** — path to `lms`, server address, default model, idle unload time.
   - **Actions** — instructions, providers, models and hotkeys. Providers without a key (or the custom provider without an address) are disabled in the list.

The quick actions menu defaults to ⌃⌥R.

If the ReWord icon doesn't fit in the menu bar (on MacBooks with a camera notch, extra icons are hidden), open ReWord again from Spotlight or Applications — Settings will open. You can also ⌘-drag the icon closer to the clock.

## Default models

If an action has no model, the provider's default model is used. If that isn't set either, ReWord asks the provider's newest model once which of its models is the cheapest and fastest for text editing, and remembers the answer after the first successful replacement. If the provider retires the saved model, ReWord picks a new one and tells you.

## Behavior

- In terminals the result only goes to the clipboard (nothing is pasted).
- If focus has left the original app, the result isn't pasted; it goes to History.
- Esc or pressing the same hotkey again cancels; while one action runs, others are ignored.
- The selected text length is limited (20,000 characters by default, configurable in General); longer text isn't sent.
- History is kept in memory only and is erased on quit — selected text never reaches the disk.
- Plain text only (formatting isn't preserved).
- On an error the icon flashes red, a sound plays, a notification titled Couldn’t run “<action>” shows the error and what the provider replied, and the menu shows a "⚠ …" item with the same text.

## LM Studio

- Download [LM Studio](https://lmstudio.ai) and a model in it (for example, Gemma 4 E4B), then pick it as the default model on the LM Studio tab.
- If the server is off, ReWord starts it (via `lms`, `~/.lmstudio/bin/lms` by default) and shows a notification. A server started by ReWord isn't stopped automatically.
- ReWord keeps one model of its own loaded: switching to an action with another model unloads the previous one. Models you loaded manually in LM Studio are left alone.
- A model loaded by ReWord unloads itself after inactivity (15 minutes by default; "Never" is available).
- ReWord menu → LM Studio starts or stops the server.
- The `lms` tool wakes LM Studio's background service, so ReWord calls it only on your request and when an LM Studio action runs; the server status is checked over HTTP.

## Interface language

The interface is in Russian or English: Settings → General → "Interface language". The default, "As in system", is Russian if Russian is above English in the macOS language list, otherwise English. A new language applies after a restart ("Restart now" button). Existing actions aren't renamed; model prompts stay in English.

UI strings live in `ReWord/Localizable.xcstrings` and `Packages/ReWordKit/Sources/ReWordKit/Localizable.xcstrings` (keys are the Russian text). After building, check translations: `python3 scripts/check-translations.py` (`--sync` adds new strings from the code to the catalog).

## Code signing

By default the build is signed ad hoc, so after every rebuild macOS asks again for Accessibility and for Keychain access to the API keys. To stop that, sign with your own certificate:

1. Add your Apple ID in Xcode → Settings → Accounts (a free Personal Team works) and create an Apple Development certificate (Manage Certificates → +).
2. Make sure the certificate is valid: `security find-identity -v -p codesigning`. If it isn't listed, install the [Apple WWDR G3](https://www.apple.com/certificateauthority/) intermediate certificate.
3. Copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` (it's in .gitignore) and set your `DEVELOPMENT_TEAM`; if automatic signing fails, use `CODE_SIGN_STYLE = Manual`.
4. Run `xcodegen generate` and rebuild.

If the Accessibility permission gets stuck:

```sh
tccutil reset Accessibility com.reword.app
```

and turn ReWord on in the list again.

The build uses the Hardened Runtime, so foreign code can't be injected into ReWord to borrow its permissions.

## Release

```sh
scripts/make-release.sh
```

builds a universal Release app and writes `dist/ReWord.dmg` with `dist/ReWord.dmg.sha256` (no version in the file names or the DMG window title); `dist/` is gitignored. The DMG window shows the app, an Applications link and a trail of sparkles between them (drawn by `scripts/make-dmg-background.swift`). Finder lays the window out through AppleScript, so the first run asks to let the terminal control Finder. The version comes from `CFBundleShortVersionString` in `project.yml`. The app is signed as set in `Config/Signing*.xcconfig`, with the Hardened Runtime and without the debugging entitlement.

`scripts/verify-release.sh` checks the result independently (checksum, signatures, Hardened Runtime, architectures, DMG contents).

`scripts/publish-release.sh` publishes the DMG as a GitHub release: tag `v<version>` on the commit the DMG was built from, with `ReWord.dmg` and `ReWord.dmg.sha256` attached and release notes built from the commit subjects since the previous tag. It refuses unless the tree is clean, the DMG was built from that clean commit, the commit is pushed to `origin/main` and the tag is free (raise `CFBundleShortVersionString` for a new release). `--check` runs the checks and prints the notes without publishing.

In Claude Code, `/release` builds, verifies, reports and, after you confirm, publishes.

Without a Developer ID certificate the build isn't notarized, so on first launch macOS refuses to open it: open it from System Settings → Privacy & Security → Open Anyway.

## Icon

The app icon is drawn by a script: `swift scripts/make-app-icon.swift` (from the repository root) rewrites `ReWord/Assets.xcassets/AppIcon.appiconset`.
