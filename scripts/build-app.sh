#!/bin/zsh
# ローカル用は署名のみ。頒布用は公証と展開後の検証まで行う。
set -euo pipefail
cd "${0:A:h}/.."

mode=${1:-local}
profile=${2:-}
if ! (( $# == 0 )) && [[ ! ( "$mode" == --candidate && $# == 1 ) && ! ( "$mode" == --notarize && $# == 2 && -n "$profile" ) ]]; then
  echo "使い方: $0 [--candidate | --notarize キーチェーンのプロファイル名]" >&2
  exit 2
fi
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
number=$(plutil -extract CFBundleVersion raw Info.plist)
name="Lucenfolio-$version-$number"
mkdir -p build
# SMB 上では所有者以外の権限が失われることがあるので、署名・圧縮にはローカル領域を使う。
work=$(mktemp -d "${TMPDIR:-/tmp}/Lucenfolio-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Lucenfolio.app"
args=(-c release)
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then args+=(--scratch-path "$SWIFT_SCRATCH_PATH"); fi
swift build "${args[@]}"
bin="$(swift build "${args[@]}" --show-bin-path)/Lucenfolio"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin" "$app/Contents/MacOS/Lucenfolio"
install -m 644 Info.plist "$app/Contents/Info.plist"
install -m 644 Icon/Lucenfolio.icns Icon/LucenfolioLight.icns "$app/Contents/Resources/"
for lang in en ja; do
  install -d -m 755 "$app/Contents/Resources/$lang.lproj"
  for table in Localizable InfoPlist; do
    strings="Sources/Lucenfolio/Resources/$lang.lproj/$table.strings"
    plutil -lint "$strings"
    install -m 644 "$strings" "$app/Contents/Resources/$lang.lproj/"
  done
done
chmod 755 "$app" "$app"/Contents{,/MacOS,/Resources}
identity="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | sed -n '1p')"
if [[ -n "$identity" ]]; then
  codesign --force --options runtime --timestamp --sign "$identity" "$app"
elif [[ "$mode" == local ]]; then
  codesign --force --options runtime --sign - "$app"
else
  echo "ZIP の作成には Developer ID Application 署名が必要です。" >&2
  exit 1
fi
codesign --verify --deep --strict "$app"
if [[ "$mode" == --notarize ]]; then
  ditto -c -k --keepParent "$app" "$work/submit.zip"
  xcrun notarytool submit "$work/submit.zip" --keychain-profile "$profile" --wait
  xcrun stapler staple "$app"
fi

if [[ "$mode" != local ]]; then
  if [[ "$mode" == --candidate ]]; then name="$name-unnotarized"; fi
  ditto -c -k --keepParent "$app" "$work/$name.zip"
  ditto -x -k "$work/$name.zip" "$work/check"
  check="$work/check/Lucenfolio.app"
  codesign --verify --deep --strict "$check"
  [[ "$(stat -f %Lp "$check/Contents/Info.plist")" == 644 ]]
  if [[ "$mode" == --notarize ]]; then
    xcrun stapler validate "$check"
    spctl --assess --type execute -vv "$check"
  fi
  cp "$work/$name.zip" "build/$name.zip"
  cmp "$work/$name.zip" "build/$name.zip"
  shasum -a 256 "build/$name.zip"
fi

# 検証に成功したアプリを build/Lucenfolio.app に配置する。
stage=$(mktemp -d "build/.Lucenfolio.XXXXXXXX")
ditto "$app" "$stage/Lucenfolio.app"
codesign --verify --deep --strict "$stage/Lucenfolio.app"
if [[ -d build/Lucenfolio.app ]]; then mv build/Lucenfolio.app "$stage/old.app"; fi
if ! mv "$stage/Lucenfolio.app" build/Lucenfolio.app; then
  if [[ -d "$stage/old.app" ]]; then mv "$stage/old.app" build/Lucenfolio.app; fi
  exit 1
fi
rm -rf "$stage"
echo "作成しました: build/Lucenfolio.app ($version, build $number)"
