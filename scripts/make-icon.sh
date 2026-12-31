#!/bin/zsh
# Icon/*.svg から .icns を作る（Quick Look で SVG を描画し、iconutil でまとめる）
#   icon.svg       → Lucenfolio.icns（暗い・標準）
#   icon-light.svg → LucenfolioLight.icns（明るい）
set -euo pipefail
cd "${0:A:h}/.."

make_icns() {
  local svg=$1 out=$2
  local tmp="$(mktemp -d)"
  qlmanage -t -s 1024 -o "$tmp" "$svg" >/dev/null 2>&1
  local src="$tmp/${svg:t}.png"
  local set="$tmp/${out:t:r}.iconset"
  mkdir -p "$set"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$src" --out "$set/icon_${size}x${size}.png" >/dev/null
    local double=$((size * 2))
    sips -z $double $double "$src" --out "$set/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o "$out"
  rm -rf "$tmp"
  echo "作成しました: $out"
}

make_icns Icon/icon.svg Icon/Lucenfolio.icns
make_icns Icon/icon-light.svg Icon/LucenfolioLight.icns
