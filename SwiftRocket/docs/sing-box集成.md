# 集成 sing-box 内核

把 sing-box 的 Go 内核编译成 XCFramework 嵌进 App，UI 保留我们自己的。

## 成果

| 项目 | 数值 |
|---|---|
| XCFramework 体积 | 138 MB（设备切片 47 MB + 模拟器切片 91 MB） |
| App 体积 | 276 KB → **41 MB** |
| 内核启动耗时 | 约 2 秒 |
| 支持协议 | sing-box 全部（Shadowsocks / Trojan / VLESS / VMess / Hysteria2 / TUIC / AnyTLS / WireGuard / SSH …） |
| 监听端口 | `127.0.0.1:1080`，**同时提供 SOCKS5 与 HTTP** |

## 工具链

```bash
# Go（sing-box 1.14 要求 1.26+）
curl -L -o go.tar.gz https://go.dev/dl/go1.26.11.darwin-arm64.tar.gz
tar xzf go.tar.gz

# gomobile
export PATH="$PWD/tools/go/bin:$PWD/tools/gopath/bin:$PATH"
export GOPATH="$PWD/tools/gopath"
go install golang.org/x/mobile/cmd/gomobile@latest
go install golang.org/x/mobile/cmd/gobind@latest

# sing-box 源码
git clone --depth 1 --branch v1.14.7 https://github.com/SagerNet/sing-box.git
```

## 桥接层

`tools/bridge/bridge.go` —— 只有 5 个导出函数，配置整体作为 JSON 字符串传递：

```go
func Start(configJSON string) error
func Stop()
func IsRunning() bool
func Check(configJSON string) error
func Version() string
```

**为什么不用官方 libbox**：libbox 1.14 已经移除了 `NewBox`，只保留 `NewCommandServer` / `NewBridgeService` —— 那是给 NetworkExtension 用的架构。我们不需要 NE（没有付费账号），所以直接用根包的 `box.New` + `box.Context` 自己拼上下文：

```go
ctx := box.Context(context.Background(),
    include.InboundRegistry(), include.OutboundRegistry(), include.EndpointRegistry(),
    include.DNSTransportRegistry(), include.ServiceRegistry(), include.CertificateProviderRegistry())

options, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(configJSON))
instance, err := box.New(box.Options{Context: runCtx, Options: options})
instance.Start()
```

## 打包

```bash
cd tools/bridge
go get -tool golang.org/x/mobile/cmd/gobind     # Go 1.24+ 的 tool 指令，否则 gomobile 报错

gomobile bind \
  -target=ios \
  -tags "with_quic,with_wireguard,with_utls" \
  -ldflags="-s -w" \
  -o ../SingBox.xcframework \
  .
```

产物是**静态框架**，Xcode 侧只需链接，不需要 Embed。

两个必须的链接参数：

| 参数 | 原因 |
|---|---|
| `-ObjC` | Go 静态库的 Objective-C 符号需要强制加载 |
| `-lresolv` | Go 的 DNS 解析器引用 `_res_9_ninit` 等符号，否则链接失败 |

## 踩到的两个坑

### 坑 1：启动阻塞主线程 → 白屏

第一版在 `.task` 里同步调 `BridgeStart`，Go 运行时初始化要 1–2 秒，主线程被卡住，SwiftUI 根本没渲染，界面全白。

**修复**：放到 `DispatchQueue.global`，状态机加 `.starting`，完成后再回主线程更新。

### 坑 2：uTLS 在 iOS 上永久阻塞

Trojan / VLESS 节点一启动就卡在「启动中」，永不返回、也不报错。

二分定位：换成不带 TLS 的 Shadowsocks 节点，2 秒正常起来 → 问题在 TLS 出站。
再在 macOS 上用同一份桥接层跑，0.00 秒正常 → 问题在 iOS 特有条件。

根因是配置里默认启用的 **uTLS 指纹模拟**在 iOS 独立运行（非 NetworkExtension）场景下阻塞。

**修复**：配置里显式关闭：

```json
"tls": { "enabled": true, "server_name": "...", "utls": { "enabled": false } }
```

代价：失去 TLS 指纹伪装能力，对强 DPI 环境不利。这是当前架构下的取舍。

## 验证

App 跑在 iOS 27.2 模拟器，节点为 Trojan（TLS）与 Shadowsocks（无 TLS）两种：

| 测试 | Shadowsocks 节点 | Trojan 节点 |
|---|---|---|
| sing-box 启动 | ✅ 2s | ✅ 2s |
| SOCKS5 穿透 | ✅ HTTP 200 | ✅ HTTP 200 |
| HTTP 穿透 | ✅ HTTP 200 | ✅ HTTP 200 |
| 内容一致性 | 577 字节 = 直连 | 577 字节 = 直连 |

## 流量统计（Clash API）

sing-box 自身不暴露计数器，但它的 Clash API 有。

### 踩坑：/traffic 是坏的

最直觉的做法是订阅 `GET /traffic` 流式接口（每秒一行 `{"up":N,"down":N}`）。
实测**恒为 0**，即使正在跑 8 MB 下载也一样：

```json
{"up":0,"down":0}
{"up":0,"down":0}
```

### 正确做法：/connections 的累计值

`GET /connections` 返回的不只是连接列表，还有累计计数：

```json
{
  "connections": [...],
  "uploadTotal": 2429,
  "downloadTotal": 8530273,
  "memory": ...
}
```

于是改成每秒轮询这个接口，直接读累计值。实测下载 8 MB 后，UI 显示 **下行 8.0 MB**，与 `curl` 报告的 `size_download` 完全一致。

### 配置

```json
"experimental": {
  "clash_api": { "external_controller": "127.0.0.1:9090" }
}
```

需要编译时带 `with_clash_api` 标签。

### 实现

`Engine/ClashAPIClient.swift`：每秒 `GET /connections`，取 `uploadTotal` / `downloadTotal` / 连接数，
通过 `@MainActor` 回调推给 `ProxyManager`，复用原有的 `TrafficCounter.Snapshot` 结构。

## 许可证

**sing-box 是 GPLv3**。静态链接进 App 后，整个 App 分发时必须开源。自己用不受影响，但如果要上架或分发二进制，必须遵守 GPLv3。

## 仍未完成

| 功能 | 状态 |
|---|---|
| 流量统计 | ❌ sing-box 路径无统计（需接 Clash API） |
| 规则分流 UI | ❌ 引擎支持，界面未做 |
| 订阅导入 | ❌ |
| 完整协议表单 | ⚠️ 目前仍只有 SS / Trojan / VLESS 三种表单，其他协议需手写 JSON |
| 全局 VPN | ❌ 仍需付费账号 + NetworkExtension |
