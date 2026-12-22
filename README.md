# Murmur

Hold **Fn** (or a shortcut you choose), talk, let go: your words are typed into whatever app you're in.
Everything runs on this Mac. Speech is transcribed by Whisper (whisper.cpp) and
tidied by built-in rules (or, if you choose, a small local model in Ollama).
Nothing is sent to the internet.

Install it with [Homebrew](https://brew.sh):

    brew install --cask clintonsky/tap/murmur

or download `Murmur.dmg` from [Releases](https://github.com/clintOnSky/murmur/releases). Murmur is free. Found a bug
or have an idea? [Open an issue](https://github.com/clintOnSky/murmur/issues).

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

1. Run `brew install --cask clintonsky/tap/murmur`, or download `Murmur.dmg` from
   [Releases](https://github.com/clintOnSky/murmur/releases) and drag **Murmur** into Applications.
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

**Updating:** run `brew upgrade --cask murmur`, or download the new `Murmur.dmg` and drag it over the old app. Every release is signed with the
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
Or let Claude write them: Settings → Meetings → Notes written by → Claude. It uses Claude Code and your Claude
subscription, is quicker and needs no model on your Mac, but the transcript is sent to Anthropic (audio stays
on your Mac). If Claude can't be reached, the local model writes them.

Meetings are in **Murmur → Meetings**, with Notes, Transcript and My notes tabs, Copy as Markdown and Save.
Files are in `~/Library/Application Support/Murmur/Meetings/<id>/` (`meeting.json`, plus `you.m4a` and
`them.m4a` if "Keep meeting audio" is on). You can also start and stop by hand from the menu or the Meetings page.
**Tell people you're taking notes**; recording laws differ by place.

Test the pipeline without a call: `/Applications/Murmur.app/Contents/MacOS/Murmur --meetingtest you.wav them.wav`
(prints the transcript and notes; `MURMUR_SAVE=1` also saves it as a meeting).

## Settings

**Shortcut**: Settings → Dictation → Shortcut. Click the box and press the keys. Two kinds work:
modifiers held together (fn, ⌃⌥, ⌃⌘…; a single modifier other than fn is refused because it is part
of normal typing), or modifiers plus a key (⌃⌥Space, fn D, F5…). A shortcut with a key is taken over
in every app, so the app in front never sees it; Murmur warns if it would hide Spotlight, input
switching or common ⌘ shortcuts. A voice detector (Silero VAD, built in) checks for a voice before
Whisper runs: if nobody spoke, nothing is typed, and noise before your first word and after your last is
left out, so Whisper can't turn it into "I'm sorry" or "Thank you". Press Esc while the bar says
Transcribing to cancel.

**Put text in by**: Settings → Dictation. **Typing** (default) presses the keys for you, so it works in
remote desktops like Parsec and in apps that block pasting, and leaves your clipboard alone. **Pasting** puts
the text on the clipboard, presses ⌘V and puts your clipboard back: instant for long text, but remote
desktops don't receive it.

**Type again** (⇧⌘') types your last dictation again, or the rest of one that was cut short. **Type
clipboard** (⌃⌘V) types the text you last copied on this Mac, key by key: for remote desktops like Parsec,
where copy and paste don't reach the other computer. Both are pressed, not held, so a remote-control app's
shortcut button can trigger them, and both can be changed in Settings → Dictation. While Murmur types, it
pauses if another app or window takes focus and stops after 4 s, keeping the rest for ⇧⌘'. Esc stops typing, and doesn't reach the app in front.

**Live preview** (macOS 26+): Settings → Dictation → Live preview. While you talk, the floating bar
grows into a small caption card showing what Apple's on-device speech model hears: settled words in
white, its current guess dimmed, the last three lines visible. It is only a preview (rough: ums,
mis-hearings); nothing is typed until you let go, and then Murmur types Whisper's cleaned-up text as
usual. Off by default. Try it on a recording with `/Applications/Murmur.app/Contents/MacOS/Murmur --livetest clip.wav` (prints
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
  Useful for testing accuracy: `/Applications/Murmur.app/Contents/MacOS/Murmur --selftest <file.wav>`.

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

## Copyright
Copyright © 2026 clintOnSky. All rights reserved. Free to install and use.

Murmur builds in whisper.cpp and the Silero voice detector, and downloads OpenAI's Whisper models, all under the
MIT License. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
