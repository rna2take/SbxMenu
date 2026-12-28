#!/bin/bash
# SbxMenu を、ビルドして、SbxMenu.app（アプリのまとまり）にする。Mac で実行する。
#
#   scripts/build-app.sh             .build/app/SbxMenu.app を作る
#   scripts/build-app.sh --install   さらに、/Applications/SbxMenu.app に、コピーする
#
# 作った .app の中の実行ファイルは、メニューバーのアプリとしても、MCP の橋渡し（--mcp --sandbox <名前>）としても、使う。
# 実行ファイルは、/Applications に置くと、サンドボックスから、書き換えられない。
set -euo pipefail

BUNDLE_ID="local.sbxmenu"      # アプリの識別子
VERSION="0.3.0"
MIN_MACOS="13.0"               # Package.swift と同じ。ログイン時の自動起動（SMAppService）も、13 以上

cd "$(dirname "$0")/.."

echo "== ビルド（swift build -c release）"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="$BIN_DIR/SbxMenu"
[ -x "$BIN" ] || { echo "実行ファイルが見つかりません: $BIN" >&2; exit 1; }

APP=".build/app/SbxMenu.app"
echo "== .app を作る: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/SbxMenu"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>SbxMenu</string>
  <key>CFBundleDisplayName</key><string>SbxMenu</string>
  <key>CFBundleExecutable</key><string>SbxMenu</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo "== 簡易署名（ad-hoc。この Mac で動かすための署名）"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose=1 "$APP"

if [ "${1:-}" = "--install" ]; then
  DEST="/Applications/SbxMenu.app"
  echo "== /Applications にコピー: $DEST"
  # 動いているアプリがあると、置き換えても、古いものが動き続ける。先に、メニューから、終了する
  if pgrep -f "$DEST/Contents/MacOS/SbxMenu$" >/dev/null 2>&1; then
    echo "注意: アプリが、動いています。メニューバーの「終了」で止めてから、もう一度、実行してください" >&2
    exit 1
  fi
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  echo "完了: $DEST"
  echo "起動: open $DEST"
  echo "MCP の実行ファイル: $DEST/Contents/MacOS/SbxMenu"
else
  echo "完了: $APP"
  echo "/Applications に入れるには: scripts/build-app.sh --install"
fi
