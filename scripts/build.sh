#!/bin/bash
# Kiritori.app を組み立てて署名する。
#   bash scripts/build.sh            build/Kiritori.app を作る
#   bash scripts/build.sh --install  さらに ~/Applications/Kiritori.app へ置く
# 署名は Apple Development の証明書を使う（ad-hoc だと再ビルドのたびに画面収録の許可が外れる）。
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --product Kiritori
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Kiritori"

APP="build/Kiritori.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Kiritori"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
    codesign --force --options runtime --sign "$IDENTITY" "$APP"
    echo "signed: Apple Development"
else
    codesign --force --sign - "$APP"
    echo "signed: ad-hoc（再ビルドで画面収録の許可が外れる）"
fi

if [ "${1:-}" = "--install" ]; then
    DEST="$HOME/Applications/Kiritori.app"
    mkdir -p "$HOME/Applications"
    pkill -x Kiritori 2>/dev/null || true
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    echo "installed: $DEST"
fi
echo "built: $APP"
