#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="${SCRATCH:-$PWD/.build}"
app="${DEST:-$PWD/../Gyeot.app}"
if [[ -e "$app" && ! -f "$app/Contents/MacOS/Gyeot" ]]; then
    echo "기존 경로에 다른 앱이 있습니다. 다른 DEST 경로를 선택해 주세요." >&2
    exit 1
fi
config="${CONFIGURATION:-release}"
swift build --scratch-path "$scratch" -c "$config" -j 3
bin="$(swift build --scratch-path "$scratch" -c "$config" --show-bin-path)"
icons="$scratch/branding/AppIcon.iconset"
mkdir -p "$icons"
swiftc -parse-as-library -swift-version 5 Scripts/Icon.swift Sources/Gyeot/Mark.swift -o "$scratch/branding/draw"
"$scratch/branding/draw" "$icons"
iconutil -c icns "$icons" -o "$scratch/branding/AppIcon.icns"
plutil -lint Info.plist
# 동기화 중인 출력 폴더가 Finder 정보를 붙이기 전에 임시 폴더에서 서명을 마칩니다.
temp="$(mktemp -d "${TMPDIR:-/tmp}/ai-panel-build.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
target="$temp/Gyeot.app"
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
cp Info.plist "$target/Contents/"
install -m 755 "$bin/Gyeot" "$target/Contents/MacOS/Gyeot"
cp "$scratch/branding/AppIcon.icns" "$target/Contents/Resources/"
cp -R Sources/Gyeot/ProviderLogos "$target/Contents/Resources/"
codesign --force --sign - --identifier kr.gyeot.Gyeot "$target"
codesign --verify --deep --strict --verbose=2 "$target"
ditto --norsrc --noextattr "$target" "$app"
codesign --verify --deep --verbose=2 "$app"
printf '앱 경로  %s\n' "$app"
