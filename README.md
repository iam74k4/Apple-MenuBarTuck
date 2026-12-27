<img src="docs/images/icon.png" width="96" alt="">

# MenuBarTuck

**メニューバーのアイコンを、macOS の「«」の中の小さな箱にしまう Mac アプリ。**

![platform: macOS 27+](https://img.shields.io/badge/platform-macOS%2027%2B-222226?style=flat-square&logo=apple&logoColor=white)
![language: Swift](https://img.shields.io/badge/language-Swift-F05138?style=flat-square&logo=swift&logoColor=white)
![license: All Rights Reserved](https://img.shields.io/badge/license-All%20Rights%20Reserved-555555?style=flat-square)

![メニューバーの「«」を押すと、矢印が下を向いて小さな箱が開き、しまったアイコンが並ぶ。アイコンは見本](docs/images/screen.png)

## 機能

- **開く**: 「«」を押す
- **しまう**: ⌘を押しながら、アイコンを「«」へドラッグ
- **出す**: 箱から、メニューバーへドラッグ
- **使う**: 箱のアイコンを押すと、「«」の隣に出てきて本物のメニューが開き、閉じると戻る

## 動作要件

- macOS 27（26 では確かめていない）
- 次の許可
  - 「アクセシビリティ」: 位置を調べて押す
  - 「画面収録」: アイコンの絵を読む。保存も送信もしない。なくても始められるが、箱にはアプリのアイコンが並ぶ。あとから許可するときは、「«」を右クリックして「メニューバーと同じ絵で並べる…」を選ぶ
  - フォルダ `com.apple.MenuBar`（なくても始められる）: 並び順を書き換える。箱のアイコンを押す・好きな場所に出すのに使う。案内の3つ目で、一度だけ選ぶ。そこで選ばなくても、必要になったときにもう一度頼む

初めて開くと、案内のウインドウが1つずつ頼む。

## インストール

未公開。[ソースからビルド](#開発)する。

## 使い方

- 箱のアイコンを押すと、そのアイコンだけが「«」の隣に出てきて本物のメニューが開き、閉じると戻る。右クリックも届く
- 箱は矢印キー・Return・Esc でも使える。アイコンにポインタを置くと、アプリの名前が出る
- 「«」を右クリックすると、「しまうアイコン」（選んで出し入れ）「アイコンを読み直す」「macOS標準の表示で広げる」「ログイン時に開く」「終了」が出る
- 許可なしで出せるのは、最後にしまったもの（出る場所は「«」の隣）。フォルダを許可すると、どれでも好きな場所に出せる
- 前面のアプリのメニューが長くて、macOS が Wi-Fi や電池まで畳んだときは、箱に「ほかのアイコンも表示」が出る
- しまうときに⌘が要るのは、⌘なしで押すとそのアプリのメニューが開くため
- 新しい版が出ると、箱の下に「アップデートがあります…」が出る。押すと、版を確かめてから入れ替えられる。「«」を右クリックして「アップデートを確認…」を選んでも確かめられる

## 既知の制約

- Wi-Fi・電池・時計など、macOS のアイコンはしまえない（入力ソースはしまえる）
- 箱の絵は撮ったときのもの。通知の数などが変わっても、箱の中では変わらない（「アイコンを読み直す」で撮り直す）
- 並び順の書き換えに公開されていない関数を使うので、macOS の更新で動かなくなることがある

確かめていないことも含む一覧は [docs/known-issues.md](docs/known-issues.md)。

## 開発

[XcodeGen](https://github.com/yonaskolb/XcodeGen) が必要。

```bash
scripts/run.sh    # 組み立てて入れ、起動する
```

アプリのアイコンは `Resources/AppIcon.icon`（Icon Composer で開ける）。

## ドキュメント

| 文書 | 中身 |
|---|---|
| [docs/how-it-works.md](docs/how-it-works.md) | しくみと、macOS の標準機能とぶつからないための決まり |
| [docs/release.md](docs/release.md) | 配る版の作り方とアップデート |
| [docs/known-issues.md](docs/known-issues.md) | 既知の制約と、確かめていないこと |

## ライセンス

Copyright © 2026 iam74k4. All Rights Reserved.
