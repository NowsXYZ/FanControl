#!/bin/bash
# Build FanControl.app (universal) and FanControl-<version>.pkg into dist/.
#   scripts/build.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.1.0}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
DIST="dist"
APP="$DIST/FanControl.app"
WORK="$DIST/.work"

echo "==> swift build (universal, release) v$VERSION ($BUILD)"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

echo "==> assemble $APP"
rm -rf "$APP" "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents" "$WORK"
cp "$BIN/FanControlApp" "$APP/Contents/MacOS/FanControl"
cp "$BIN/fanctl" "$APP/Contents/MacOS/fanctl"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" packaging/Info.plist > "$APP/Contents/Info.plist"
cp config/config.example.json "$APP/Contents/Resources/"
cp packaging/uninstall.sh "$APP/Contents/Resources/"
cp packaging/xyz.nows.fancontrol.agent.plist "$APP/Contents/Library/LaunchAgents/"

echo "==> icon"
"$APP/Contents/MacOS/FanControl" --render-iconset "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> codesign (ad-hoc)"
codesign --force --options runtime --sign - "$APP/Contents/MacOS/fanctl"
codesign --force --options runtime --sign - "$APP"
codesign --verify --strict "$APP"

echo "==> pkg"
ROOT="$WORK/root"
mkdir -p "$ROOT/Applications" "$ROOT/Library/LaunchDaemons"
ditto "$APP" "$ROOT/Applications/FanControl.app"
cp packaging/xyz.nows.fancontrol.privileged.plist "$ROOT/Library/LaunchDaemons/"
pkgbuild --analyze --root "$ROOT" "$WORK/components.plist" >/dev/null
# Always install to /Applications, even if a copy of the app exists elsewhere.
plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/components.plist"
PKG="$DIST/FanControl-$VERSION.pkg"
pkgbuild --root "$ROOT" --component-plist "$WORK/components.plist" --scripts packaging/scripts \
  --identifier xyz.nows.fancontrol --version "$VERSION" --install-location / "$PKG" >/dev/null
rm -rf "$WORK"
echo "==> done"
ls -lh "$PKG"
