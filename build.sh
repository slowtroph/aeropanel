#!/bin/zsh
# Builds AeroPanel.app.
#   ./build.sh                native build into ./build
#   ./build.sh --universal    Apple Silicon + Intel
#   ./build.sh --install      also copy the app to ~/Applications
#   ./build.sh --output DIR   build into DIR
set -e
cd "${0:A:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

OUT=build
UNIVERSAL=0
INSTALL=0
while (( $# )); do
  case $1 in
    --universal) UNIVERSAL=1 ;;
    --install) INSTALL=1 ;;
    --output) OUT=$2; shift ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

# Versions come from compat.json: this release, the newest AeroSpace it was checked with, the oldest it supports.
compat() { plutil -extract "$1" raw -o - compat.json; }
VERSION=$(compat aeropanel)
CHECKED=$(compat checkedWith)
MINIMUM=$(compat minimumAeroSpace)
# The AeroSpace installed on this machine, if any; shown in the panel's details.
AERO=$(aerospace --version 2>/dev/null | sed -n 's/.*client version: \([^ ]*\).*/\1/p' | head -1 || true)
BUILT=$(date -u '+%Y-%m-%d %H:%M UTC')
APP=$OUT/AeroPanel.app
SOURCES=(Sources/AeroPanel/*.swift)
FLAGS=(-O -swift-version 5)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
if (( UNIVERSAL )); then
  for arch in arm64 x86_64; do
    swiftc $FLAGS -target $arch-apple-macos14.0 $SOURCES -o "$OUT/AeroPanel-$arch"
  done
  lipo -create "$OUT/AeroPanel-arm64" "$OUT/AeroPanel-x86_64" -output "$APP/Contents/MacOS/AeroPanel"
  rm "$OUT/AeroPanel-arm64" "$OUT/AeroPanel-x86_64"
else
  swiftc $FLAGS -target $(uname -m)-apple-macos14.0 $SOURCES -o "$APP/Contents/MacOS/AeroPanel"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>AeroPanel</string>
  <key>CFBundleDisplayName</key><string>AeroPanel</string>
  <key>CFBundleIdentifier</key><string>io.github.slowtroph.aeropanel</string>
  <key>CFBundleExecutable</key><string>AeroPanel</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>io.github.slowtroph.aeropanel</string>
    <key>CFBundleURLSchemes</key><array><string>aeropanel</string></array>
  </dict></array>
  <key>AeroSpaceCheckedVersion</key><string>$CHECKED</string>
  <key>AeroSpaceMinimumVersion</key><string>$MINIMUM</string>
  <key>AeroSpaceBuildVersion</key><string>$AERO</string>
  <key>AeroPanelBuildDate</key><string>$BUILT</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP (AeroPanel $VERSION, checked with AeroSpace $CHECKED, installed here: ${AERO:-none})"

if (( INSTALL )); then
  mkdir -p ~/Applications
  rm -rf ~/Applications/AeroPanel.app
  cp -R "$APP" ~/Applications/
  echo "Installed ~/Applications/AeroPanel.app"
fi
