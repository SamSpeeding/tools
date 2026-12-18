#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
work=$(mktemp -d "${TMPDIR:-/tmp}/SourcetreePlus.XXXXXXXX")
readonly work
trap '/bin/rm -R -- "$work"' EXIT
./Scripts/package-app.sh "$work"
mkdir -p releases

app="$work/image/Sourcetree Plus.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
name="Sourcetree-Plus-${version}-adhoc.dmg"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -volname 'Sourcetree Plus' -fs HFS+ -format UDZO \
    -srcfolder "$work/image" "$work/$name"
hdiutil verify "$work/$name" >/dev/null
(
    cd "$work"
    shasum -a 256 "$name" > "$name.sha256"
    shasum -a 256 -c "$name.sha256"
)
mv "$work/$name" "$work/$name.sha256" "$PWD/releases/"
echo "安装包和校验文件已保存到 $PWD/releases"
echo "使用本机临时签名，未经过 Apple 公证。"
