#!/usr/bin/env bash
# Fetch pinned llama.cpp v1.2.0 and build ios/Frameworks/llama.xcframework.
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=v1.2.0; SRC=Frameworks/.llama.cpp-src
if [ ! -d "$SRC" ]; then
  git clone --depth 1 --branch "$TAG" https://github.com/ggml-org/llama.cpp "$SRC"
fi
if [ ! -d Frameworks/llama.xcframework ]; then
  (cd "$SRC" && ./build-xcframework.sh ios-device ios-sim)
  mkdir -p Frameworks
  cp -R "$SRC/build-apple/llama.xcframework" Frameworks/ 2>/dev/null || \
  cp -R "$(find "$SRC" -name llama.xcframework -maxdepth 3 | head -1)" Frameworks/
fi
echo "llama.xcframework ready: ios/Frameworks/llama.xcframework"
