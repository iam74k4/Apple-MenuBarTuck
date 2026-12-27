# 配る版を作る

`NOTARY_PROFILE=<名前> scripts/release.sh`。Developer ID で署名し、公証を通して、`build/release/updates` に DMG と `appcast.xml` を作る。この2つを配信先に置くと、動いているアプリが見つけて入れ替わる。

- 前もって、`develop` を `main` へマージする（Create a merge commit）。`auto-release.yml` が版のタグを打つ。`develop` を通さずに `main` へ入れた直しは、`scripts/version.sh tag` で打つ。`scripts/release.sh` は、タグを打ったコミットからだけ作る
- 版は `project.yml` の `MARKETING_VERSION`（`X.Y.Z`）。出すときだけ上げ、タグは連番で1回だけ打つ。打ち直さず、動かさない。出したら、版を次に上げておく
- ビルド番号は、いまの時刻（1970年からの分）から自動で付く。新しいかどうかは、この数字で決まる
- 公開したら、そのタグに GitHub Release を作る。決まりは全リポジトリで同じ `scripts/version.sh` が守る（設定は `scripts/version.conf`）
- アップデートは [Sparkle](https://sparkle-project.org) 2.10.1 に任せている。配信先は `APPCAST_URL`、署名を確かめる公開鍵は `SPARKLE_PUBLIC_KEY`（どちらも `project.yml`）。一度出したら変えない。空の間は、アップデートの確認をしない
- 1日に1回、配信先の `appcast.xml` を読む。伝わるのは、アプリの名前と版だけ
- `scripts/run.sh` で入れた手元の版は、配信先を空にして組み立てるので、アップデートを受け取らない
- `scripts/release.sh --dry-run` は、手元の開発用証明書で、公証なしで最後まで通す（流れの確認用。配らない）
- 署名は、中の Sparkle の部品から順に付ける（`scripts/sign.sh`）。外側だけに付けると、起動できない
