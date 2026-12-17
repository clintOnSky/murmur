# Changelog

What changed in each Murmur release. The newest is at the top.
Add a section for the new version before releasing: `scripts/release.sh` publishes that section as the
release notes, and stops if it is missing.

## 1.2.0 · 2026-12-17

The first release on GitHub.

### New
- **Live typing** (macOS 26 or later). Settings › Dictation › Live typing. Your words appear as you talk, using
  Apple's on-device speech model. When you let go, Murmur swaps them for Whisper's cleaned-up text. If you typed or
  clicked somewhere else meanwhile, the live words stay and the clean text goes to your clipboard.
- **Choose your shortcut.** Settings › Dictation › Shortcut. Hold modifiers together (fn, ⌃⌥…) or modifiers plus a
  key (⌃⌥Space…). Murmur warns about shortcuts that clash with Spotlight or common ⌘ shortcuts.
- **Nothing to install.** Whisper is built into the app, and the speech model downloads itself the first time
  (574 MB, checked against its published checksum).

### Faster
- The first dictation after a break is as quick as the rest: pressing the shortcut wakes Whisper and the AI cleanup
  model while you talk. Text arrives about 2.3 s after you let go.

### Fixed
- A quick accidental press no longer types "What?" or copies anything.
