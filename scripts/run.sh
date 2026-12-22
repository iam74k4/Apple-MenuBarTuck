#!/bin/zsh
# 組み立てて、手元の開発用証明書で署名して起動する（許可が作り直しのたびに消えないように）
set -e
cd "${0:h}/.."
xcodegen generate -q
xcodebuild -project MenuBarTuck.xcodeproj -scheme MenuBarTuck -configuration Release -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build -quiet
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
pkill -x MenuBarTuck || true
sleep 1
rm -rf build/MenuBarTuck.app; cp -R build/dd/Build/Products/Release/MenuBarTuck.app build/
APP=/Applications/MenuBarTuck.app
codesign --force --options runtime --timestamp=none -s "${ID:--}" build/MenuBarTuck.app
codesign --verify --strict build/MenuBarTuck.app
rm -rf "$APP"; mv build/MenuBarTuck.app "$APP"
open "$APP"
