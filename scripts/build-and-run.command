#!/bin/zsh
# Finder からダブルクリックでビルドして起動する。結果は build/build.log に残す
cd "${0:A:h}/.."
mkdir -p build
{
  echo "=== $(date) ==="
  if scripts/build-app.sh; then
    echo "BUILD OK"
    pkill -x Lucenfolio
    sleep 0.5
    open build/Lucenfolio.app
  else
    echo "BUILD FAILED"
  fi
} 2>&1 | tee build/build.log
