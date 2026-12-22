#!/bin/zsh
# 組み立てて、手元の開発用証明書で署名して起動する（許可が作り直しのたびに消えないように）
set -e
cd "${0:h}/.."
xcodegen generate -q
xcodebuild -project Caret.xcodeproj -scheme Caret -configuration Release -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build -quiet
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
pkill -x Caret || true
sleep 1
rm -rf build/Caret.app; cp -R build/dd/Build/Products/Release/Caret.app build/
APP=/Applications/Caret.app
codesign --force --options runtime --timestamp=none -s "${ID:--}" build/Caret.app
codesign --verify --strict build/Caret.app
rm -rf "$APP"; mv build/Caret.app "$APP"
open "$APP"
