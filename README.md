# SwiftRocket

一个 iOS 上的代理客户端（小火箭类），**双引擎**：自研 Swift 协议栈 + 可选的 sing-box Go 内核。

![界面](SwiftRocket/docs/screenshot.jpg)

## 特性

| 分类 | 能力 |
|---|---|
| **协议** | Shadowsocks / Trojan / VLESS / VMess / Hysteria2（可手填）+ Clash 导入的全部 |
| **引擎** | 原生 Swift 核心（轻量、有统计）/ sing-box 内核（全协议、规则分流） |
| **订阅** | Clash YAML / base64 / 纯文本；去重、自动更新（>12 小时） |
| **分流** | 全局 / 绕过大陆（内置列表）/ 智能（远程 rule-set）+ 机场规则导入 |
| **代理入口** | `127.0.0.1:1080` 同时提供 SOCKS5 与 HTTP |
| **传输** | TCP / WebSocket / gRPC / QUIC-UDP |
| **诊断** | 节点测速、实时流量、连接详情 |
| **交互** | 搜索、排序、使用引导 |

## 两个引擎的分工

| | 原生 Swift 引擎 | sing-box 引擎 |
|---|---|---|
| 体积 | 276 KB | 41 MB（含 Go 运行时） |
| 协议 | 3 种 | 全部 |
| 流量统计 | ✅ | ✅（经 Clash API） |
| UDP | ❌ | ✅ |
| 规则分流 | ❌ | ✅ |
| 许可证影响 | 无 | **GPL-3.0** |

## 仓库结构

```
.
├── SSClient/                 Swift Package：协议核心 + 命令行工具 + 单元测试
│   ├── Sources/ShadowsocksKit/
│   ├── Sources/sslocal/      命令行客户端
│   └── Tests/
├── SwiftRocket/              Xcode 工程：iOS App
│   ├── SwiftRocket/
│   └── docs/                 实现文档与界面截图
├── tools/bridge/             Go 桥接层：把 sing-box 暴露成 5 个函数
└── scripts/build-libbox.sh   构建 sing-box XCFramework
```

> App 工程通过相对路径 `../SSClient/Sources/ShadowsocksKit` 引用核心源码，
> 因此两个目录必须保持同级。

## 构建

### 1. 核心包与测试

```bash
cd SSClient
swift test          # 49 个单元测试
swift build -c release
```

命令行客户端：

```bash
./.build/release/sslocal -s 你的服务器:8388 -p shadowsocks -k 密码 -m aes-256-gcm
```

### 2. iOS App

```bash
# sing-box 内核约 138 MB，不进仓库，需本地生成
./scripts/build-libbox.sh

open SwiftRocket/SwiftRocket.xcodeproj
```

在 Xcode 里选 **Signing & Capabilities** → Team 选自己的开发者账号 → ⌘R。

免费 Apple ID 也能签（7 天有效期），但见下方"限制"。

### 关于 Frameworks 目录

Xcode 工程里对 `Frameworks/SingBox.xcframework` 有硬引用，
**缺少该文件时工程无法链接**（会报 `There is no XCFramework found`）。

所以首次构建 App 前必须先执行 `./scripts/build-libbox.sh`。
生成物 138 MB，已在 `.gitignore` 中排除，不要提交。

原生引擎是**运行时**的选择：节点编辑页里可以把引擎切回「原生」，
只影响连接行为，不影响编译。

## 测试

```bash
cd SSClient
swift test                  # 49 个单元测试
./scripts/protocol-test.sh  # 三协议互通（需 sing-box CLI）
./scripts/interop-test.sh   # 与 shadowsocks-rust 互通
```

App 侧提供了若干无头启动参数，便于自动化验证：

| 参数 | 作用 |
|---|---|
| `--autostart` | 启动即连接当前节点 |
| `--listen-port N` | 指定本地端口 |
| `--subscribe <url>` | 导入订阅 |
| `--test-latency` | 触发测速 |
| `--show-guide` / `--show-connections` / `--show-vmess-editor` | 打开对应界面 |

## 文档

| 文档 | 内容 |
|---|---|
| [sing-box 集成](SwiftRocket/docs/sing-box集成.md) | 工具链、桥接层、两个阻塞性 bug 的定位 |
| [订阅与分流](SwiftRocket/docs/订阅与分流.md) | 格式、协议映射、验证方法 |
| [协议表单](SwiftRocket/docs/协议表单.md) | VMess / Hysteria2 字段与生成配置 |
| [节点与订阅管理](SwiftRocket/docs/节点与订阅管理.md) | 排序、连接详情、自动更新 |
| [UDP 转发](SwiftRocket/docs/UDP转发.md) | UDP ASSOCIATE 验证与排查 |
| [体验优化](SwiftRocket/docs/体验优化.md) | 测速、去重、搜索、引导 |
| [规则分流与代码审计](SwiftRocket/docs/规则分流与代码审计.md) | 规则来源合并、8 项审计发现 |
| [上线前审查](SwiftRocket/docs/上线前审查.md) | 与 sing-box 的架构对比、压测结果 |

## 限制

1. **没有系统级 VPN**。iOS 的全局代理需要 `NEPacketTunnelProvider`，
   而该能力不向免费开发者账号开放。当前实现是 App 内的本地代理，
   真机需要在「设置 → Wi-Fi → 配置代理」里手动填 `127.0.0.1:1080`。
2. **App 必须保持前台**。iOS 会挂起后台进程，代理随之断开。
3. **App Store 无法上架**。VPN 类应用在中国区被禁止，且需要付费账号。

## 许可证

本项目编写的代码采用 **MIT**，详见 [LICENSE](LICENSE)。

但有一个重要的分叉 —— 取决于是否链接 sing-box：

| 构建方式 | 许可证 | 能否上架 App Store / TestFlight |
|---|---|---|
| `./scripts/toggle-engine.sh off` | **MIT** | ✅ 可以 |
| `./scripts/toggle-engine.sh on`（默认） | **GPL-3.0** | ❌ 条款冲突 |

因为 [sing-box](https://github.com/SagerNet/sing-box) 是 GPL-3.0，
静态链接后整体成为结合作品；而 GPL-3.0 与 App Store 的 DRM / 使用限制不兼容
（先例：2011 年 VLC 因此下架）。

细节见 [NOTICE](NOTICE) 与 [TestFlight 上架文档](SwiftRocket/docs/TestFlight上架.md)。
