# Changelog

What changed in each Murmur release. The newest is at the top.
Add a section for the new version before releasing: `scripts/release.sh` publishes that section as the
release notes, and stops if it is missing.

## 1.3.0 · 2026-12-18

### Changed
- **Notarized by Apple.** Murmur is now signed with a Developer ID certificate and checked by Apple, so it opens
  on any Mac without "can't be checked" or Open Anyway. After updating, macOS asks once more for Microphone,
  Accessibility and Input Monitoring, because the signature changed. If Murmur is already listed there but
  doesn't work, turn it off and on again.

### Fixed
- **Meeting notes hear you during calls.** Call apps like WhatsApp hold the microphone in Apple's voice-processing
  mode, and macOS could then give Murmur nothing but silence, so "You" was empty. Murmur now listens through a
  small helper that uses the same mode, which also keeps the other person's voice from the speakers out of
  your side. If the microphone still goes quiet, Murmur restarts it and warns you.
- **Long calls keep recording you.** Your side no longer stops partway through a long meeting.
- **Browser calls are noticed** even when the call's window is on another desktop.

### Added
- When a meeting ends, a "Meeting saved" card appears straight away, on the screen you're using, with Open and
  Show files.

## 1.2.1 · 2026-12-17

### Changed
- **Live typing is now Live preview.** Typing Apple's rough words into your app and swapping them afterwards was
  unreliable in terminals and editors. Now your words show in the floating bar while you talk, and only Whisper's
  cleaned-up text is typed when you let go. Settings › Dictation › Live preview (off by default; if you had Live
  typing on, turn this on again).
- **Redesigned floating bar.** One dark surface that grows from the listening pill into a caption card, with
  settled words in white and Apple's guess dimmed. Respects Reduce Motion and Reduce Transparency.
- **Livelier level meter.** It now follows loudness the way you hear it, so normal speech moves the bars.
- **Calmer, more Mac-like window.** Settings is laid out like System Settings, the app uses your Mac's accent
  colour, and the home page is a plain History list with a one-line word count instead of stat cards.
- **Meetings.** A native Record button, Copy plus a "…" menu instead of a row of icons, and specific note titles
  instead of "Meeting Summary".
- **Styles.** "All other apps" is a row in the apps list instead of a "Default" badge on a card.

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
