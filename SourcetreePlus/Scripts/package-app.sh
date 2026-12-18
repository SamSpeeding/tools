#!/bin/zsh
set -euo pipefail
if [[ $# -ne 1 || ! -d "${1:-}" ]]; then
    echo "用法：$0 <临时工作目录>" >&2
    exit 2
fi
work=${1:A}
cd "${0:A:h:h}"
# 仅在调用方提供的目录中新建产物目录，已有同名目录时直接退出。
mkdir "$work/DerivedData" "$work/image"

xcodebuild -project SourcetreePlus.xcodeproj -scheme SourcetreePlus \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$work/DerivedData" -quiet build

app="$work/image/Sourcetree Plus.app"
ditto "$work/DerivedData/Build/Products/Release/SourcetreePlus.app" "$app"
plutil -lint "$app/Contents/Info.plist"
test -s "$app/Contents/Resources/AppIcon.icns"
codesign --verify --deep --strict "$app"
