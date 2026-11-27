#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BREW_PREFIX="$(brew --prefix)"
export PATH="$BREW_PREFIX/opt/bison/bin:$BREW_PREFIX/opt/flex/bin:$PATH"

"$ROOT/macos/stage-angle.sh"

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
echo "Using Xcode toolchain: $(xcodebuild -version | tr '\n' ' ') | SDK: $SDK_PATH"

cmake -S "$ROOT/macos" -B "$ROOT/macos/build/native" -G Ninja \
  -DCMAKE_OSX_SYSROOT="$SDK_PATH" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DCMAKE_BUILD_TYPE=Release

cmake --build "$ROOT/macos/build/native" --parallel "$(sysctl -n hw.ncpu)"
