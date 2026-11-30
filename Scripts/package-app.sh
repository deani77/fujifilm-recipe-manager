#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output_dir="${1:-$PWD/dist}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
build_dir="${RECIPE_BUILD_PATH:-$PWD/.build}"
swift_flags=(-c release --scratch-path "$build_dir")
if [[ "${RECIPE_DISABLE_PACKAGE_SANDBOX:-0}" == "1" ]]; then swift_flags+=(--disable-sandbox); fi
swift build "${swift_flags[@]}"
bin_dir="$(swift build "${swift_flags[@]}" --show-bin-path)"
staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/recipe-manager-package.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
app_path="$staging_dir/Fujifilm Recipe Manager.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$bin_dir/RecipeManager" "$app_path/Contents/MacOS/RecipeManager"
cp Packaging/Info.plist "$app_path/Contents/Info.plist"
iconset_path="$staging_dir/AppIcon.iconset"
mkdir -p "$iconset_path"
for points in 16 32 128 256 512; do
    sips --resampleHeightWidth "$points" "$points" Packaging/Assets/AppIcon.png \
        --out "$iconset_path/icon_${points}x${points}.png" >/dev/null
    pixels=$((points * 2))
    sips --resampleHeightWidth "$pixels" "$pixels" Packaging/Assets/AppIcon.png \
        --out "$iconset_path/icon_${points}x${points}@2x.png" >/dev/null
done
iconutil --convert icns "$iconset_path" --output "$app_path/Contents/Resources/AppIcon.icns"
# Sign outside synced folders, which can attach Finder metadata to loose bundles.
xattr -cr "$app_path"
codesign --force --sign - --entitlements Packaging/RecipeManager.entitlements "$app_path"
codesign --verify --deep --strict "$app_path"
archive_path="$output_dir/Fujifilm-Recipe-Manager-macOS-$(uname -m).zip"
ditto --norsrc -c -k --keepParent "$app_path" "$archive_path"
echo "$archive_path"
