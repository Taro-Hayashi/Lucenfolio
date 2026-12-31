# Lucenfolio

<p align="center">
  <a href="docs/screenshots/01-split-view.png"><img src="docs/screenshots/01-split-view.png" width="49%" alt="左右分割と上下分割を使った2つのウインドウ"></a>
  <a href="docs/screenshots/02-settings.png"><img src="docs/screenshots/02-settings.png" width="49%" alt="ダークモードで背景の濃さ、色相、彩度を調整する設定画面"></a>
</p>

<p align="center">
  <a href="docs/screenshots/04-side-by-side.png"><img src="docs/screenshots/04-side-by-side.png" width="49%" alt="夕暮れの橋が透ける背景に、2つのフォルダを左右に並べたリスト表示"></a>
  <a href="docs/screenshots/05-stacked.png"><img src="docs/screenshots/05-stacked.png" width="49%" alt="白い背景のウインドウを上下に分割し、上にはファイル一覧、下にはタブと写真のサムネイルを表示"></a>
</p>

## ビルドして起動する

**macOS 14 以降**と、Xcode または Command Line Tools が必要です。ターミナルで次のコマンドを実行します。

```sh
git clone https://github.com/Taro-Hayashi/Lucenfolio.git
cd Lucenfolio
./scripts/build-app.sh
open build/Lucenfolio.app
```

ビルドしたアプリは `build/Lucenfolio.app` に保存されます。Developer ID がない場合はアドホック署名を使うため、再ビルド後にフォルダへのアクセス許可を再度求められることがあります。

## ライセンス

[MIT License](LICENSE)
