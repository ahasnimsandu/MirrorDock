#!/usr/bin/env bash
# Builds MirrorDock.app with swiftc + Command Line Tools only (no Xcode, no SwiftPM).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP="$ROOT/MirrorDock.app"
BIN="$APP/Contents/MacOS/MirrorDock"
SDK="$(xcrun --show-sdk-path)"

echo "[1/3] compile"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O \
  -target arm64-apple-macosx13.0 \
  -sdk "$SDK" \
  Sources/MirrorDock/Adb.swift \
  Sources/MirrorDock/Mirror.swift \
  Sources/MirrorDock/PhoneStageView.swift \
  Sources/MirrorDock/MainController.swift \
  Sources/MirrorDock/main.swift \
  -o "$BIN"

echo "[2/3] Info.plist"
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
    <key>CFBundleShortVersionString</key><string>1.4.0</string>
    <key>CFBundleVersion</key><string>6</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict>
</plist>
PLIST

echo "[3/3] ad-hoc sign"
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "  (codesign skipped)"

echo
echo "Bundle: $APP"
du -sh "$APP"
