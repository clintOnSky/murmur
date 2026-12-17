#!/bin/bash
# Prints one ID for everything that goes into the app. It changes when any of those files change.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
find Sources Icon/render.swift Package.swift VERSION build.sh scripts/whisper.sh scripts/whisper-requirements.txt \
  -type f ! -name .DS_Store -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-16
