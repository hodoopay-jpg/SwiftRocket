# SwiftRocket

一个 iOS 上的 Shadowsocks 客户端（小火箭类），**纯 Swift、零第三方依赖**，复用 `../SSClient` 的协议核心。

![界面](docs/screenshot.jpg)

## 现在能做什么

| 功能 | 状态 |
|---|---|
| 节点管理（增 / 删 / 改 / 选中） | ✅ |
| **三种协议**（原生引擎） | ✅ |
| **sing-box 内核**（全协议 + 规则分流） | ✅ 已集成 |
| **SOCKS5 + HTTP 同端口**（sing-box 引擎） | ✅ |
| 链接导入 `ss://` `trojan://` `vless://` | ✅ |
| **订阅导入**（Clash YAML / base64 / 纯文本） | ✅ |
| **全协议支持**（VMess / Hysteria2 / TUIC … 经 Clash 导入） | ✅ |
| **规则分流**（全局 / 绕过大陆） | ✅ sing-box 引擎 |
| **节点测速**（TCP 延迟，颜色分级） | ✅ |
| **搜索节点** | ✅ |
| **导入去重** | ✅ |
| **使用引导**（系统代理配置步骤 + 一键复制） | ✅ |
| **节点排序**（默认 / 名称 / 延迟） | ✅ |
| **手动创建 VMess / Hysteria2** | ✅ |
| **智能分流**（远程 rule-set）+ **机场规则导入** | ✅ |
| **UDP 转发**（sing-box 引擎） | ✅ |
| **连接详情**（实时连接表） | ✅ |
| **订阅自动更新**（>12 小时启动时刷新，整体替换） | ✅ |
| 配置持久化（JSON，Application Support） | ✅ |
| 内置 SOCKS5 代理引擎 | ✅ |
| 实时流量统计（上行 / 下行 / 连接数） | ✅ |
| 复制代理地址 | ✅ |
| **系统级全局代理（VPN）** | ❌ 需付费账号 |

### 两个引擎

| 引擎 | 体积 | 协议 | 流量统计 | 说明 |
|---|---|---|---|---|
| **原生**（自研 Swift） | 276 KB | SS / Trojan / VLESS | ✅ | 轻量、可读、无 GPL 约束 |
| **sing-box**（Go 内核） | 41 MB | 全部 | ❌ | 全协议、规则分流；**GPLv3** |

切换在节点编辑页。sing-box 引擎在 `127.0.0.1:1080` 同时提供 SOCKS5 和 HTTP，
真机可用「设置 → Wi-Fi → 配置代理 → 手动」直接接入。

详见 [sing-box 集成文档](docs/sing-box集成.md)。

### 原生引擎的协议支持

| 协议 | 传输 | 状态 |
|---|---|---|
| Shadowsocks | TCP + AEAD | ✅ |
| Trojan | TLS | ✅ |
| VLESS | TLS + TCP | ✅ |
| VLESS + REALITY | — | ❌ 需自建 TLS 栈 |
| Hysteria2 / TUIC | QUIC | ❌ 需 QUIC 拥塞控制 |
| VMess | — | ❌ 上游已弃用 |
| UDP 转发 | — | ❌ 仅 TCP |

## 已验证的事实

在 iOS 模拟器（iOS 27.2）中实测：

```
Mac 终端 curl --socks5 127.0.0.1:1080 https://example.com
    ↓
SwiftRocket.app（模拟器内）SOCKS5 服务
    ↓
App 内的 Shadowsocks AEAD 加密（iOS 编译产物）
    ↓
shadowsocks-rust 服务端
    ↓
example.com  →  HTTP 200 ✓
```

`lsof` 确认监听：`SwiftRock 21884 TCP 127.0.0.1:1080 (LISTEN)`。

也就是说：**协议核心在真实的 iOS 运行时里跑通了**，缺的只有 NetworkExtension 那一层。

## 运行

```bash
./scripts/demo.sh          # 一键：起服务端 → 构建 → 安装 → 自动开启 → 验证
open -a Simulator          # 手动操作界面
```

App 支持两个用于自动化验证的启动参数：

- `--autostart`：启动即连上当前选中的节点
- `--listen-port N`：指定本地 SOCKS5 端口（默认 1080）

## 架构

```
SwiftRocket/
├── SwiftRocket/
│   ├── SwiftRocketApp.swift        入口
│   ├── Models/
│   │   ├── ServerProfile.swift     节点模型
│   │   └── ProfileStore.swift      JSON 持久化
│   ├── Proxy/
│   │   └── ProxyManager.swift      引擎生命周期 + 流量统计
│   ├── Views/
│   │   ├── RootView.swift          主界面
│   │   ├── ServerEditView.swift    节点编辑
│   │   └── ImportView.swift        ss:// 导入
│   └── Support/Format.swift
└── ShadowsocksKit (core) ──────────▶ ../SSClient/Sources/ShadowsocksKit/
```

核心与命令行工具 `sslocal` **共用同一份源码**，保证行为一致。

## 关于账号

| 能力 | 免费 Apple ID | 付费开发者计划（$99/年） |
|---|---|---|
| 编译 App | ✅ | ✅ |
| 模拟器运行 | ✅ | ✅ |
| 本项目的本地 SOCKS5 代理 | ✅ | ✅ |
| 真机安装 | ✅（7 天过期） | ✅（1 年） |
| **NetworkExtension 全局代理** | ❌ | ✅ |
| TestFlight | ❌ | ✅ |

**结论：付费账号不是为了"调试方便"，而是全局代理功能的唯一入口。** 免费账号能装到手机上，但装上去也只是现在这个本地 SOCKS5 版本。

## 补齐全局代理需要做什么

1. 新增 **Packet Tunnel Extension** target（`NEPacketTunnelProvider`）
2. Entitlement：`com.apple.developer.networking.networkextension` = `packet-tunnel-provider`
3. 实现 TUN → 本机 SOCKS5 的转发（或直接接 `ShadowsocksTCPConnection`）
4. `NETunnelProviderManager` 保存配置与开关状态
5. App Groups 共享节点配置给 extension

> 注意：VPN 类 App 无法上架中国区 App Store；个人使用不受影响。
