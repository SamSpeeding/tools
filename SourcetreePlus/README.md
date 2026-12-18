# Sourcetree Plus

在 macOS 版 Sourcetree 工具栏添加自己的命令按钮。首次启动列表为空，只有手动保存的按钮才会出现。所有本地 Git 仓库共享同一组按钮，命令在点击时选中的工作副本根目录运行。

## 安装和授权

1. 打开 [0.2.1 安装包](releases/Sourcetree-Plus-0.2.1-adhoc.dmg)，将 Sourcetree Plus 拖到「应用程序」中，复制完成后推出镜像。
2. 启动程序。菜单栏使用随系统明暗变化的单色分支图标。点击它，选择「管理工具栏按钮…」打开面板。固定到 Dock 后，运行圆点由 macOS 的「桌面与程序坞」指示灯设置控制。取消固定后仅保留菜单栏。
3. 如果显示「待授权」，点击「重新申请权限」，再到「系统设置 → 隐私与安全性 → 辅助功能」允许 Sourcetree Plus。升级临时签名版后可能需要重新授权。若旧条目仍无效，移除它，再从「应用程序」添加新版。

## 添加按钮

1. 点击「添加按钮」，填写按钮文字。可以选择内置图标，或点「从文件导入…」。保存后图标副本在本机独立留存，删除原文件不影响显示。
2. 填入一行或多行 zsh 命令。比如想打开当前工作副本，可以填写 `open .`。保存按钮不会执行命令。
3. 按需选择「在新终端窗口中执行」。开启后可查看输出、输入内容，命令结束后保留终端。关闭后在后台运行，无法响应交互提示。
4. 点击「保存」，回到 Sourcetree 的仓库窗口。按钮组位于原生工具栏按钮左侧。空间不足时后面的按钮收入「更多」，若连「更多」都放不下，请拉宽窗口。
5. 点击面板中的按钮名称或图标可重新编辑，右侧「…」可调整顺序或删除。删除最后一项后工具栏和列表都会保持为空。

## 执行和数据

- 点击工具栏按钮会立即执行你配置的命令。悬停可核对目录和命令。只在可信仓库运行自己了解的命令。
- 每次点击独立启动命令。切换仓库不会改变已启动命令的目录，其他按钮也可以继续使用。
- 按钮配置和图标副本存放在 `~/Library/Application Support/SourcetreePlus/actions.json`，不写入项目目录。命令以明文保存在本机，请勿直接填写密钥。
- Plus 不记录命令输出，不显示执行状态。需要查看命令结果或输入内容时，请开启「在新终端窗口中执行」。

## 构建和验证

应用最低支持 macOS 13，当前测试目标为 macOS 14 及以上。安装 Xcode 后，可在本目录用 zsh 运行测试。测试使用临时 Git 目录和本地测试命令。

```sh
(
    set -e
    work=$(mktemp -d "${TMPDIR:-/tmp}/SourcetreePlusTests.XXXXXXXX")
    trap '/bin/rm -R -- "$work"' EXIT
    xcodebuild -project SourcetreePlus.xcodeproj -scheme SourcetreePlus \
        -destination 'platform=macOS' -derivedDataPath "$work/DerivedData" test
)
```

双击 `Scripts/package-dmg.command`，或在本目录执行 `./Scripts/package-dmg.command` 即可打包。脚本为每次打包创建独立的系统临时目录，调用 `Scripts/package-app.sh` 在其中编译应用并准备镜像内容。退出时会清理本次临时目录，项目中仅向 `releases/` 输出 DMG 和 SHA-256 校验文件。

安装包采用本机临时签名，未经 Apple 公证。打包时会验证应用签名、磁盘镜像和校验文件。也可手动验证下载的安装包。

```sh
cd releases
shasum -a 256 -c Sourcetree-Plus-0.2.1-adhoc.dmg.sha256
```
