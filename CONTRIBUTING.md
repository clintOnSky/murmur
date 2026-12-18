# Contributing to Murmur

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Before you start

- **Bugs and ideas:** open an issue with the templates. For a bug, the Murmur version, the Mac and its memory, the
  model, and the app you were typing into make it much quicker to find.
- **Bigger changes:** open an issue first and say what you have in mind, so we can agree on the approach before you
  spend time on it. Small fixes can go straight to a pull request.
- **Security or privacy problems:** don't open an issue. See [SECURITY.md](SECURITY.md).

## What Murmur is for

Everything runs on the Mac. Nothing someone says, types or records is sent anywhere, and a change that needs a cloud
service won't be merged. Murmur should also run well on an 8 GB Apple silicon Mac, so keep memory use small, and
measure before and after when you change models or speed.

## Building

You need an Apple silicon Mac and the Xcode 26 tools. See **Build from source** in the [README](README.md).
`./build.sh` builds whisper.cpp into `vendor/whisper` the first time, then builds and installs Murmur. Without the
maintainer's signing certificate, your build is signed ad hoc, and macOS asks for permissions again after each
rebuild. That's expected.

## Testing

There are no automated tests yet. CI checks that whisper.cpp and Murmur build. Murmur has built-in checks that run on
recordings and type nothing:

- `.build/release/Murmur --selftest clip.wav` transcribes and cleans a recording and prints timings.
- `--livetest clip.wav` shows the live preview's updates.
- `--meetingtest you.wav them.wav` runs the whole meeting-notes pipeline.

Test with real recordings of your own voice, not only `say`. Synthetic speech hides mistakes that real speech shows.
Never commit recordings of other people.

## Pull requests

- Keep each pull request to one change, and explain it the way someone using Murmur would notice it.
- Follow the style of the code around you. Text people read in the app should be short and plain, without jargon.
- Don't add Swift packages or other dependencies without talking about it in an issue first.
- Don't change `VERSION` or `CHANGELOG.md`. The maintainer does that when releasing.

## License

Murmur is licensed under the [GNU General Public License v3.0](LICENSE). By sending a pull request, you agree that
your contribution is licensed the same way.
