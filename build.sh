#!/usr/bin/env bash
# 本地/CI 构建：dylib -> deb -> (可选) 注入 IPA
#   ./build.sh                     只出 dylib + deb
#   ./build.sh /path/Coolapk.ipa   再出注入好的 ipa（macOS 上会 ad-hoc 签名）
set -euo pipefail
cd "$(dirname "$0")"

SDK=$(xcrun --sdk iphoneos --show-sdk-path)
mkdir -p build out

xcrun -sdk iphoneos clang -arch arm64 -dynamiclib -O2 -fobjc-arc -fblocks \
  -isysroot "$SDK" -miphoneos-version-min=15.0 \
  -framework Foundation -framework AdSupport \
  -install_name @executable_path/Frameworks/NoAds.dylib \
  -o build/NoAds.dylib dylib/NoAds.m

lipo -info build/NoAds.dylib
python3 tools/make_deb.py build/NoAds.dylib out
python3 tools/make_deb.py build/NoAds.dylib out --rootless

if [ $# -ge 1 ]; then
  python3 tools/inject_dylib.py "$1" out/Coolapk_16.7.4_noads.ipa build/NoAds.dylib --sign -
fi
ls -la out
