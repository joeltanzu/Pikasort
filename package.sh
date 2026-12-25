#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
work=$(mktemp -d build/package.XXXXXXXX)
trap 'rm -rf "$work"' EXIT

xcodebuild -project Pikasort.xcodeproj -scheme Pikasort -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work/native" build
product="$work/native/Build/Products/Release/Pikasort.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$product/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
archive="Pikasort-$version.zip"
out="dist/$version"

# Verify the exact app a user gets from the ZIP before replacing any outputs.
ditto -c -k --keepParent --norsrc "$product" "$work/$archive"
unzip -tq "$work/$archive"
ditto -x -k "$work/$archive" "$work/unpacked"
app="$work/unpacked/Pikasort.app"
codesign --verify --strict --deep "$app"
architectures=$(lipo -archs "$app/Contents/MacOS/Pikasort")
for arch in arm64 x86_64; do
  if [[ " $architectures " != *" $arch "* ]]; then
    echo "Missing $arch in packaged app ($architectures)" >&2
    exit 1
  fi
done
(cd "$work" && shasum -a 256 "$archive" > "$archive.sha256" && shasum -a 256 -c "$archive.sha256")

mkdir -p "$out"
if [[ -e "$out/Pikasort.app" ]]; then
  mv "$out/Pikasort.app" "$work/previous.app"
fi
mv "$app" "$work/$archive" "$work/$archive.sha256" "$out/"
du -sh "$out/Pikasort.app" "$out/$archive"
