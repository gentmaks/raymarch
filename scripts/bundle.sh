#!/bin/sh
# Builds Raymarch.app from the release binary.
#   scripts/bundle.sh [OUT_DIR]     (default: .build)
# Signs with $SIGN_IDENTITY, else the first code-signing identity in the keychain, else ad hoc.
# A real identity keeps macOS permissions (Accessibility) across updates; ad hoc builds lose them on each install.
set -eu
cd "$(dirname "$0")/.."

OUT=${1:-.build}
APP="$OUT/Raymarch.app"
BUNDLE_ID=${BUNDLE_ID:-dev.raymarch.Raymarch}

swift build -c release --product raymarch
BIN="$(swift build -c release --show-bin-path)/raymarch"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/raymarch"

# Draw the icon described by [icon] in the user's config.
ICONSET=$(mktemp -d)/AppIcon.iconset
"$BIN" --iconset "$ICONSET"
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"
rm -rf "$(dirname "$ICONSET")"

BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Raymarch</string>
  <key>CFBundleDisplayName</key><string>Raymarch</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>raymarch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.$BUILD</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>RaymarchCommit</key><string>$COMMIT</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Raymarch controls Spotify playback for the Spotify commands and reads the Finder selection for Taildrop.</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocationUsageDescription</key><string>Raymarch needs your location only because macOS gives Wi-Fi network names to apps with it, for the wifi commands.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Raymarch needs your location only because macOS gives Wi-Fi network names to apps with it, for the wifi commands.</string>
  <key>NSMicrophoneUsageDescription</key><string>Raymarch records the microphone for the transcribe commands.</string>
</dict>
</plist>
EOF

IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk 'NR==1 && $2 ~ /^[0-9A-F]+$/ {print $2}')}
if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "bundle: no signing identity found, signing ad hoc (permissions reset on every install)" >&2
  codesign --force --sign - "$APP"
fi
echo "$APP"
