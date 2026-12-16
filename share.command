#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p dist
if [[ ! -f Assets/Studio.icns ]]; then
  (cd Assets && swift -module-cache-path "${TMPDIR:-/private/tmp}/studio-swift-cache-$UID" -O Icon.swift)
fi
base="$(mktemp -d "${TMPDIR:-/private/tmp}/studio-share.XXXXXXXX")"
app="$base/光比工作室.app"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
dest="$PWD/dist/光比工作室-$version-Mac分享版.zip"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Web"
for arch in arm64 x86_64; do
    swiftc -O -whole-module-optimization -swift-version 5 -target "$arch-apple-macosx14.0" \
        -module-cache-path "${TMPDIR:-/private/tmp}/studio-swift-cache-$UID" \
        Source/*.swift -o "$base/$arch"
done
lipo -create "$base/arm64" "$base/x86_64" -output "$app/Contents/MacOS/RatioStudio"
cp Info.plist "$app/Contents/Info.plist"
cp Assets/Studio.icns "$app/Contents/Resources/"
cp Web/* "$app/Contents/Resources/Web/"
cp "1.2 改动说明.md" "$app/Contents/Resources/"
codesign --force --sign - "$app"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$base/share.zip"
ditto -x -k "$base/share.zip" "$base/unpack"
codesign --verify --strict --all-architectures "$base/unpack/光比工作室.app"
mv "$base/share.zip" "$dest"
printf '已构建 %s\n' "$dest"
