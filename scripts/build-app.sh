#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

identity_file="$HOME/.config/commit-bar/signing-identity"
identity=""
preview=false
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--preview" && "$preview" == false ]]; then
        preview=true
        shift
    elif [[ "$1" == "--sign" && $# -ge 2 && -n "$2" && -z "$identity" ]]; then
        identity="$2"
        shift 2
    else
        echo "用法 $0 [--preview] [--sign <代码签名证书名称或指纹>]" >&2
        exit 2
    fi
done

# A configured Mac must not silently switch to ad hoc if its signing key is missing.
if [[ -z "$identity" ]]; then
    if [[ -e "$identity_file" || -L "$identity_file" ]]; then
        identity="$(cat "$identity_file")"
        if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
            echo "请检查 $identity_file 中的代码签名证书指纹。" >&2
            exit 1
        fi
    else
        identity=-
    fi
fi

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
codesign --force --sign "$identity" --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    codesign --verify -R="certificate leaf = H\"$identity\"" "$app"
fi

if [[ "$preview" == true ]]; then
    target="$(mktemp -d /private/tmp/CommitBar-Preview.XXXXXXXX)/提交簿.app"
    ditto --norsrc --noextattr "$app" "$target"
    codesign --verify --deep --strict "$target"
    echo "$target"
    exit 0
fi

ditto -c -k --keepParent --norsrc --noextattr "$app" "$stage/CommitBar.zip"
mv "$stage/CommitBar.zip" build/CommitBar.zip
if [[ -e build/提交簿.app ]]; then
    mv "build/提交簿.app" "$stage/previous.app"
fi
ditto --norsrc --noextattr "$app" "build/提交簿.app"
codesign --verify "build/提交簿.app"
echo "已生成 build/提交簿.app 和 build/CommitBar.zip"
