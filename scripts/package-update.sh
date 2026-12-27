#!/bin/bash
# Produce one immutable set of assets for GitHub, Sparkle and Homebrew.
set -euo pipefail
cd "$(dirname "$0")/.."
tools=.build/artifacts/sparkle/Sparkle/bin
plist=Support/Info.plist
name=$(plutil -extract CFBundleDisplayName raw "$plist")
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
account=$(plutil -extract CFBundleIdentifier raw "$plist")
out="build/releases/v$version"
if [[ -e "$out" ]]; then
    echo "$out 已存在，请复用原附件或递增版本号。" >&2
    exit 1
fi

./scripts/build-app.sh
if [[ "$("$tools/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw "$plist")" ]]; then
    echo "钥匙串里的提交簿更新密钥与应用公钥不匹配。" >&2
    exit 1
fi

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
arch=$(lipo -archs "build/$name.app/Contents/MacOS/CommitBar")
[[ "$arch" == arm64 ]] || { echo "当前发布渠道要求 arm64。" >&2; exit 1; }
zip="CommitBar-v$version-macOS-$arch.zip"
mkdir "$stage/assets"
cp build/CommitBar.zip "$stage/assets/$zip"
ditto -x -k "$stage/assets/$zip" "$stage/check"
codesign --verify --deep --strict "$stage/check/$name.app"

repo=https://github.com/erjin-zhi/commit-bar
prefix="$repo/releases/download/v$version/"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$prefix" \
    --link "$repo/releases/tag/v$version" --maximum-deltas 0 "$stage/assets"
feed="$stage/assets/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$feed"
read_field() { xmllint --xpath "string(/rss/channel/item/$1)" "$feed"; }
[[ "$(read_field 'enclosure/@url')" == "$prefix$zip" ]]
[[ "$(read_field 'enclosure/@length')" == "$(stat -f %z "$stage/assets/$zip")" ]]
[[ "$(read_field '*[local-name()="version"]')" == "$build" ]]
[[ "$(read_field '*[local-name()="shortVersionString"]')" == "$version" ]]
signature=$(read_field 'enclosure/@*[local-name()="edSignature"]')
"$tools/sign_update" --account "$account" --verify "$stage/assets/$zip" "$signature"
(cd "$stage/assets" && shasum -a 256 "$zip" > "$zip.sha256")
mkdir -p build/releases
mkdir "$out"
cp "$stage/assets/$zip" "$stage/assets/$zip.sha256" "$feed" "$out/"
echo "已生成并验证 $out 内的三个发布附件。"
