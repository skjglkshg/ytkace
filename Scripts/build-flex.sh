#!/usr/bin/env bash
set -euo pipefail
# FLEX 5.22.10. Pin the source and build the device framework locally on the runner.
revision=e0acf59d06d498041f65bbea1e5914b6e4b39733
out="${1:?output directory required}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q
git -C "$tmp" fetch --depth 1 https://github.com/FLEXTool/FLEX.git "$revision"
git -C "$tmp" checkout -q --detach FETCH_HEAD
test "$(git -C "$tmp" rev-parse HEAD)" = "$revision"
xcodebuild -project "$tmp/FLEX.xcodeproj" -target FLEX -configuration Release \
  -sdk iphoneos ARCHS=arm64 ONLY_ACTIVE_ARCH=NO IPHONEOS_DEPLOYMENT_TARGET=15.0 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CONFIGURATION_BUILD_DIR="$out" \
  OBJROOT="$tmp/obj" SYMROOT="$tmp/sym" build
bundle="$out/FLEX.framework"
test -f "$bundle/Info.plist"
xcrun lipo "$bundle/FLEX" -verify_arch arm64
cp "$tmp/LICENSE" "$bundle/LICENSE.txt"
