# HongguoPHP 本地复测

2026-12-18，在 Mac 上用 PHP 8.3.30 和 [本地文档](http://127.0.0.1:18973/) 复现。线上部署未访问、未修改。项目目录为 [HongguoPHP](../../HongguoPHP/)，改动前副本见 [baseline](baseline/)，校验值见 [file-hashes.txt](file-hashes.txt)。请将研究目录保留在 Web 根目录外。

## 可用范围

|问题|本轮结果|依据|
|---|---|---|
|榜单、筛选项、分类、最新上架、详情、分集|正常，榜单、分类和上新均测了下一页新剧 ID|[本地 HTTP 检查](discovery.log)|
|完整搜索|未恢复。App 搜索返回业务码 101144。仅首屏收到此错误时，使用 App 搜索建议|[本地 HTTP 检查](discovery.log)、[回归测试](compatibility.log)|
|单集视频模型、播放、下载|实时请求仍失败。上游 HTTP 200、正文 0 字节，本地三个入口返回 502|[本地复现脚本](smoke.py) 和下方对照|
|已取得有效模型后的处理|两份历史模型解析正常，受控 MP4 传输及音视频解码通过。实际平台新模型和新媒体仍未验证|[媒体测试记录](media.log)|
|新版 PC 是否能正常下载|未确认。已对 Windows 包做静态检查，未执行 Windows 客户端|[样本](pc-summary.json)、[REA](rea-engine.json)、[方法索引](methods.log)|

修改完成后，[最终复测](discovery-final.log) 的 29 个非视频文档示例全部通过。其中两个搜索示例使用建议模式，完整搜索翻页仅通过历史回放验证。

## 故障定位

[第 2 集对照验证](mac-v5/RESULTS.md)包含三次上游空正文检查、历史分集核对与本地 HTTP 下载结果。两份历史单集响应与本次请求使用的分集 ID 不同。实时模型仍未取得。

本地最初有四个默认调用失败。搜索返回 101144，视频三个入口都报 502 和 Syntax error。对比 HTTP 响应头、读取回调收到的字节数和 JSON 解码结果，发现模型响应 Content-Length 为 0，PHP 没有可解析的正文。请求尚未进入选清晰度、获取 CDN 分段或解密。样例剧分集及本轮新上架剧分集均复现。模型空响应的服务端原因未证实，不能据此确定为签名、设备、IP 或剧目权限问题。

|本地对照|现象|
|---|---|
|现有 PHP 的单集视频请求|上游 HTTP 200，0 字节，详情仍可返回 74 集|
|旧版 GET 批量与 POST 批量|两者均未取得正文|
|新版 PC 的播放器批量路径与新版单集请求体|沿用本地 PHP 原请求层，普通 JSON 和 gzip 请求均得到 200、0 字节。没有运行或移植 PC 的原生签名组件|
|[旧 Python 参考脚本](../../红果短剧.py) 的视频模型函数|相同示例 vid 7689903116275174462，旧 POST 批量返回 HTTP 200、0 字节，脚本报告上游响应不是 JSON|
|同轮与历史剧目详情|两部历史样例现在和 [10 月归档](../script-discovery-20261016/) 均有 can_download=false，不能单独解释本次变化|
|App 搜索与建议|以新版请求格式尝试完整搜索仍返回 101144。两个版本的建议接口对“重生”均返回 7 条剧目及 3 条普通词条|

没有把实验性视频请求、第三方服务、网页解析、设备轮换或额外运行时接入 PHP。上游未给出可用模型，仍需一次可用的同集授权请求或平台错误说明，才能进一步判断实际缺失的条件。仅需对照状态、时间、版本和脱敏后的响应结构，不应在公开记录中保存设备凭证、签名或临时媒体地址。

## 修改

- [api.php](../../HongguoPHP/api.php) 保留正常搜索和翻页。仅当首屏返回 101144 时使用建议，限制为有效剧目 ID，去重，过滤普通关键词和无关推荐。按剧名或别名匹配，忽略空格、标点和英文字母大小写。返回 data.source=suggest、matched_title、warnings，has_more=false，next_cursor 和 next_url 为 null。建议不能代表完整搜索。
- [common.php](../../HongguoPHP/common.php) 保留平台错误码，区分空正文和无效 JSON。
- [video.php](../../HongguoPHP/video.php) 区分上游请求、空模型、模型 JSON 及视频列表异常。失败返回 502 和具体提示，避免误发 MP4。
- [index.php](../../HongguoPHP/index.php) 说明建议模式及三个视频入口的共同前置条件。播放代码、设备配置和签名计算保持原样。
- 最终关键词抽查中，“重生”返回 7 部，“总裁”返回 9 部，“坠崖捡个参娃娃”仅命中该剧。虚构查询“不存在的剧名x9v7b46238q”返回 0 条。空列表也可能是建议没有覆盖该剧。

## 新版引擎证据

[跨版本请求依赖核查](VERSION-REVIEW.md)记录了 17 个 2.x 发行包及三个本地 1.x 样本的检查范围，区分随包资源、本机计算和平台返回的动态状态。

[GitHub v2.0.24](https://github.com/M4St3r0/hongguo-downloader/releases/tag/v2.0.24) 的 HongguoWinUI-2.0.24-full.nupkg 大小为 182559021 字节，SHA-256 为 `238e51af0804c3b85a6e2a52d6d8f45d8204e82318bf076a4630e6ef2daa24d6`，已与发布元数据核对。WinUI 客户端分离出引擎。对 .NET 10 的 Hongguo.Engine.dll 使用 REA inspect_managed_artifact，证据 ID 为 `ev_7ded4821cbcf332ad771ad74a7d084bf86257ca5e55e17ceb6aeaf2629652a1d`，文件 SHA-256 为 `56de6054d79401df87bbedfdee738ceee050737a4d0d2b986c4ea76d0940bdaa`。具体动作来自 [IL 静态检查](inspect_requests.py)，不代表 Windows 实机网络结果。

|方法与 RVA|静态观察|
|---|---|
|SearchPageAsync 0x40f90，ParseSearchSuggest 0x320fc|App 搜索与搜索建议是两个请求，客户端会补充建议|
|FetchSingleVideoModelAsync 0x4f1d4，FetchVideoModelsBatchAsync 0x4f894|保留 GET 视频模型查询及单集请求，批量增加播放器专用路径|
|SendPlaybackV5Async 0x5752c，SendPlaybackV5OnceAsync 0x58170|请求体压缩，存在 V5 与原生后备分支。客户端显式识别 0 字节响应，单独判断鉴权状态|
|ParseVideoModels 0x33624，ParseEpisodeList 0x32510|获取分集和取得实际视频模型为不同环节|

## MetaSec V5 的纯 PHP 可行性复核

[SDI 与批量查询复核](SDI-REVIEW.md)进一步区分 GET 预取、POST 播放及共享错误处理，并补充 macOS 本地回放结果。

后续已对原生 DLL 的联网依赖和会话来源做了[独立静态审计](V5-DEPENDENCIES.md)。现有证据支持本机计算签名，POST 播放还会用到平台动态会话数据。未发现作者提供远程代签的直接证据。

**已确认组件依赖，尚未验证纯 PHP 等价实现或真实 V5 请求。** 对同一份 v2.0.24 样本重新校验了 6 个 DLL 的 SHA-256。以下为静态元数据和导入、导出表对照，没有执行 Windows 程序。

|证据|观测结果|能说明的范围|
|---|---|---|
|[引擎](rea-engine.json) 和 [互操作程序集](rea-interop.json)|引擎的 4 个 V5 相关成员引用均指向 .NET 10 互操作程序集|引擎需要其他组件提供 V5 能力|
|本地程序集 ImplMap 与原生 PE 导出表|互操作程序集的 4 个 V5 相关导入中有 2 个涉及签名，4 个名称都与随包原生组件的导出匹配|签名依赖 Windows x64 原生代码。托管层只能说明调用关系，不能据此还原等价算法|
|[本地 PHP 检查](smoke.py) 的 video 项|原版 PHP 请求层复测返回 502，平台 HTTP 200 空正文|实时模型仍不可用。没有使用 V5，不能把这次结果归因于 V5|
|[离线媒体回归](test_media.py)|两份历史真实模型各读出 5 档清晰度，自制加密样片的解码哈希及三段读取通过|只覆盖模型到手后的本地处理|

互操作程序集 REA 证据 ID 为 `ev_cc9f7af8793f466e1759d6688c72e675b6cd61ccf415ce889b837bdfeb7e1952`。原生组件的 SHA-256 为 `94dc0968302baffd49e2cad89ff11c05c11d459bf4c0366e4d36a10d1c0a13a4`。导入、导出表的计数通过独立静态解析获得。

本机 PHP 8.3.30 运行于 macOS arm64，不能直接加载 Windows x64 组件。通过其他运行时调用原生组件仍有外部依赖。仅从组件形式无法判断纯 PHP 重写在理论上是否可行。要验证等价性，需要平台授权的签名规范和测试向量，或官方测试环境。未提取签名材料、改写鉴权逻辑或修改 PHP 应用。

## 本地回归与限制

在本目录运行以下命令。两个在线检查使用 127.0.0.1:18973 的本地 PHP，PHP 按实际接口访问 App 平台。smoke.py 在真实视频接口失败时会返回非零退出码，便于之后复测。

```sh
php -S 127.0.0.1:18973 -t ../../HongguoPHP
```

在另一个终端运行

```sh
python3 smoke.py
python3 discovery_checks.py
php test_compat.php
php test_replay.php
php ../php-single-model-20261014/test_offline.php
python3 test_media.py
```

[兼容性测试](compatibility.log) 13 项、[历史请求回放](replay.json) 46 组和[既有离线测试](offline.json) 124 项均通过。5 个 PHP 文件语法检查和 9 项参数及方法错误检查通过。

[媒体测试](test_media.py) 在临时副本中替换 App 响应，使用内网回环地址提供自制 MP4。旧模型只回放 JSON 和 HEAD，不访问已过期的历史链接。未加密样片整段下载逐字节一致，检查了 HEAD、首段、跨块、尾段、附件响应和越界 416。自制加密样片在测试副本的读取层直接注入测试密钥，验证完整媒体载荷、解码音视频哈希及三个分段。这个测试不覆盖从实时服务取得模型和该模型所需解密参数。

本机 FFmpeg 8.0 生成的样片在首个包含多个子样本的帧出现差异。其 [8.0 实现](https://github.com/FFmpeg/FFmpeg/blob/n8.0/libavutil/aes_ctr.c) 与 [7.1](https://github.com/FFmpeg/FFmpeg/blob/n7.1/libavutil/aes_ctr.c) 和 [8.0.1](https://github.com/FFmpeg/FFmpeg/blob/n8.0.1/libavutil/aes_ctr.c) 对不满一块的连续调用处理不同。使用隔离的 imageio-ffmpeg 0.6.0 所带 FFmpeg 7.1 重新封装，测试通过。该差异没有出现在本轮实时故障点，未据此修改 PHP。测试依赖仅在研究目录中，应用仍为五个 PHP 文件。
