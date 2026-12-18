# Security and privacy

Murmur hears everything said while it's listening and can type into any app, so security and privacy problems
matter a lot here. Thank you for reporting them carefully.

## Reporting a problem

Please **don't open a public issue**. Report it privately instead:
[Security › Report a vulnerability](https://github.com/clintOnSky/murmur/security/advisories/new). Only the maintainer
can see the report.

Say what could happen, what someone would need to make it happen, and the steps to show it. This is a personal
project maintained in spare time, so replies are best-effort. You'll get an answer and credit in the fix's release
notes, unless you'd rather not be named.

## What's in scope

- Anything that sends audio, transcripts, notes or clipboard contents off the Mac
- Model downloads: anything that gets past the SHA-256 check
- The keyboard shortcut monitor and typing into other apps (Accessibility and Input Monitoring)
- Meeting recordings and transcripts saved on disk, and who can read them
- What Murmur sends to a local Ollama server

Only the latest release gets fixes.
