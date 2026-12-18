#!/bin/zsh
# Builds build/Murmur.app and dist/Murmur.dmg, then installs the app to /Applications.
#   ./build.sh               build and install (quits a running Murmur)
#   ./build.sh --no-install  build only (what GitHub's release build does)
set -euo pipefail
cd "$(dirname "$0")"
INSTALL=1
[[ "${1:-}" == --no-install || -n "${CI:-}" ]] && INSTALL=0

VERSION="$(<VERSION)"
APP_ID="local.murmur.dictation" # changing it makes macOS forget Murmur's permissions
echo "Building Murmur $VERSION"

scripts/whisper.sh # whisper.cpp from source, built into the app, so users install nothing for it
swift build -c release --arch arm64
APP=build/Murmur.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/arm64-apple-macosx/release/Murmur "$APP/Contents/MacOS/Murmur"

# App icon and menu bar glyph, drawn by Icon/render.swift.
[[ -f Icon/out/icon-1024.png ]] || swift Icon/render.swift Icon/out
ICONSET=build/Murmur.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Icon/out/icon-1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Icon/out/icon-1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Murmur.icns"
cp Icon/out/menubar.png "$APP/Contents/Resources/MenuBarIcon.png"
cp Icon/out/menubar@2x.png "$APP/Contents/Resources/MenuBarIcon@2x.png"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"   # GPL text, and whisper.cpp's MIT notice

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Murmur</string>
  <key>CFBundleDisplayName</key><string>Murmur</string>
  <key>CFBundleIdentifier</key><string>$APP_ID</string>
  <key>CFBundleExecutable</key><string>Murmur</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>Murmur</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>MurmurSourceID</key><string>$(scripts/source-id.sh)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Murmur listens while you hold your dictation shortcut and turns your speech into text, entirely on this Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>With live typing on, Murmur uses Apple's on-device speech recognizer to type your words as you talk. Nothing leaves this Mac.</string>
  <key>NSAudioCaptureUsageDescription</key><string>When you take meeting notes, Murmur listens to your Mac's sound to hear the other people on the call. It is transcribed on this Mac and never sent anywhere.</string>
</dict></plist>
PLIST

# Sign with the permanent "Murmur Signing" certificate. macOS ties Microphone, Accessibility and Input
# Monitoring permission to it, so people who update Murmur keep their permissions. An ad-hoc ("-")
# signature is new on every build, which makes macOS forget them. On GitHub the certificate comes from the
# MURMUR_SIGNING_P12 (base64) and MURMUR_SIGNING_PASSWORD secrets; on this Mac it is in the login keychain.
IDENTITY="Murmur Signing"
WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
if [[ -n "${MURMUR_SIGNING_P12:-}" ]]; then
  KEYCHAIN="$WORK/signing.keychain-db"
  KEYCHAIN_PW="$(openssl rand -hex 16)"
  security create-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"
  security set-keychain-settings -lut 3600 "$KEYCHAIN"
  security unlock-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"
  base64 --decode <<< "$MURMUR_SIGNING_P12" > "$WORK/signing.p12"
  security import "$WORK/signing.p12" -k "$KEYCHAIN" -P "${MURMUR_SIGNING_PASSWORD:-}" -T /usr/bin/codesign >/dev/null
  rm -f "$WORK/signing.p12"
  # Lets codesign use the key without a "codesign wants to use your keychain" prompt, which would hang on GitHub.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PW" "$KEYCHAIN" >/dev/null
  OLD_KEYCHAINS=()
  while IFS= read -r k; do OLD_KEYCHAINS+=("$(xargs <<< "$k")"); done < <(security list-keychains -d user)
  security list-keychains -d user -s "$KEYCHAIN" "${OLD_KEYCHAINS[@]}"
  restore_keychains() { security list-keychains -d user -s "${OLD_KEYCHAINS[@]}"; security delete-keychain "$KEYCHAIN" 2>/dev/null || true; }
  trap 'restore_keychains; cleanup' EXIT
  SIGN_ARGS=(--sign "$IDENTITY" --keychain "$KEYCHAIN")
elif security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  SIGN_ARGS=(--sign "$IDENTITY")
elif [[ -n "${CI:-}" ]]; then
  echo "The MURMUR_SIGNING_P12 secret is missing. Without it, everyone who updates would have to allow Murmur again." >&2
  exit 1
else
  echo "Warning: no 'Murmur Signing' certificate on this Mac, so this build is signed ad hoc: macOS will ask for"
  echo "its permissions again after every rebuild, and it can't be released."
  SIGN_ARGS=(--sign -)
fi
codesign --force "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict "$APP"

# Installer: the app and a link to Applications.
mkdir -p "$WORK/dmg" dist
cp -R "$APP" "$WORK/dmg/"
ln -s /Applications "$WORK/dmg/Applications"
rm -f dist/Murmur.dmg
hdiutil create -quiet -volname Murmur -srcfolder "$WORK/dmg" -fs APFS -format UDZO dist/Murmur.dmg
echo "Built dist/Murmur.dmg ($(du -h dist/Murmur.dmg | cut -f1 | xargs)), signed with: ${SIGN_ARGS[2]}"

if (( INSTALL )); then
  pkill -x Murmur 2>/dev/null || true
  rm -rf /Applications/Murmur.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Murmur.app"
fi
