#!/bin/bash
# Builds a universal 7-Zip.app. It needs only the Command Line Tools: xcode-select --install
# usage: build.sh [output folder] [existing universal 7zz]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
out="${1:-$here/b}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
tool="${2:-}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [ -z "$tool" ]; then
  tool="$work/7zz"
  for arch in x64 arm64; do
    make -C "$root/CPP/7zip/Bundles/Alone2" -j"$(sysctl -n hw.ncpu)" -f ../../cmpl_mac_$arch.mak >"$work/$arch.log" 2>&1 \
      || { tail -30 "$work/$arch.log"; exit 1; }
  done
  lipo -create "$root"/CPP/7zip/Bundles/Alone2/b/m_{x64,arm64}/7zz -output "$tool"
fi

app="$work/7-Zip.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset"
for arch in x86_64 arm64; do
  swiftc -O -target $arch-apple-macos11.0 -o "$work/app-$arch" "$here"/Sources/*.swift &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create "$work/app-x86_64" "$work/app-arm64" -output "$app/Contents/MacOS/7-Zip"
cp "$tool" "$app/Contents/MacOS/7zz"

swiftc -o "$work/icon" "$here/MakeIcon.swift"
"$work/icon" "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp "$root"/DOC/{License,copying,unRarLicense}.txt "$app/Contents/Resources/"
version="$(awk '$2 == "MY_VERSION_NUMBERS" { gsub(/"/, "", $3); print $3 }' "$root/C/7zVersion.h" | tr -d '\r')"
sed "s/@VERSION@/$version/g" "$here/Info.plist" > "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"

codesign --force -s - "$app/Contents/MacOS/7zz"
codesign --force -s - "$app"
rm -rf "$out/7-Zip.app"
ditto "$app" "$out/7-Zip.app"
echo "$out/7-Zip.app"
