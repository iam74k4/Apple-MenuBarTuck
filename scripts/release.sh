#!/bin/zsh
# 配る版を作る。Developer ID で署名し、公証を通して、DMG とアップデートのフィード（appcast.xml）を build/release/updates に作る。
#
#   NOTARY_PROFILE=<名前> scripts/release.sh   本番。名前は、xcrun notarytool store-credentials で保存したプロファイル。
#                                                版のタグ（scripts/version.sh tag）を打ったコミットからだけ作れる
#   scripts/release.sh --dry-run                 手元の開発用証明書で、公証なしで最後まで通す（流れの確認用。配らない）
#
# ビルド番号は、いまの時刻（1970年からの分）から自動で付く。
# Sparkle の秘密鍵は、ログインキーチェーンの MenuBarTuck という名前のものを使う。ファイルの鍵は SPARKLE_KEY_FILE で渡す。
set -euo pipefail
cd "${0:h}/.."
DRY=; [[ ${1:-} == --dry-run ]] && DRY=1
die() { print -u2 "やめました: $*"; exit 1 }
setting() { sed -n "s/^ *$1: *\"\([^\"]*\)\".*/\1/p" project.yml | head -1 }

VERSION=$(scripts/version.sh show) BUILD=$(scripts/version.sh build-number)
FEED=${APPCAST_URL:-$(setting APPCAST_URL)} KEY=${SPARKLE_PUBLIC_KEY:-$(setting SPARKLE_PUBLIC_KEY)}
[[ -n $FEED && -n $KEY ]] || die "project.yml の APPCAST_URL と SPARKLE_PUBLIC_KEY が空です"
if [[ -n $DRY ]]; then
  CERT="Apple Development" STAMP=--timestamp=none
else
  CERT="Developer ID Application" STAMP=--timestamp
  [[ -n ${NOTARY_PROFILE:-} ]] || die "NOTARY_PROFILE がありません（公証に使う、notarytool のプロファイルの名前）"
  # 配ったもののコミットを後からたどれるように、版のタグを打ったコミットからだけ作る
  scripts/version.sh at-tag || die "版のタグ v$VERSION を打ってから作ります（scripts/version.sh check で確かめ、scripts/version.sh tag で打つ）"
  [[ -z $(git status --porcelain) ]] || die "コミットしていない変更があります"
  # 配信中の版より小さい番号で出すと、アップデートとして届かない
  LIVE=$(curl -fsSL "$FEED" 2>/dev/null | sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' | sort -n | tail -1) || true
  [[ -z $LIVE || $BUILD -gt $LIVE ]] || die "ビルド番号 $BUILD は、配信中の $LIVE より大きくありません（この Mac の時計を確かめる）"
fi
ID=$(security find-identity -v -p codesigning | awk -v cert="$CERT" 'index($0, cert) {print $2; exit}')
[[ -n $ID ]] || die "署名に使う証明書（$CERT）が、キーチェーンにありません"

print "MenuBarTuck $VERSION（$BUILD）を作ります${DRY:+（公証なしの確認用）}"
OUT=build/release APP=build/release/MenuBarTuck.app DMG=build/release/updates/MenuBarTuck-$VERSION.dmg
rm -rf $OUT; mkdir -p $OUT/updates $OUT/dmg
xcodegen generate -q
xcodebuild -project MenuBarTuck.xcodeproj -scheme MenuBarTuck -configuration Release -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO \
  CURRENT_PROJECT_VERSION="$BUILD" APPCAST_URL="$FEED" SPARKLE_PUBLIC_KEY="$KEY" build -quiet
ditto build/dd/Build/Products/Release/MenuBarTuck.app $APP
scripts/sign.sh $APP "$ID" $STAMP

# 公証に出し、通ったら印を付ける（印があれば、ネットにつながっていない Mac でも初めて開ける）。$2 は、印を付ける先
notarize() {
  [[ -z $DRY ]] || return 0
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait | tee $OUT/notary.log
  grep -q "status: Accepted" $OUT/notary.log || die "公証が通りませんでした（$OUT/notary.log。くわしくは xcrun notarytool log <id>）"
  xcrun stapler staple "${2:-$1}"
}
ditto -c -k --sequesterRsrc --keepParent $APP $OUT/MenuBarTuck.zip
notarize $OUT/MenuBarTuck.zip $APP

# DMG には、アプリケーションフォルダへの近道を並べる（ダウンロードフォルダから直に開くと、macOS が別の場所へ写して動かすので、更新できない）
ditto $APP $OUT/dmg/MenuBarTuck.app
ln -s /Applications $OUT/dmg/Applications
hdiutil create -volname MenuBarTuck -srcfolder $OUT/dmg -fs HFS+ -format UDZO -ov -quiet $DMG
codesign -f -s "$ID" $STAMP $DMG
notarize $DMG

# フィードには、いちばん新しい版だけを載せる。前の版からの差分は作らない（アプリが小さいので、まるごと配る）
SPARKLE=$(dirname "$(find build/dd/SourcePackages/artifacts -name generate_appcast -type f | head -1)")
SIGNER=()
if [[ -n ${SPARKLE_KEY_FILE:-} ]]; then SIGNER=(--ed-key-file $SPARKLE_KEY_FILE)
else
  SIGNER=(--account MenuBarTuck)
  [[ $($SPARKLE/generate_keys $SIGNER -p) == $KEY ]] || die "キーチェーンの Sparkle の鍵が、SPARKLE_PUBLIC_KEY と合いません"
fi
# フィードは releases/latest から読ませ、DMG は版ごとの場所を指す（latest のままだと、次の版を出したときに、前のフィードを読んだ人の DMG がなくなる）
BASE=${${FEED%/*}/%releases\/latest\/download/releases/download/v$VERSION}
$SPARKLE/generate_appcast $SIGNER --download-url-prefix "$BASE/" --maximum-deltas 0 -o $OUT/updates/appcast.xml $OUT/updates
grep -q "<sparkle:version>$BUILD</sparkle:version>" $OUT/updates/appcast.xml || die "appcast.xml に、ビルド $BUILD が載っていません"

if [[ -z $DRY ]]; then
  spctl -a -vv -t open --context context:primary-signature $DMG
  spctl -a -vv $APP
fi
rm -rf $OUT/dmg $OUT/MenuBarTuck.zip
print "できました: $DMG と $OUT/updates/appcast.xml"
[[ -n $DRY ]] || print "配るには: gh release create v$VERSION $DMG $OUT/updates/appcast.xml --verify-tag --generate-notes"
