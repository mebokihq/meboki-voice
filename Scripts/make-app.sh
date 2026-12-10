#!/usr/bin/env bash
# Builds Meboki Voice.app and signs it. Adapted from mebokihq/meboki (Scripts/make-app.sh).
# Usage: Scripts/make-app.sh [--debug] [--install]
#
# Signing identity: SIGN_IDENTITY if set; else a "Developer ID Application" identity from the keychain if there
# is one (hardened runtime + secure timestamp); else the self-signed "Local Code Signing" certificate. Keep using
# the same identity: another one resets the Accessibility and Microphone permissions.
#   --install  copies the app to ~/Applications and opens it
#   --debug    DEBUG configuration (log on)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  IDENTITY="$SIGN_IDENTITY"
else
  IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -1)"
  IDENTITY="${IDENTITY:-Local Code Signing}"
fi
SIGN=(codesign --force --sign "$IDENTITY")
case "$IDENTITY" in
  "Developer ID Application:"*) SIGN+=(--options runtime --timestamp --entitlements "$ROOT/App/MebokiVoice.entitlements") ;;
esac
APP="${MEBOKI_VOICE_APP_DIR:-$ROOT/build/Meboki Voice.app}"

CONFIG=release
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --install) INSTALL=1 ;;
    *) echo "Unknown option $arg"; exit 2 ;;
  esac
done

cd "$ROOT"
swift build -c "$CONFIG" --product MebokiVoice
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MebokiVoice" "$APP/Contents/MacOS/MebokiVoice"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
# SwiftPM resource bundles of the engines (tokenizers, configs), if any.
for bundle in "$BIN_DIR"/*.bundle; do
  [ -e "$bundle" ] && ditto "$bundle" "$APP/Contents/Resources/$(basename "$bundle")"
done
if [ -z "${MEBOKI_VOICE_VERSION:-}" ]; then
  COMMIT="$(git -C "$ROOT" rev-parse --short=7 HEAD 2>/dev/null || true)"
  [ -z "$COMMIT" ] || /usr/libexec/PlistBuddy -c "Add :MebokiVoiceCommit string $COMMIT" "$APP/Contents/Info.plist"
else
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $MEBOKI_VOICE_VERSION" "$APP/Contents/Info.plist"
fi

"${SIGN[@]}" "$APP"
echo "Built $APP (signed with: $IDENTITY)"

if [ "$INSTALL" = 1 ]; then
  DEST="$HOME/Applications/Meboki Voice.app"
  osascript -e 'tell application id "com.meboki.voice" to quit' >/dev/null 2>&1 || true
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  open "$DEST"
  echo "Installed and opened $DEST"
fi
