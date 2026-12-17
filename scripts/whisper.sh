#!/bin/bash
# Builds whisper.cpp (the speech-to-text engine) from source into vendor/whisper, as static libraries
# with the GPU code inside, so Murmur.app needs nothing from Homebrew. build.sh runs it; it does nothing
# if the right version is already built.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=1.9.4 # Murmur is tested with this version. Change the hash with it.
SHA256=57e280cee375ab02425b806ad5146b99f6eb9357e3c2b31357c8a6af2e2e44ae
OUT=vendor/whisper
STAMP="$OUT/.version"

if [ -f "$OUT/lib/libwhisper.a" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$VERSION" ]; then exit 0; fi
echo "Building Whisper $VERSION (about a minute)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
curl -fsSL -o "$WORK/src.tar.gz" "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$VERSION.tar.gz"
echo "$SHA256  $WORK/src.tar.gz" | shasum -a 256 -c --quiet - || { echo "The Whisper download doesn't match its hash." >&2; exit 1; }
mkdir "$WORK/src"
tar -xzf "$WORK/src.tar.gz" -C "$WORK/src" --strip-components 1

# CMake, only for this build. This version works with the Python that comes with Xcode's tools.
/usr/bin/python3 -m pip install --quiet --disable-pip-version-check --no-deps --only-binary :all: \
  --require-hashes --target "$WORK/python" -r scripts/whisper-requirements.txt
CMAKE="$WORK/python/cmake/data/bin/cmake"

# Static, with the Metal (GPU) code embedded. GGML_NATIVE=OFF: runs on every Apple silicon Mac,
# not only the one that built it.
"$CMAKE" -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_INSTALL_PREFIX="$WORK/install" \
  -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=ON \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_SDL2=OFF >"$WORK/configure.log" 2>&1 ||
  { tail -30 "$WORK/configure.log" >&2; exit 1; }
"$CMAKE" --build "$WORK/build" -j "$(sysctl -n hw.ncpu)" >"$WORK/build.log" 2>&1 ||
  { tail -30 "$WORK/build.log" >&2; exit 1; }
"$CMAKE" --install "$WORK/build" >"$WORK/install.log" 2>&1 || { tail -30 "$WORK/install.log" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
cp -R "$WORK/install/include" "$OUT/include"
mkdir "$OUT/lib"
cp "$WORK/install/lib/"*.a "$OUT/lib/"
echo "$VERSION" > "$STAMP"
echo "Built $OUT: $(cd "$OUT/lib" && ls | tr '\n' ' ')"
