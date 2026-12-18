# V5 托管调用边界和 GET 请求构造

## 结论

本轮只读 v2.0.24 程序集与本地 PHP，没有发送平台请求，没有改应用文件。

GET 的参数序列化、URL 和签名头均由原生 `hg_sign_tab_v5` 返回。托管层只把结果交给 HttpClient 并补设备上下文。GET 路径没有调用 SDI 交换，也没有调用 V5 material 初始化。初始化唯一的直接调用来自 POST 的 `SendPlaybackV5Async`，因此目前不能把 POST 的两个前置条件强加给 GET。

`HTTP 200` 空正文在客户端中与 hard auth 错误分开判断。后者条件是 HTTP 401、403，或者成功 HTTP 内 JSON 数字 `code=110`。空正文自身不足以判定内容权限拒绝。

## 文件与入口

- `pc/Hongguo.Engine.dll` SHA-256 `56de6054d79401df87bbedfdee738ceee050737a4d0d2b986c4ea76d0940bdaa`。
- `pc/Hongguo.Core.Interop.dll` SHA-256 `5cb5ed2cb73993610995a97e35fbd59ef738cf6cc2bb34a15e48e2118625abe1`。
- `.NET` GET 发送体位于 `<ProbeVideoTabOriginsAsync>d__45.MoveNext`，RVA `0x55bd4`。签名调用位于该方法 CIL 偏移 `0x01b1`。
- `.NET` GET 编排位于 `<SendVideoTabAsync>d__43.MoveNext`，RVA `0x596e4`。
- 托管 `SignTabV5` 的 RVA `0x2648`。
- 证据用 [get-path.il.txt](get-path.il.txt)、[native-boundary.il.txt](native-boundary.il.txt)、[context.il.txt](context.il.txt) 和 [boundary-context.il.txt](boundary-context.il.txt) 保留原始 CIL 及来源类型。

## GET 入参和返回

托管方法接收四个 UTF-16 .NET string，分别是 profile JSON、origin、pathname、videoId。它先将四个字符串独立转 UTF-8，连同 UTF-8 字节长度和 `ulong ticketMs` 传给原生组件。

```c
struct HgBuffer {
    intptr_t Ptr;
    uintptr_t Len;
    uintptr_t Cap;
};
int32_t hg_sign_tab_v5(
    const uint8_t *profileJsonPtr, uintptr_t profileJsonLen,
    const uint8_t *originPtr, uintptr_t originLen,
    const uint8_t *pathnamePtr, uintptr_t pathnameLen,
    const uint8_t *videoIdPtr, uintptr_t videoIdLen,
    uint64_t ticketMs, struct HgBuffer *outJson);
```

以上为根据元数据还原的 ABI。Windows 64 位图像使用其本机调用约定，不能将它当作 macOS arm64 的可直接调用函数。

- `profileJson` 从选定的 `StoredDeviceState.ProfileJson` 读取，未在调用前重新序列化。
- `ticketMs` 从注入的 `_utcNowMs` 取得，默认以 Unix 毫秒计时。
- 请求路径为 `/reading/bookapi/video_tab/multi_video_model/v1/`。传入 `videoId` 字符串，托管层不构建 query。
- 原生结果是 UTF-8 JSON，对应 DTO 字段 `url`、`headers`、`body_b64`。
- `headers` 是二维字符串数组，各行前两项作为 name/value。GET 忽略 DTO body，并为 `NativeSignedRequest.Body` 使用空 byte 数组。
- `HgBuffer` 有三个指针宽度字段，内存生命周期以 `hg_free_buffer` 结束。
- 接口声明的原生库名为 `hongguo_core`。静态 P/Invoke mapping flags 为 Winapi 和 NoMangle。

## HTTP 行为

客户端创建 GET，URL 完全来自 NativeSignedRequest.Url。遍历原生 headers，跳过 `content-type`，其余使用 `TryAddWithoutValidation` 加入。

随后 `ApplyReadingContextHeaders` 增加以下固定字段。

|头字段|值来源|
|---|---|
|x-ss-dp|固定 8662|
|lc|固定 101|
|x-tt-store-region|固定 cn|
|x-tt-store-region-src|固定 uid|
|x-tt-dt|所用设备的 DeviceToken，非空才加|
|Cookie|设备保存状态，过滤过期项|

Cookie builder 以空 csrf token、store-region 与 install_id 开始，合入未过期响应 Cookie，最后单独处理设备 ttreq。没有在本轮提取任何实际票据。

API HttpClient 自动解 gzip/deflate，允许重定向，禁用自动 Cookie 容器并由程序管理 Cookie，超时 30 秒。收到响应时先保存服务器设置的 Cookie，然后读取正文。

默认 origin 顺序如下。成功使用过的 origin 会被优先选中。

1. `api5-normal-sinfonlineb.fqnovel.com`
2. `api5-normal-hl.fqnovel.com`
3. `api5-normal-lf.fqnovel.com`
4. `api5-normal-sinfonlinea.fqnovel.com`
5. `api5-normal-sinfonlinec.fqnovel.com`

## 初始化资源的实际格式

`Hongguo.Engine.Assets.metasec-v5-74532.cache` 为 5,412,313 字节。托管代码首先尝试内嵌资源，然后本地缓存，最后从 APK 的两个 Range 取回后直接拼接。原生初始化接收完整压缩字节串。

离线实验确认这份缓存由两个无 zlib 头的 DEFLATE 数据流直接拼接，各自解压到完整结束，无剩余压缩数据。

|块|压缩字节|解压后字节|格式|
|---|---|---|---|
|第一块|3,914,490|10,367,780|Dalvik DEX 035|
|第二块|1,497,823|4,501,136|ELF 64-bit ARM aarch64 shared object|

解出内容写到 `material-dex.bin` 与 `material-elf.bin`，完整哈希见 [material-layout.json](material-layout.json)。ELF 的 Build ID 为 `ed41f6409e96bf4d0dde0400c0e64088eca16d50`。这些数据由公开客户端随包提供，本轮无需下载 APK。

该成果证明可以在 Mac 上取得原始 Android 材料供离线分析，不表示已经移植签名函数，也没有证明这些材料为 GET 必需。

## 与目前 PHP 的实质差异

|环节|现有 PHP|v2.0.24 GET|
|---|---|---|
|视频请求|POST `/novel/player/video_model/v1/`|GET `/reading/bookapi/video_tab/multi_video_model/v1/`|
|URL 与签名|PHP 自建 query、旧 HM、Gorgon、简化 Argus/Ladon|原生组件返回完整 URL 与 header 集|
|设备上下文|固定 profile|StoredDeviceState 档案与响应 Cookie|
|内容|明文 JSON body|无 body|
|地址|固定 sinfonlinec|客户端配置五个官方域名|
|动态 Cookie|当前未持续保存响应 Cookie|吸收响应 Cookie，并过滤过期记录|

这些差异不能单独证明根因。需要对同一输入生成离线原生结果，并核对发送字节，再做最小实时测试。签名结果中 URL query 的具体次序、编码和 header 内容属于原生层，托管 CIL 无法给出。
