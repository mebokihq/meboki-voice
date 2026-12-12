#!/usr/bin/env bash
# Builds Meboki Voice.app, bundles Sparkle, and signs everything. Adapted from mebokihq/meboki (Scripts/make-app.sh).
# Usage: Scripts/make-app.sh [--debug] [--install]
#
# Signing identity: SIGN_IDENTITY if set; else a "Developer ID Application" identity from the keychain if there
# is one (hardened runtime + secure timestamp, as notarization needs); else the self-signed "Local Code Signing"
# certificate. Keep using the same identity: another one resets the Accessibility and Microphone permissions.
#   --install  copies the app to ~/Applications and opens it
#   --debug    DEBUG configuration (log on, demo flags)
#
# Updates: a build has an updater only when both are set (a release, or Scripts/test-update.sh):
#   MEBOKI_VOICE_FEED_URL     the appcast address (https; http only on 127.0.0.1 / localhost, for a local test)
#   MEBOKI_VOICE_UPDATE_KEY   the public EdDSA key the updates are signed with (base64)
# Without them the app has no update check and no update rows. Optional, for a release or a test:
#   MEBOKI_VOICE_VERSION, MEBOKI_VOICE_BUILD   CFBundleShortVersionString and CFBundleVersion (default: App/Info.plist)
#                             Without MEBOKI_VOICE_VERSION (a local build) the bundle gets MebokiVoiceCommit, the
#                             7-character git commit, which Settings › About shows next to the version.
#   MEBOKI_VOICE_APP_DIR      where the bundle is built (default: build/Meboki Voice.app)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  IDENTITY="$SIGN_IDENTITY"
else
  IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -1)"
  IDENTITY="${IDENTITY:-Local Code Signing}"
fi
BUNDLE_ID="com.meboki.voice"
SIGN=(codesign --force --sign "$IDENTITY")
case "$IDENTITY" in
  "Developer ID Application:"*) SIGN+=(--options runtime --timestamp) ;;
esac
APP="${MEBOKI_VOICE_APP_DIR:-$ROOT/build/Meboki Voice.app}"

# The What's new text (App/WhatsNew): a broken file stops the build; with MEBOKI_VOICE_VERSION, a missing or
# unchanged entry for that version is a warning here (Scripts/release.sh makes it an error).
/usr/bin/python3 "$ROOT/Scripts/check-whats-new.py"
# (A test version such as 0.1.0-test2 from Scripts/test-update.sh isn't checked.)
if [[ "${MEBOKI_VOICE_VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  /usr/bin/python3 "$ROOT/Scripts/check-whats-new.py" "$MEBOKI_VOICE_VERSION" --warn
fi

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
SPARKLE="$BIN_DIR/Sparkle.framework"
[ -d "$SPARKLE" ] || { echo "Missing $SPARKLE (the Sparkle package didn't build)."; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/MebokiVoice" "$APP/Contents/MacOS/MebokiVoice"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/App/Art/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"   # from App/Art/AppIcon.svg (Scripts/make-art.sh)
ditto "$ROOT/App/WhatsNew" "$APP/Contents/Resources/WhatsNew"             # the What's new window's text and images
# SwiftPM resource bundles of the engines (tokenizers, configs), if any.
for bundle in "$BIN_DIR"/*.bundle; do
  [ -e "$bundle" ] && ditto "$bundle" "$APP/Contents/Resources/$(basename "$bundle")"
done
# The updater framework (symlinks kept). The binary looks for it next to itself in .build; in the bundle it is in
# Contents/Frameworks.
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/MebokiVoice"

PLIST="$APP/Contents/Info.plist"
plist() { /usr/libexec/PlistBuddy -c "$1" "$PLIST"; }
[ -z "${MEBOKI_VOICE_VERSION:-}" ] || plist "Set :CFBundleShortVersionString $MEBOKI_VOICE_VERSION"
[ -z "${MEBOKI_VOICE_BUILD:-}" ] || plist "Set :CFBundleVersion $MEBOKI_VOICE_BUILD"
if [ -z "${MEBOKI_VOICE_VERSION:-}" ]; then
  COMMIT="$(git -C "$ROOT" rev-parse --short=7 HEAD 2>/dev/null || true)"
  [ -z "$COMMIT" ] || plist "Add :MebokiVoiceCommit string $COMMIT"
fi
if [ -n "${MEBOKI_VOICE_FEED_URL:-}" ] || [ -n "${MEBOKI_VOICE_UPDATE_KEY:-}" ]; then
  [ -n "${MEBOKI_VOICE_FEED_URL:-}" ] && [ -n "${MEBOKI_VOICE_UPDATE_KEY:-}" ] || { echo "Set both MEBOKI_VOICE_FEED_URL and MEBOKI_VOICE_UPDATE_KEY."; exit 2; }
  case "$MEBOKI_VOICE_FEED_URL" in
    https://*) ;;
    http://127.0.0.1[:/]*|http://localhost[:/]*)
      # A local test feed: plain HTTP to this Mac only.
      plist "Add :NSAppTransportSecurity dict"
      plist "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" ;;
    *) echo "MEBOKI_VOICE_FEED_URL must be https (or http on 127.0.0.1 / localhost)."; exit 2 ;;
  esac
  plist "Add :SUFeedURL string $MEBOKI_VOICE_FEED_URL"
  plist "Add :SUPublicEDKey string $MEBOKI_VOICE_UPDATE_KEY"
  plist "Add :SUEnableAutomaticChecks bool true"      # on from the first launch; Settings › General and Privacy say so
  plist "Add :SUScheduledCheckInterval integer 86400" # once a day
  plist "Add :SUEnableSystemProfiling bool false"     # nothing about the Mac is sent
  echo "Updater on: $MEBOKI_VOICE_FEED_URL"
fi

# Sign from the inside out: the updater's helpers, the framework, then the app (with the microphone
# entitlement the hardened runtime needs). Same identity every build keeps the permissions.
FW="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
"${SIGN[@]}" "$FW/XPCServices/Installer.xpc"
"${SIGN[@]}" --preserve-metadata=entitlements "$FW/XPCServices/Downloader.xpc"
"${SIGN[@]}" "$FW/Autoupdate"
"${SIGN[@]}" "$FW/Updater.app"
"${SIGN[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
"${SIGN[@]}" --identifier "$BUNDLE_ID" --entitlements "$ROOT/App/MebokiVoice.entitlements" "$APP"
codesign --verify --deep --strict --verbose=1 "$APP"
echo "Built $APP ($CONFIG), signed by $IDENTITY"

if [ "$INSTALL" = 1 ]; then
  DEST="$HOME/Applications/Meboki Voice.app"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  sleep 1
  rm -rf "$DEST"
  mkdir -p "$HOME/Applications"
  ditto "$APP" "$DEST"
  open "$DEST"
  echo "Installed and opened $DEST"
fi
