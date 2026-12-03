# ShadowsocksKit (Swift)

纯 Swift、零第三方依赖的代理协议核心，支持 **Shadowsocks / Trojan / VLESS**。
为 iOS 代理 App（小火箭那类）提供经过互通验证的协议实现。

## 支持的协议

| 协议 | 传输 | 状态 | 说明 |
|---|---|---|---|
| **Shadowsocks** | TCP | ✅ 已验证 | `aes-128-gcm` / `aes-256-gcm` / `chacha20-ietf-poly1305` |
| **Trojan** | TLS 1.2/1.3 | ✅ 已验证 | 标准 TLS + `hex(SHA224(password))` 认证 |
| **VLESS** | TLS + TCP | ✅ 已验证 | 不支持 REALITY / XTLS / WS / gRPC |

| 未支持 | 原因 |
|---|---|
| VLESS + REALITY | 需完全掌控 TLS 握手（ClientHello 构造），`Network.framework` 不暴露 |
| Hysteria2 / TUIC | QUIC 系，需自定义拥塞控制（Brutal）与包级混淆 |
| VMess | 协议已被上游弃用 |
| UDP 转发 | 仅实现 TCP 中继 |
| 插件（obfs / v2ray-plugin） | SIP003 未实现 |

## 架构

```
┌──────────┐  SOCKS5   ┌───────────────┐   SS / Trojan / VLESS   ┌──────────┐
│ 浏览器/App │ ────────▶ │ SOCKS5Server  │ ──────────────────────▶ │  服务端   │
└──────────┘           └───────────────┘                         └──────────┘
```

所有协议都归约成同一个接口：

```swift
protocol ProxyConnection {
    func send(_ data: Data) throws
    func receive() throws -> Data
    func shutdownWrite()
    func close()
}
```

`ProxyClientFactory` 按 `ProxyConfiguration` 分派：

- **Shadowsocks** → POSIX socket + AEAD 分块（SIP004）
- **Trojan / VLESS** → `TLSStream`（Network.framework）+ 各自的头部

## 模块

| 文件 | 职责 |
|---|---|
| `Crypto.swift` | `EVP_BytesToKey`、HKDF-SHA1、SHA-224（Trojan 认证） |
| `Cipher.swift` | Shadowsocks AEAD 分块编解码 |
| `TLSStream.swift` | 把 Network.framework 的回调式 TLS 包装成阻塞式读写 |
| `ProxyProtocol.swift` | 协议抽象与工厂 |
| `Trojan.swift` | Trojan 客户端 |
| `VLESS.swift` | VLESS 客户端（含响应头的增量解析） |
| `NodeLink.swift` | `ss://` / `trojan://` / `vless://` 链接解析 |
| `SOCKS5Server.swift` | 本地 SOCKS5 服务与双向中继 |
| `Socket.swift` | 阻塞式 TCP 封装 |
| `TrafficCounter.swift` | 流量与连接数统计 |

## 使用

```bash
swift build -c release

# Shadowsocks
./.build/release/sslocal -s your-server:8388 -p shadowsocks -k password -m aes-256-gcm

# Trojan
./.build/release/sslocal -s your-server:443 -p trojan -k password --sni your.domain

# VLESS
./.build/release/sslocal -s your-server:443 -p vless -u <uuid> --sni your.domain
```

## 测试

```bash
swift test                     # 25 个单元测试
./scripts/protocol-test.sh     # 三协议互通测试（需 .tools 下的 sing-box）
```

### 互通测试结果

对 **sing-box v1.14.7** 官方服务端：

| 协议 | 外部 HTTPS 穿透 | 本机目标 + 数据完整性 |
|---|---|---|
| Shadowsocks (aes-256-gcm) | ✅ | ✅ |
| Trojan | ✅ | ✅ |
| VLESS | ✅ | ✅ |

对 **shadowsocks-rust v1.25.0**，三种加密方式全部通过（另见 `scripts/interop-test.sh`）。

### 其他验证

- 25 个单元测试全过，含 Python 独立计算的 HKDF / EVP_BytesToKey / SHA-224 参考向量
- Trojan 头部逐字节断言
- 10 MiB 单流 sha256 一致；50 并发 × 64 KiB 回显全过，80 MiB/s
- release 产物 214 KB，仅链接系统框架

## 下一步：iOS 全局代理

需要付费开发者账号，补齐：

1. **Packet Tunnel Extension**（`NEPacketTunnelProvider`）
2. Entitlement：`com.apple.developer.networking.networkextension` = `packet-tunnel-provider`
3. TUN → 本机 SOCKS5 转发
4. App Groups 共享节点配置

> 免费账号不发放该 entitlement，模拟器也不支持 NE，因此这一步无法本地验证。
