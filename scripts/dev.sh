#!/bin/bash
# 开发用：重新编译，装到 ~/Applications 并启动
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
pkill -f "FingerEnglish.app/Contents/MacOS/FingerEnglish" || true
sleep 1
mkdir -p ~/Applications
rm -rf ~/Applications/FingerEnglish.app
ditto dist/FingerEnglish.app ~/Applications/FingerEnglish.app
open ~/Applications/FingerEnglish.app
