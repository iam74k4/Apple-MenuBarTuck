#!/bin/zsh
# アプリを、中の Sparkle から順に署名する。外側だけ署名すると、中の部品が別の署名のまま残り、起動できない。
# 使い方: scripts/sign.sh <アプリ> <証明書の名前か番号> [--timestamp（公証に出すとき）]
set -e
APP=$1 ID=$2 STAMP=${3:---timestamp=none}
S="$APP/Contents/Frameworks/Sparkle.framework"
sign() { codesign -f -o runtime $STAMP -s "$ID" "$@" 2> >(grep -v "replacing existing signature" >&2) }
if [[ -d $S ]]; then
  sign "$S/Versions/B/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$S/Versions/B/XPCServices/Downloader.xpc"
  sign "$S/Versions/B/Autoupdate"
  sign "$S/Versions/B/Updater.app"
  sign "$S"
fi
sign "$APP"
codesign --verify --deep --strict "$APP"
