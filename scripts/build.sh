#!/bin/bash
# Build dist/FanControl.app (universal) and dist/FanControl-<version>.dmg (what Releases ship and
# what the in-app updater downloads; notarizing the dmg covers the app inside).
#   scripts/build.sh [version]
#
# Signing: uses the first "Developer ID Application" identity in the keychain (override with
# SIGN_IDENTITY=..., or SIGN_IDENTITY=- for ad-hoc). Hardened runtime + secure timestamp.
#
# Notarization (skipped when no credentials are configured), either:
#   NOTARY_PROFILE=<name>   a profile saved with `xcrun notarytool store-credentials <name> ...`
#                           (default name: "notary")
#   or APPLE_NOTARY_KEY (.p8 contents or base64), APPLE_NOTARY_KEY_ID, APPLE_NOTARY_ISSUER
set -euo pipefail
cd "$(dirname "$0")/.."

SOURCE_VERSION="$(sed -n 's/^public let fanControlVersion = "\(.*\)"/\1/p' Sources/FanControlCore/Version.swift)"
VERSION="${1:-$SOURCE_VERSION}"
if [[ "$VERSION" != "$SOURCE_VERSION" ]]; then
  echo "version $VERSION != Sources/FanControlCore/Version.swift ($SOURCE_VERSION); bump it first" >&2
  exit 1
fi
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
DIST="dist"
APP="$DIST/FanControl.app"
DMG="$DIST/FanControl-$VERSION.dmg"
WORK="$DIST/.work"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi

echo "==> swift build (universal, release) v$VERSION ($BUILD)"
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -vE 'x86_64 architecture is deprecated' || true
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
[[ -x "$BIN/fanctl" && -x "$BIN/FanControlApp" ]] || { echo "build failed" >&2; exit 1; }

echo "==> assemble $APP"
rm -rf "$APP" "$WORK" "$DMG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents" "$APP/Contents/Library/LaunchDaemons" "$WORK"
cp "$BIN/FanControlApp" "$APP/Contents/MacOS/FanControl"
cp "$BIN/fanctl" "$APP/Contents/MacOS/fanctl"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" packaging/Info.plist > "$APP/Contents/Info.plist"
cp config/config.example.json packaging/uninstall.sh "$APP/Contents/Resources/"
# Declared localizations, so menu items macOS adds itself (Dictation, Emoji, Full Screen...) follow the app's language.
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/zh-Hans.lproj"
cp packaging/xyz.nows.fancontrol.agent.plist "$APP/Contents/Library/LaunchAgents/"
cp packaging/xyz.nows.fancontrol.privileged.plist "$APP/Contents/Library/LaunchDaemons/"

echo "==> icon"
"$APP/Contents/MacOS/FanControl" --render-iconset "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> codesign: $SIGN_IDENTITY"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  SIGN=(--force --options runtime --sign -)
else
  SIGN=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
fi
codesign "${SIGN[@]}" --identifier xyz.nows.fancontrol.privileged "$APP/Contents/MacOS/fanctl"
codesign "${SIGN[@]}" "$APP"
codesign --verify --strict --deep "$APP"

notary_auth() {
  if [[ -n "${APPLE_NOTARY_KEY:-}" ]]; then
    local key="$WORK/AuthKey.p8"
    ( umask 077
      if [[ "$APPLE_NOTARY_KEY" == *"BEGIN PRIVATE KEY"* ]]; then printf '%s\n' "$APPLE_NOTARY_KEY" > "$key"
      else echo "$APPLE_NOTARY_KEY" | base64 --decode > "$key"; fi )
    AUTH=(--key "$key" --key-id "$APPLE_NOTARY_KEY_ID" --issuer "$APPLE_NOTARY_ISSUER")
  elif xcrun notarytool history --keychain-profile "${NOTARY_PROFILE:-notary}" >/dev/null 2>&1; then
    AUTH=(--keychain-profile "${NOTARY_PROFILE:-notary}")
  else
    return 1
  fi
}

notarize() { # <file> : submit, wait, staple
  local out id status
  out="$(xcrun notarytool submit "$1" "${AUTH[@]}" --wait --timeout 30m --output-format json)"
  id="$(echo "$out" | plutil -extract id raw -o - - 2>/dev/null || echo "$out" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')"
  status="$(echo "$out" | plutil -extract status raw -o - - 2>/dev/null || echo "$out" | sed -n 's/.*"status":"\([^"]*\)".*/\1/p')"
  echo "    submission $id: $status"
  if [[ "$status" != "Accepted" ]]; then
    xcrun notarytool log "$id" "${AUTH[@]}" || true
    echo "notarization failed" >&2; exit 1
  fi
  xcrun stapler staple "$1" >/dev/null
}

NOTARIZE=0
if [[ "$SIGN_IDENTITY" != "-" ]] && notary_auth; then NOTARIZE=1; fi

echo "==> dmg"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/FanControl.app"
ln -s /Applications "$STAGE/Applications"
cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
hdiutil create -volname FanControl -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg" >/dev/null
MNT="$(hdiutil attach -nobrowse -noautoopen "$WORK/rw.dmg" | sed -n 's|.*\(/Volumes/.*\)|\1|p' | tail -1)"
SetFile -a C "$MNT" 2>/dev/null || true   # use .VolumeIcon.icns
hdiutil detach "$MNT" -quiet
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
if [[ $NOTARIZE == 1 ]]; then
  echo "==> notarize dmg"
  notarize "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -v "$DMG"
  (cd "$(dirname "$DMG")" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
else
  echo "==> notarization skipped (no credentials; see header of this script)"
fi
hdiutil verify "$DMG" >/dev/null
rm -rf "$WORK"
echo "==> done"
ls -lh "$DMG"
