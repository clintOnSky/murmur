#!/bin/zsh
# Builds build/Murmur.app and dist/Murmur.dmg, then installs the app to /Applications.
#   ./build.sh                build, notarize and install (quits a running Murmur)
#   ./build.sh --no-install   build only (what GitHub's release build does)
#   ./build.sh --no-notarize  skip Apple's check: quicker, for trying a change on this Mac only
set -euo pipefail
cd "$(dirname "$0")"
INSTALL=1 NOTARIZE=1
[[ -n "${CI:-}" ]] && INSTALL=0
for a in "$@"; do
  case "$a" in
    --no-install) INSTALL=0 ;;
    --no-notarize) NOTARIZE=0 ;;
    *) echo "Unknown option: $a" >&2; exit 1 ;;
  esac
done
NOTARY_PROFILE="${MURMUR_NOTARY_PROFILE:-reach-notary}" # the Apple notary login, saved once with xcrun notarytool store-credentials

VERSION="$(<VERSION)"
APP_ID="local.murmur.dictation" # changing it makes macOS forget Murmur's permissions
echo "Building Murmur $VERSION"

scripts/whisper.sh # whisper.cpp from source, built into the app, so users install nothing for it
swift build -c release --arch arm64
APP=build/Murmur.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/arm64-apple-macosx/release/Murmur "$APP/Contents/MacOS/Murmur"
cp .build/arm64-apple-macosx/release/MurmurMic "$APP/Contents/MacOS/MurmurMic"   # meeting microphone helper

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

# Signing. macOS ties Microphone, Accessibility and Input Monitoring permission to the certificate, so people
# who update Murmur keep their permissions. An ad-hoc ("-") signature is new on every build, which makes macOS
# forget them.
#  - Developer ID (the maintainer's Apple Developer certificate), when it's in the keychain: Apple then checks
#    ("notarizes") the installer, so Murmur opens on any Mac without a warning.
#  - Otherwise the "Murmur Signing" certificate. On GitHub it comes from the MURMUR_SIGNING_P12 (base64) and
#    MURMUR_SIGNING_PASSWORD secrets; on this Mac it is in the login keychain.
IDENTITY="Murmur Signing"
DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
[[ -n "$DEV_ID" && -z "${MURMUR_SIGNING_P12:-}" ]] && IDENTITY="$DEV_ID"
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
if [[ "$IDENTITY" == "Developer ID"* ]]; then
  # Notarizing needs the hardened runtime and a secure timestamp.
  SIGN_ARGS+=(--options runtime --timestamp --entitlements Murmur.entitlements)
else
  NOTARIZE=0
fi
codesign --force "${SIGN_ARGS[@]}" "$APP/Contents/MacOS/MurmurMic"   # the helper first, then the app around it
codesign --force "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict "$APP"

# Apple's check. It takes a few minutes (much longer the first time); the "ticket" it gives is stapled to the
# app and the installer, so macOS can open them even offline. Apple's servers sometimes answer with an error
# page when busy, so sending is tried 3 times and waiting keeps asking, for up to 6 hours.
json() { /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null; }
notarize() {
  echo "Sending $(basename "$1") to Apple to be notarized…"
  local out id="" verdict="" n
  for n in 1 2 3; do
    out="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --output-format json 2>"$WORK/notary.err")" &&
      id="$(json id <<< "$out")" && [[ -n "$id" ]] && break
    id=""; echo "Couldn't send it (try $n of 3): $(tail -1 "$WORK/notary.err")" >&2; sleep 30
  done
  [[ -n "$id" ]] || { echo "Notarizing failed: Apple's server didn't take it. Try again later." >&2; exit 1; }
  echo "  id: $id"
  for n in $(seq 1 720); do
    verdict="$(xcrun notarytool info "$id" --keychain-profile "$NOTARY_PROFILE" --output-format json 2>/dev/null | json status)" || verdict=""
    case "$verdict" in
      Accepted) echo "  status: Accepted"; return 0 ;;
      Invalid|Rejected)
        echo "  status: $verdict" >&2
        xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        echo "Apple didn't accept it (details above)." >&2; exit 1 ;;
    esac
    (( n % 10 == 0 )) && echo "  still waiting for Apple (${verdict:-no answer}), $((n / 2)) min"
    sleep 30
  done
  echo "Apple hadn't answered after 6 hours. Check later with: xcrun notarytool info $id --keychain-profile $NOTARY_PROFILE" >&2
  exit 1
}
if (( NOTARIZE )); then
  if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "Can't notarize: no '$NOTARY_PROFILE' login saved. Run once:" >&2
    echo "  xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <your Apple ID> --team-id <your Team ID>" >&2
    echo "or build with --no-notarize to skip it." >&2
    exit 1
  fi
  ditto -c -k --keepParent "$APP" "$WORK/Murmur.zip"
  notarize "$WORK/Murmur.zip"
  xcrun stapler staple -q "$APP"
fi

# Installer: the app and a link to Applications.
mkdir -p "$WORK/dmg" dist
cp -R "$APP" "$WORK/dmg/"
ln -s /Applications "$WORK/dmg/Applications"
rm -f dist/Murmur.dmg
hdiutil create -quiet -volname Murmur -srcfolder "$WORK/dmg" -fs APFS -format UDZO dist/Murmur.dmg
if [[ "$IDENTITY" == "Developer ID"* ]]; then
  codesign --force --sign "$IDENTITY" --timestamp dist/Murmur.dmg
fi
if (( NOTARIZE )); then
  notarize dist/Murmur.dmg
  xcrun stapler staple -q dist/Murmur.dmg
fi
echo "Built dist/Murmur.dmg ($(du -h dist/Murmur.dmg | cut -f1 | xargs)), signed with: ${SIGN_ARGS[2]}$( (( NOTARIZE )) && echo ', notarized')"

if (( INSTALL )); then
  pkill -x Murmur 2>/dev/null || true
  rm -rf /Applications/Murmur.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Murmur.app"
fi
