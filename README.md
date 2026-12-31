# Lucenfolio

Lucenfolio は、背景の透け方と色を調整できる Mac 用のファイルブラウザです。ウインドウを上下または左右に分割して、2つのフォルダを同時に開けます。

<p align="center">
  <a href="docs/screenshots/03-transparency.png"><img src="docs/screenshots/03-transparency.png" width="672" alt="海の壁紙が透けるウインドウ。上のペインはリスト表示、下のペインは写真のサムネイルが並ぶアイコン表示"></a>
</p>

## 画面の分割と外観の設定

| 2つのフォルダを並べる | 背景の透け方と色を変える |
| --- | --- |
| <a href="docs/screenshots/01-split-view.png"><img src="docs/screenshots/01-split-view.png" width="400" alt="左右分割と上下分割を使った2つのウインドウ"></a> | <a href="docs/screenshots/02-settings.png"><img src="docs/screenshots/02-settings.png" width="400" alt="ダークモードで背景の濃さ、色相、彩度を調整する設定画面"></a> |
| `⌥⌘2` で左右、`⌥⌘3` で上下に分割します。片方のフォルダを開いたまま、もう片方のタブや表示形式を切り替えられます。 | `⌘,` で設定を開き、「磨りガラス」か「素通し」を選びます。「背景の濃さ」で透明度を、色相環と「彩度」でテーマ色を調整できます。 |

フルスクリーンにすると、そのウインドウの背景だけが不透明になります。解除すると、設定した透け方と濃さに戻ります。

## ビルドして起動する

**macOS 14 以降**と、Xcode または Command Line Tools が必要です。ターミナルで次のコマンドを実行します。

```sh
git clone https://github.com/Taro-Hayashi/Lucenfolio.git
cd Lucenfolio
./scripts/build-app.sh
open build/Lucenfolio.app
```

ビルドしたアプリは `build/Lucenfolio.app` に保存されます。Developer ID がない場合はアドホック署名を使うため、再ビルド後にフォルダへのアクセス許可を再度求められることがあります。

## よく使う操作

| 操作 | キー |
| --- | --- |
| リスト表示／アイコン表示 | `⌘1` ／ `⌘2` |
| 新しいタブを開く／タブを閉じる | `⌘T` ／ `⌘W` |
| 隣のペインに移る | `⌥⌘P` |
| 選択したファイルをプレビューする | スペース |
| コピーした項目をここに移動する | `⌥⌘V` |
| フォルダのパスを入力して移動する | `⇧⌘G` |
| iCloud Drive を開く | `⇧⌘I` |
| サーバに接続する | `⌘K` |

[操作ガイドとショートカット一覧](docs/usage.md) · [ビルド、テスト、署名と公証](docs/development.md)

## ライセンス

[MIT License](LICENSE)
