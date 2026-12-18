# 现有 PHP 视频模型的 HTTP 层复核

2026-12-18 在原 Mac、现有 PHP 设备档案上测试。项目文件未修改，未轮换设备，未运行作者客户端，没有使用代理环境变量。测试脚本仅在研究目录记录经过筛选的 HTTP 元数据，不记录签名、Cookie、设备凭据和媒体地址。

## 可重复结果

```sh
php /Users/tt/tools/rea/research/php-recheck-Di3yKCpI/v5-http/probe.php baseline
```

该命令直接调用当前 PHP 的参数与签名实现，再使用 curl 发请求。成功条件为模型内有非空 video_list。失败时退出码为 1。命令实际执行结果为上游 HTTP 200、Content-Length 0、正文 0 字节，退出码 1。

|测试|HTTP 协议|请求体字节|接收正文|总耗时|结果|
|---|---|---|---|---|---|
|原有单集 POST|HTTP/2|272|0|0.124 秒|失败|
|详情 POST 对照|HTTP/2|438|70,149|0.396 秒|74 集，成功|
|单集 POST 强制 HTTP/1.1|HTTP/1.1|272|0|0.188 秒|失败|
|单集 POST 指定 Accept-Encoding identity|HTTP/2|272|0|0.121 秒|失败|

详情经过 Brotli 压缩后的传输量为 5,495 字节，解压后的正文能被当前 PHP 正常解析。视频模型三个测试都实际收到 Content-Length 0。没有重定向，curl 没有传输错误。Mac 时间与服务器 Date 的差值为 0、0、-1、0 秒。没有 HTTP_PROXY、HTTPS_PROXY、ALL_PROXY 及其小写环境变量。测试使用 PHP 8.3.30、libcurl 8.19.0、OpenSSL 3.6.4。

各测试重新计算当前时间和签名，比较的请求目的、设备档案和业务请求体相同，不是字节完全相同的签名重放。无法单凭这些测试排除 CDN 及服务器内部路径差异。

## 已查明

- 当前代码没有视频模型持久缓存、重试或作者代签服务。它直接调用官方主机，0.1 秒量级的返回也经过了真实网络。
- 当前 video.php 只走单集 POST 路径，未使用新版 GET 批量路径。
- 当前 common.php 的签名实现保留此前的 Helios、Medusa 和 Gorgon。本次测试未引入任何 V5 实现。现有 Argus、Ladon 字段只是时间戳编码，不应将其称为已经完整实现这两套算法。
- 下载尚未开始。错误发生于模型响应边界，MP4 解密、HTTP Range、PHP 流式输出均未参与这些失败。
- 没有证据支持将空响应归因于 PHP JSON 解析、Brotli 解压、HTTP/2 特有行为、本机时间明显漂移或通用 HTTPS/POST 失败。

## 尚未确定

上游没有给出可解析的错误码或原因。该结果无法区分签名版本、设备会话、请求格式、服务端策略和目标内容状态。需与新版完整请求进行对照，不能把空响应直接解释成 SDI 缺失或设备失效。

测试文件分别为 baseline.json、detail.json、http1.json 和 identity.json。日志中的 http_version 为 libcurl 常量，其中 3 表示 HTTP/2，2 表示 HTTP/1.1。probe.php、observed_request.php 仅用于研究目录内复现。
