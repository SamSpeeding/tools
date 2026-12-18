# BimmerLink 5.1.2 下载与静态核验

核验日期：2026-12-04。

## 下载文件

- 文件：`BimmerLink-5.1.2-IPAOMTK.ipa`
- 来源页面：https://ipaomtk.com/bimmerlink-ipa/
- 下载页面：https://ipaomtk.com/bimmerlink-ipa/download/
- 实际直链：https://file.ipaomtk.com/bimmerlink/bimmerlink-v5.1.2-IPAOMTK.COM.ipa
- 大小：122,190,793 字节，约 116.5 MiB。
- SHA-256：`b5f72e9e6e66395f995d3a4061710e8cb4082c1abc881bb33a0dbface70de4d7`
- 文件来自下载站，原样保存；未修改或重新打包，未覆盖原有 4.4、5.0.5 和 TryPlus 文件。

## 已确认

1. 苹果实时查询接口返回的当前正式版本为 **5.1.2**，发布日期 2026-09-26；未发现更新的正式版。官方入口：https://apps.apple.com/us/app/bimmerlink/id1065360416 。
2. 下载文件的 ZIP CRC 校验通过；包内版本为 **5.1.2**，构建 **11090**，Bundle ID 为 `com.stephangauch.BimmerDash`。这确认其包内声明，不等于确认代码与官方原包完全一致。
3. 主程序是 arm64 真机程序，`LC_ENCRYPTION_INFO_64.cryptid = 0`，已经砸壳。它不能直接作为 iOS 模拟器应用运行。
4. 主程序加载 `Bimmer_Protocol.dylib` 和 `SupportWelcome.dylib`，所以这是含第三方修改库的包。来源页面也将其标为修改版。
5. 主程序构建信息最低为 **iOS 15.0**。虽然修改包的 Info.plist 填了 10.0，使用时仍应以 iOS 15.0 为最低要求。

## 全权限状态：尚未证实

官方有“完整版本”和“CarPlay 附加功能”两项内购。来源页面提到修改功能，但没有可靠证明这两项在此包中均已解锁。

静态检查发现修改库存在混淆；主程序仍有 BillingManager、购买验证和 CarPlay 购买查询代码。仅凭这些库的存在、砸壳状态或下载页标题，不能判断所有付费功能都已解锁，也不能判断解锁一定无效。

本次没有签名安装、启动应用或连接车辆测试。因此此文件应视为 **最新版修改包候选**，不能标为“已实测全权限”。重新签名、CarPlay 授权和具体车辆支持情况也尚未验证。

## REA 证据锚点

- IPA 清单：`ev_9bcd14816c63d46f8ffc7aaf5ba871e677990bef86aba000585de3b0ca1b218e`
- 安全提取：`ev_54499ebaa6cc643e5c5d2c26a47f03179cb4aa595d124ed5db4a549abeae5dad`
- 修改库 Mach-O：`ev_d06cc02e33fc944dc400914fee22da8f1573c9c9591e7ab4864b6506ace7fd8e`
- 主程序 Mach-O：`ev_3314fb8184e61d87a86828961ef158c21a73c334899357268a31caebca8f4986`
- BillingManager 方法：`ev_d1d1e5f5ead2f99bdfe9ce307d6d50d3209d7cb31ea991b9d8b8b20012319137`
- CarPlay 购买查询静态反编译：`ev_02884962ebaf5924df44dd2cb3b849940969a9f46e538873345c31ef765743c3`

这些是本次静态分析会话的证据标识；不代表运行时验证。

## 2026-12-04 真机启动复测

用户使用 Sideloadly 在 iOS 18、iPhone 13 Pro 上安装。设备上应用标识为 `com.jch.BimmerDash`，版本 5.1.2、构建 11090。

通过 `devicectl device process launch --console` 实际启动两次，均在约 1 秒后以退出码 0 结束，未生成普通崩溃报告。已复现启动即退出，当前包不应标为可正常使用。具体退出调用方尚未定位，不能断言为证书、改包标识或某个修改库造成。

启动日志及复现脚本位于 `/Users/tt/Library/Caches/BimmerLink-Research/2026-12-04/`。原包保持不变。

## 其他新版包检索（2026-12-04）

目标：寻找另一份最新版 5.1.2 解锁 IPA，避免与已复现退出的 IPAOMTK 包混淆。

| 来源 | 本轮结果 |
| --- | --- |
| Sidelix 当前公开订阅 | 未取得 BimmerLink 新候选。 |
| R0GUEEE / kbdevs 社区清单 | 都记录 5.0.5，声称完整版和 CarPlay 解锁，指向同一下载地址；不是 5.1.2。原始详情页及下载地址实际请求均返回 HTTP 404。 |
| iOSGods 实际搜索接口 | 检索 BimmerLink、Bimmer 都仅返回 BimmerCode（另一款应用），未取得 BimmerLink 候选。 |
| AppTesters 当前公开订阅 | 未取得 BimmerLink 新候选。 |
| CyPwn 当前公开订阅 | 未取得 BimmerLink 新候选。 |
| IPA Universe / iKurd / ipaDuck | 页面分别标注 5.0.5 或 4.4，未作为最新版下载。 |
| IPA Library | 公开检索未返回匹配条目。 |
| AppDB | 本轮公开 API 请求返回 HTTP 404，未取得有效候选，不据此推断其全部库存。 |
| GitHub 代码与社区资源检索 | 未取得另一份 5.1.2 解锁包；发现的 BimmerLink 社区版本记录仍为 5.0.5。 |

社区清单来源：
- https://github.com/R0GUEEE/sidestore-sources/blob/main/apps/com-stephangauch-bimmerdash.json
- https://github.com/kbdevs/repo-aggregator/blob/main/chunk_9.json

已失效的社区原始链接：
- https://appstore.sidelix.vip/apps/11/2243
- https://appstore.sidelix.vip/download-repo-source/2006

结论：本轮仍未找到第二份可核验的最新版解锁包。现有 IPAOMTK 5.1.2 已复现启动即退出，不能作为“可用全权限包”交付。本轮未新增旧版 IPA，也未替换手机上的应用。

公开页面、订阅与 API 返回快照保存在 `/Users/tt/Library/Caches/BimmerLink-Research/2026-12-04/alt-*`。本结论只覆盖本轮已检查的来源。

## 真机定位与启动诊断包（2026-12-04）

iPhone 13 Pro，iOS 18.7.8，Sideloadly 自签版 5.1.2（11090）。LLDB 在启动早期捕获到后台队列调用系统退出函数。直接调用方为 Bimmer_Protocol.dylib，寄存器 x0 为 0，放行后进程以状态 0 退出。该库的触发条件尚未确定。

REA 核对了真机与包内模块的 Mach-O UUID，确认主程序以 LC_LOAD_WEAK_DYLIB 引用 Bimmer_Protocol.dylib。启动诊断版仅移除该文件，逐项比较了其余 1117 项的内容和权限。主程序及另一项强依赖 SupportWelcome.dylib 均保留。

文件为同目录的 BimmerLink-5.1.2-启动诊断版.ipa，SHA-256 为 `92d844505ebdc747b664749d801b7944afcd423977e5b7c9e36034060e8342eb`。此包供 Sideloadly 重新签名后回归启动，用户选择自行安装。诊断版的启动结果与付费功能状态均未验证。
