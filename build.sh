#!/usr/bin/env bash
# Builds MirrorDock.app with swiftc + Command Line Tools only (no Xcode, no SwiftPM).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP="$ROOT/MirrorDock.app"
BIN="$APP/Contents/MacOS/MirrorDock"
SDK="$(xcrun --show-sdk-path)"

echo "[1/6] compile"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O \
  -target arm64-apple-macosx13.0 \
  -sdk "$SDK" \
  Sources/MirrorDock/Adb.swift \
  Sources/MirrorDock/PairKey.swift \
  Sources/MirrorDock/LinkQuality.swift \
  Sources/MirrorDock/NotificationBridge.swift \
  Sources/MirrorDock/Mirror.swift \
  Sources/MirrorDock/Theme.swift \
  Sources/MirrorDock/ConnectionAnimation.swift \
  Sources/MirrorDock/PhoneStageView.swift \
  Sources/MirrorDock/MainController.swift \
  Sources/MirrorDock/main.swift \
  -o "$BIN"

echo "[2/6] bundle Android tools"
mkdir -p "$APP/Contents/Helpers"
cp -L "$(command -v adb)" "$APP/Contents/Helpers/adb"
cp -L "$(command -v scrcpy)" "$APP/Contents/Helpers/scrcpy"
mkdir -p "$APP/Contents/Helpers/share/scrcpy" "$APP/Contents/Frameworks"
cp "$(brew --prefix scrcpy)/share/scrcpy/scrcpy-server" "$APP/Contents/Helpers/share/scrcpy/scrcpy-server"

frameworks="$APP/Contents/Frameworks"
queue=("$APP/Contents/Helpers/scrcpy")
while ((${#queue[@]})); do
  binary="${queue[0]}"
  queue=("${queue[@]:1}")
  while IFS= read -r dependency; do
    [[ "$dependency" == /usr/lib/* || "$dependency" == /System/Library/* ]] && continue
    [[ -f "$dependency" ]] || continue
    name="$(basename "$dependency")"
    target="$frameworks/$name"
    if [[ ! -e "$target" ]]; then
      cp -L "$dependency" "$target"
      chmod u+w "$target"
      install_name_tool -id "@rpath/$name" "$target"
      queue+=("$target")
    fi
    install_name_tool -change "$dependency" "@rpath/$name" "$binary"
  done < <(otool -L "$binary" | tail -n +2 | sed -E 's/^[[:space:]]*([^[:space:]]+).*/\1/')
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/Helpers/scrcpy" 2>/dev/null || true

echo "[3/6] create app icon"
iconset="$ROOT/.build/MirrorDock.iconset"
mkdir -p "$iconset"
sips -s format png Resources/AppIcon.svg --out "$iconset/icon_512x512@2x.png" >/dev/null
for size in 16 32 64 128 256 512; do
  sips -z "$size" "$size" "$iconset/icon_512x512@2x.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
done
for size in 32 64 256 512; do
  base=$((size / 2))
  sips -z "$size" "$size" "$iconset/icon_512x512@2x.png" --out "$iconset/icon_${base}x${base}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "[4/6] Info.plist"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>MirrorDock</string>
    <key>CFBundleDisplayName</key><string>MirrorDock</string>
    <key>CFBundleIdentifier</key><string>app.mirrordock</string>
    <key>CFBundleExecutable</key><string>MirrorDock</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>2.2.3</string>
    <key>CFBundleVersion</key><string>27</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSLocalNetworkUsageDescription</key><string>MirrorDock discovers and connects to your Android phone over your local Wi-Fi network.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_adb-tls-pairing._tcp</string>
        <string>_adb-tls-connect._tcp</string>
        <string>_adb._tcp</string>
    </array>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict>
</plist>
PLIST

echo "[5/6] ad-hoc sign"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "[6/6] disk image"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
STAGE="$ROOT/.build/dmg"
DMG="$ROOT/MirrorDock-$VERSION.dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "MirrorDock" -srcfolder "$STAGE" -ov -format UDZO "$DMG"

echo
echo "Bundle: $APP"
du -sh "$APP"
echo "Image:  $DMG"
du -sh "$DMG"
