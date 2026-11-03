#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
cd "$project_dir"
swift build -c release

app_dir="$project_dir/dist/Financas.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$project_dir/.build/release/Financas" "$app_dir/Contents/MacOS/Financas"
cp "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
cp "$project_dir/Resources/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
cp -R "$project_dir/Sources/Financas/Fonts" "$project_dir/Sources/Financas/Art" "$app_dir/Contents/Resources/"
xattr -cr "$app_dir"
codesign --force --deep --sign - "$app_dir"
echo "$app_dir"
