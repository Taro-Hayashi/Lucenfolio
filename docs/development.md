# Lucenfolio のビルドと配布

[README に戻る](../README.md)

以下のコマンドはリポジトリのルートで実行する。

## ビルド

```sh
./scripts/build-app.sh
open build/Lucenfolio.app
```

アイコンを変更する場合は [標準用の SVG](../Icon/icon.svg) と [ライト用の SVG](../Icon/icon-light.svg) のうち必要な方を編集し、`./scripts/make-icon.sh` で両方の ICNS ファイルを再生成してからビルドする。

署名はキーチェーンに Developer ID があればそれを使い、なければアドホック署名になる。アドホック署名ではビルドのたびに別のアプリとして扱われ、フォルダへのアクセス許可を再度求められることがある。

Command Line Toolsだけでもビルドできる（Xcodeは不要）。CLTにはSwiftUIの `@State` マクロのプラグインがないため、`Sources/Lucenfolio/StateCompat.swift` の `@ViewState` を代わりに使う。

## テスト

テストはXcodeのあるMacで実行する。共有フォルダ上でビルドする場合は、次のように中間ファイルをMac内に置ける。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export SWIFT_SCRATCH_PATH="$(mktemp -d /tmp/Lucenfolio.XXXXXXXX)"
swift test --scratch-path "$SWIFT_SCRATCH_PATH"
swift test -c release --scratch-path "$SWIFT_SCRATCH_PATH"
```

## 配布用 ZIP の作成と公証

Developer ID Application 証明書が必要になる。

```sh
./scripts/build-app.sh --candidate
```

- 頒布ごとに `Info.plist` の `CFBundleVersion` を増やす。`--candidate` はDeveloper IDで署名し、テスト用の `build/Lucenfolio-<バージョン>-<ビルド番号>-unnotarized.zip` を作る。未公証のため一般頒布には使用しない。
- 公証する場合は、`xcrun notarytool store-credentials Lucenfolio` でキーチェーンに認証情報を登録してから、`./scripts/build-app.sh --notarize Lucenfolio` を実行する。登録済みの場合はそのプロファイル名を指定する。この操作は署名したアプリをAppleに送信する。
- 公証チケットを添付し、ZIPを再展開して署名・チケット・Gatekeeperの判定を確認する。成功後に出力される `build/Lucenfolio-<バージョン>-<ビルド番号>.zip` と表示されたSHA-256を使用する。
