#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p dist
if [[ ! -f Assets/Studio.icns ]]; then
  (cd Assets && swift -module-cache-path "${TMPDIR:-/private/tmp}/studio-swift-cache-$UID" -O Icon.swift)
fi
build="$(mktemp -d "${TMPDIR:-/private/tmp}/ratio-build.XXXXXXXX")"
app="$PWD/dist/光比工作室.app"
opts=()
if [[ "${1:-}" == "--qa" ]]; then
    app="${2:?请指定测试版应用路径}"
    opts=(-D STUDIO_QA Tests/Integration.swift)
fi
swiftc -O -whole-module-optimization -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
       -module-cache-path "${TMPDIR:-/private/tmp}/studio-swift-cache-$UID" \
       Source/*.swift "${opts[@]}" -o "$build/RatioStudio"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Web"
cp Info.plist "$app/Contents/Info.plist"
cp Assets/Studio.icns "$app/Contents/Resources/"
cp Web/* "$app/Contents/Resources/Web/"
mv -f "$build/RatioStudio" "$app/Contents/MacOS/"
rmdir "$build"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '已构建 %s\n' "$app"
