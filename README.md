# Murmur

Hold **Fn** (or a shortcut you choose), talk, let go: your words are typed into whatever app you're in.
Everything runs on this Mac. Speech is transcribed by Whisper (whisper.cpp) and
tidied by built-in rules (or, if you choose, a small local model in Ollama).
Nothing is sent to the internet.

Murmur is free and open source under the [GPL-3.0](LICENSE). Get the latest installer from
[Releases](https://github.com/clintOnSky/murmur/releases). Bug reports, ideas and pull requests are welcome: see
[CONTRIBUTING.md](CONTRIBUTING.md).

## How it compares to Wispr Flow

| | Wispr Flow | Murmur |
|---|---|---|
| Hold-to-talk on Fn or your own shortcut | ✓ | ✓ |
| Transcription | Their servers | Whisper large-v3-turbo, on your Mac |
| Cleanup (fillers, self-corrections, punctuation) | Large hosted AI models | Built-in rules (no extra memory), or a small Ollama model (qwen3:0.6b, ~0.4 GB) |
| Personal dictionary + replacements | ✓ | ✓ (`vocabulary`, `replacements` in settings) |
| Tone per app | ✓ | ✓ (`appStyles`, `styles` in settings) |
| History, stats, search | ✓ | ✓ (Murmur window → Home) |
| Meeting notes (Zoom, Meet, Teams, FaceTime, Slack…) | ✓ (transcribed in their cloud) | ✓ (transcribed and summarized on your Mac) |
| Clipboard kept intact after pasting | ✓ | ✓ |
| Reads the text box for context, command mode, snippets, onboarding, speaker names, sync | ✓ | not yet |

## Install

Needs an Apple silicon Mac (M1 or later) with macOS 14 or later; live preview needs macOS 26.

1. Download `Murmur.dmg` from the repo's **Releases** page and drag **Murmur** into Applications.
2. Open it. From 1.3.0 Murmur is notarized by Apple, so it opens like any other app; macOS may ask once whether
   to open an app downloaded from the internet. (Older versions weren't: they needed **Open Anyway** in
   System Settings → Privacy & Security.) Updating from 1.2.1 or older, macOS asks once more for Murmur's
   permissions, because it's signed with a new certificate.
3. Its icon (three bars and a cursor) appears in the menu bar. The first time, it downloads the
   speech model (574 MB) and readies it, which can take a few minutes; the window's status line shows
   the progress. **Open Murmur…** in the menu (or opening the app again) shows the window.
4. Allow it in **System Settings → Privacy & Security** under
   **Input Monitoring** (to notice your shortcut), **Accessibility** (to type and paste) and **Microphone**.
5. **System Settings → Keyboard → "Press 🌐 key to" → Do Nothing**,
   so Fn doesn't also open emoji or Apple's own dictation.
6. Quit Murmur from its menu and open it again.
7. **Quit Wispr Flow** (or change its shortcut), or both apps will grab Fn.

**Updating:** download the new `Murmur.dmg` and drag it over the old app. Every release is signed with the
same certificate, so macOS keeps Murmur's permissions: there is nothing to allow again.

**AI cleanup (optional):** Murmur's built-in rules need nothing else. For AI cleanup and meeting notes, install
[Ollama](https://ollama.com) (`brew install ollama && brew services start ollama`); Settings offers to fetch the
model.

## Meeting notes

When a call app starts using your microphone (Zoom, Teams, FaceTime, Slack, Discord, Webex, or Google Meet,
Zoom, Teams, Whereby or Jitsi in a browser), a card in the top-right corner asks **Take notes for this call?**
Nothing joins the call. Murmur records two sides:

- **You**: your microphone.
- **Them**: your Mac's sound, through a Core Audio tap (macOS 14.2+). macOS asks for
  **System Audio Recording** permission the first time. Without it, only your microphone is recorded.

Whisper transcribes each side in 20–30 second pieces during the call. With speakers instead of headphones,
lines your mic only picked up from the speakers are dropped. When the call ends, a card counts down 15 seconds
(**Keep recording** if it hasn't ended). The local Ollama model then writes a title, a summary, key points,
decisions, action items and open questions. It loads only for this and is freed right after.
`qwen2.5:3b` (1.9 GB) is recommended for notes; small models still get details wrong, so check against the transcript.

Meetings are in **Murmur → Meetings**, with Notes, Transcript and My notes tabs, Copy as Markdown and Save.
Files are in `~/Library/Application Support/Murmur/Meetings/<id>/` (`meeting.json`, plus `you.m4a` and
`them.m4a` if "Keep meeting audio" is on). You can also start and stop by hand from the menu or the Meetings page.
**Tell people you're taking notes**; recording laws differ by place.

Test the pipeline without a call: `.build/release/Murmur --meetingtest you.wav them.wav`
(prints the transcript and notes; `MURMUR_SAVE=1` also saves it as a meeting).

## Settings

**Shortcut**: Settings → Dictation → Shortcut. Click the box and press the keys. Two kinds work:
modifiers held together (fn, ⌃⌥, ⌃⌘…; a single modifier other than fn is refused because it is part
of normal typing), or modifiers plus a key (⌃⌥Space, fn D, F5…). A shortcut with a key is taken over
in every app, so the app in front never sees it; Murmur warns if it would hide Spotlight, input
switching or common ⌘ shortcuts. Speech shorter than 0.35 s, and Whisper's stock phrases from near
silence ("What?", "Thank you"), are never typed.

**Live preview** (macOS 26+): Settings → Dictation → Live preview. While you talk, the floating bar
grows into a small caption card showing what Apple's on-device speech model hears: settled words in
white, its current guess dimmed, the last three lines visible. It is only a preview (rough: ums,
mis-hearings); nothing is typed until you let go, and then Murmur types Whisper's cleaned-up text as
usual. Off by default. Try it on a recording with `.build/release/Murmur --livetest clip.wav` (prints
what the preview shows and when) or `--overlaydemo clip.wav` (shows it in the floating bar).

**Murmur → Settings** covers the common options. Every option, including the ones below, is in
`~/Library/Application Support/Murmur/settings.json` (Settings → Settings file → Edit…, then Reload).

- `vocabulary`: names and words to spell your way.
- `replacements`: spoken phrase → typed text, e.g. `"my address": "12 Example Street"`.
- `appStyles`: app bundle id → style (`casual`, `formal`, `neutral`, `verbatim`).
  Find an app's id with `osascript -e 'id of app "Notes"'`.
- `styles`: what each style means, in plain words. Add your own.
- `language`: `"en"` by default. `"auto"` detects the language but adds about 2 s to every dictation.
- `whisperModel`: a file in the `models` folder. Smaller/faster: `ggml-small.en-q5_1.bin`.
- `cleanup`: `"rules"` (default: removes um/uh, stutters, "scratch that", fixes capitals; no extra memory),
  `"ai"` (rules plus a local Ollama model that also fixes "Tuesday, no, Wednesday"), or `"off"`.
  Also in the menu: **Cleanup → Rules / AI / Off**. Pick or download the AI model in Settings.
- `ollamaModel`: `qwen3:0.6b` (default, ~0.4 GB while loaded) or `qwen2.5:3b` (a little smarter, ~2 GB).
- `aiKeepAlive`: how long the AI model stays in memory after a dictation (`"5m"`). Switching cleanup away from AI unloads it at once.
- `meetingDetection` (offer notes when a call starts), `meetingModel` (empty = best installed), `keepMeetingAudio`.
- `keepRecordings`: how many recent dictations to keep as .wav files in the `recordings` folder (default 10, `0` = none).
  Useful for testing accuracy: `.build/release/Murmur --selftest <file.wav>`.

### How AI cleanup stays safe with a tiny model

The model may only delete words, fix punctuation and capitals, and spell your vocabulary words.
Murmur checks every reply: deleted words must be a stray word, fillers, or the mistake right before a
correction word ("Fifth Street, I mean Sixth Street"). Any added or changed word, an answer to your
text, or a dropped phrase is rejected and the rules version is typed instead.

Tested on 20 dictations on an 8 GB M1 (Dec 2026):

| Model | Passed | Memory | Time |
|---|---|---|---|
| qwen3:0.6b | 16/20, misses are always safe | 0.4 GB | 0.3 s |
| qwen2.5:1.5b | 16/20, one bad edit | 1.1 GB | 0.6 s |
| qwen2.5:3b | 19/20 | 2.0 GB | 1.1 s |
| llama3.2:1b, gemma3:1b, lfm3:1.7b, qwen3:1.7b | 7–10/14 | 0.9–1.7 GB | |

## Speed

Long dictations are transcribed in pieces while you are still talking, cut at natural pauses
(measured against your room's background noise), so text is ready about 2.3–2.8 s after you let go
of Fn, however long you spoke (it was 4.5–7.9 s). The two fixes: language set to English (auto-detect
cost ~2 s) and transcribing during the dictation.

Pressing the shortcut also warms things up: if Whisper has been idle for over a minute it runs a tiny
pass, and the AI cleanup model starts loading (a cold load cost ~2.5 s). So the first dictation after
a break is as fast as the rest: about 2.3 s after you let go, plus 0.2–0.5 s for AI cleanup.

The ~2.2 s that remains is the large-v3-turbo model reading the last piece on an M1, whatever its
length. A smaller model (Settings → Speech model → Small; it downloads itself) is several times faster but mis-hears more. Live
typing hides the wait instead: you see words while you talk.

Not used: guessing ahead (transcribing the last piece at the first pause in case you let go). You
usually let go within 0.4 s of finishing, so it rarely helped, and a wasted guess can't be stopped
on the GPU, which made the real result later.

Not used: shrinking Whisper's 30 s listening window. It made short clips 4x faster but caused
mis-hearings ("older Macs" → "Ollamax") and dropped sentences. The code is still there
(`fitAudioContext`) for testing: `MURMUR_FITCTX=1 .build/release/Murmur --selftest clip.wav`.

## Build from source

```sh
./build.sh               # builds build/Murmur.app and dist/Murmur.dmg, installs to /Applications
./build.sh --no-install  # build only
```

Needs the Xcode 26 tools (for the macOS 26 speech APIs) and an internet connection. The first build
downloads whisper.cpp's source at a pinned version, checks its hash and builds it into `vendor/whisper`
(`scripts/whisper.sh`, about 30 s), with the GPU code inside, so Murmur needs nothing from Homebrew. The
icon is drawn in code: `swift Icon/render.swift Icon/out` redraws it.

Tests on recordings (they print timings; nothing is typed):
`.build/release/Murmur --selftest clip.wav`, `--livetest clip.wav`, `--meetingtest you.wav them.wav`,
`--download ggml-small.en-q5_1.bin`.

## Releasing

Raise the version in `VERSION`, add a section for it at the top of `CHANGELOG.md` (what changed, for
people using Murmur), commit and push. The changelog section becomes the release notes; releasing stops if
it is missing. Then choose where the installer comes from:

- **This Mac:** `./build.sh`, try the app, then `scripts/release.sh local`. This uploads `dist/Murmur.dmg`
  and uses no GitHub build time. It stops if the installer wasn't built from the code on `main`, isn't
  signed with the Developer ID certificate, or isn't notarized.
- **GitHub:** `scripts/release.sh github` is off until GitHub can notarize too.

Both add the version tag. Pushing code or tags never starts a build.

### Signing certificate
Releases are signed with the maintainer's **Developer ID Application** certificate, and `./build.sh` has Apple
notarize the app and the installer (a few minutes; `--no-notarize` skips it for a quick local build). That needs
the notary login saved once: `xcrun notarytool store-credentials reach-notary --apple-id <Apple ID> --team-id
<Team ID>`, with an app-specific password from account.apple.com. macOS ties Murmur's permissions to the
certificate, so every update must use the same one.

Without a Developer ID certificate, builds are signed with the **Murmur Signing** certificate instead. On this
Mac it's in the login keychain; GitHub uses the `MURMUR_SIGNING_P12` and `MURMUR_SIGNING_PASSWORD` secrets. A backup is in
`~/Documents/Signing Certificates/Murmur Signing.p12` (its password is in Keychain Access under
"Murmur Signing p12 password"). Keep it: a build signed with any other certificate makes everyone allow
Murmur again. Without it, `./build.sh` still works but signs ad hoc, and that build loses its permissions on
every rebuild.

## Contributing
See [CONTRIBUTING.md](CONTRIBUTING.md) for building, testing and sending pull requests. Report security or privacy
problems privately as [SECURITY.md](SECURITY.md) describes, not as issues. Everyone taking part follows the
[code of conduct](CODE_OF_CONDUCT.md).

## License
Copyright © 2026 clintOnSky and contributors.

Murmur is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License,
version 3 or (at your option) any later version. It comes with no warranty. See [LICENSE](LICENSE). An app built on
Murmur that's shared with others must also be released, with its source, under the GPL.

Murmur builds in whisper.cpp (MIT License) and downloads OpenAI's Whisper models (MIT License). See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
