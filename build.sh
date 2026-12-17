#!/bin/bash
# ./build.sh       build the app into build/Notch.app
# ./build.sh test  run the tests and render UI snapshots into build/test
set -euo pipefail
cd "$(dirname "$0")"
DEV=$(xcode-select -p)
SDK="$DEV/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
[ -d "$SDK" ] || SDK="$DEV/SDKs/MacOSX.sdk"
SWIFT=(swiftc -sdk "$SDK" -target arm64-apple-macos14.0 -swift-version 5 -O)
mkdir -p build
if [ "${1:-}" = test ]; then
  mkdir -p build/test
  "${SWIFT[@]}" -D SELFTEST Sources/*.swift Tests/*.swift -o build/selftest
  exec build/selftest build/test
fi
# Build next to the app and swap it in only when everything succeeded, so a failed build never removes the app.
APP=build/Notch.app.new
rm -rf "$APP"
trap 'rm -rf "$APP"' EXIT
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
"${SWIFT[@]}" Sources/*.swift -o "$APP/Contents/MacOS/Notch"
clang -isysroot "$SDK" -fobjc-arc -O2 -Wall -arch arm64 -arch arm64e -mmacosx-version-min=14.0 -dynamiclib \
  -framework Foundation Helper/NowPlaying.m -o "$APP/Contents/Resources/NowPlaying.dylib"
cp Helper/nowplaying.pl "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.notch</string>
<key>CFBundleName</key><string>Notch</string>
<key>CFBundleExecutable</key><string>Notch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign -f -s - "$APP/Contents/Resources/NowPlaying.dylib"
# A real certificate keeps macOS permissions across rebuilds; without one, fall back to ad-hoc.
ID=$(security find-identity -v -p codesigning | awk '/1\)/{print $2; exit}')
codesign -f -s "${ID:--}" "$APP"
rm -rf build/Notch.app
mv "$APP" build/Notch.app
echo "Done: $PWD/build/Notch.app"
