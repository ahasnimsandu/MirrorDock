#!/usr/bin/env bash
# Builds MirrorDock Link without Gradle:
#   aapt2 link -> javac -> d8 -> merge dex -> apksig
#
# Requires: JDK, android.jar, aapt2, d8, apksig.jar, a keystore.
# Every one can be overridden with an env var.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_JAR="${ANDROID_JAR:-$ROOT/tools/android.jar}"
AAPT2="${AAPT2:-$ROOT/tools/aapt2}"
D8="${D8:-d8}"
APKSIG_JAR="${APKSIG_JAR:-$ROOT/tools/apksig.jar}"
KEYSTORE="${KEYSTORE:-$ROOT/tools/link-signing.jks}"
KEYSTORE_PASS="${KEYSTORE_PASS:-feather}"
KEYSTORE_ALIAS="${KEYSTORE_ALIAS:-feather}"

PACKAGE="app.mirrordock.link"
MIN_SDK=26
TARGET_SDK=30
OUT="$ROOT/build"
APP="$ROOT/app/src/main"
APK="$ROOT/MirrorDockLink.apk"

VERSION_NAME="$(tr -d '[:space:]' < "$ROOT/version.txt" 2>/dev/null || true)"
VERSION_NAME="${VERSION_NAME:-1.0.0}"
V_MAJOR="$(echo "$VERSION_NAME" | cut -d. -f1)"; V_MAJOR="${V_MAJOR:-0}"
V_MINOR="$(echo "$VERSION_NAME" | cut -d. -f2)"; V_MINOR="${V_MINOR:-0}"
V_PATCH="$(echo "$VERSION_NAME" | cut -d. -f3 | cut -d- -f1)"; V_PATCH="${V_PATCH:-0}"
VERSION_CODE=$((V_MAJOR * 10000 + V_MINOR * 100 + V_PATCH))
echo "[0/5] MirrorDock Link $VERSION_NAME ($VERSION_CODE)"

rm -rf "$OUT"
mkdir -p "$OUT/gen" "$OUT/classes" "$OUT/dex" "$OUT/sign"

echo "[1/5] manifest"
python3 - "$APP/AndroidManifest.xml" "$OUT/AndroidManifest.xml" "$PACKAGE" <<'PY'
import sys
src, dst, pkg = sys.argv[1], sys.argv[2], sys.argv[3]
xml = open(src, encoding="utf-8").read()
marker = 'xmlns:android="http://schemas.android.com/apk/res/android"'
xml = xml.replace(marker, marker + ' package="%s"' % pkg, 1)
open(dst, "w", encoding="utf-8").write(xml)
PY

echo "[2/5] link resources"
"$AAPT2" link \
  -o "$OUT/base.apk" \
  -I "$ANDROID_JAR" \
  --manifest "$OUT/AndroidManifest.xml" \
  --java "$OUT/gen" \
  --min-sdk-version "$MIN_SDK" \
  --target-sdk-version "$TARGET_SDK" \
  --version-code "$VERSION_CODE" \
  --version-name "$VERSION_NAME" \
  --auto-add-overlay

echo "[3/5] javac"
find "$APP/java" "$OUT/gen" -name '*.java' > "$OUT/sources.txt"
javac --release 11 -nowarn -classpath "$ANDROID_JAR" -d "$OUT/classes" @"$OUT/sources.txt"

echo "[4/5] dex"
find "$OUT/classes" -name '*.class' -print0 | xargs -0 "$D8" \
  --lib "$ANDROID_JAR" --min-api "$MIN_SDK" --output "$OUT/dex"

echo "[5/5] package + sign"
python3 "$ROOT/tools/package.py" "$OUT/base.apk" "$OUT/dex/classes.dex" "$OUT/unsigned.apk"
javac -nowarn -classpath "$APKSIG_JAR" -d "$OUT/sign" "$ROOT/tools/Sign.java"
java -classpath "$APKSIG_JAR:$OUT/sign" Sign \
  "$OUT/unsigned.apk" "$APK" "$KEYSTORE" "$KEYSTORE_PASS" "$KEYSTORE_ALIAS"

ls -lh "$APK"
echo "APK ready: $APK"
