#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product CommitBar
bin="$(swift build -c release --show-bin-path)/CommitBar"

# Sign outside File Provider folders. They can add Finder metadata during signing.
stage="$(mktemp -d "${TMPDIR:-/tmp}/commitbar.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/提交簿.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/AppIcon.iconset" build
install -m 755 "$bin" "$app/Contents/MacOS/CommitBar"
strip -S -x "$app/Contents/MacOS/CommitBar"
mkdir -p "$app/Contents/Frameworks"
ditto --norsrc --noextattr "$(dirname "$bin")/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp -X .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
cp -X Support/Info.plist "$app/Contents/Info.plist"
swift scripts/Icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"

ditto -c -k --keepParent --norsrc --noextattr "$app" "$stage/CommitBar.zip"
mv "$stage/CommitBar.zip" build/CommitBar.zip
if [[ -e build/提交簿.app ]]; then
    mv "build/提交簿.app" "$stage/previous.app"
fi
ditto --norsrc --noextattr "$app" "build/提交簿.app"
codesign --verify "build/提交簿.app"
echo "已生成 build/提交簿.app 和 build/CommitBar.zip"
