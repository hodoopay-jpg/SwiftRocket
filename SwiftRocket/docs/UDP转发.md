# UDP 转发

## 结论：已经能用，不需要额外开发

原本以为要补 UDP relay，实测发现 **sing-box 的 `mixed` inbound 本身就支持 SOCKS5 UDP ASSOCIATE**，
整条链路是通的：

```
UDP 客户端
  → SOCKS5 UDP ASSOCIATE (127.0.0.1:1080)
  → App 内 sing-box
  → Shadowsocks UDP 出站
  → 服务端
  → 目标 UDP 服务
```

## 验证方法

Python 标准库没有 SOCKS5 UDP 客户端，手写了一个（`scripts/udp_socks_test.py`）：

1. TCP 连接代理，完成握手
2. 发 `CMD=0x03`（UDP ASSOCIATE），拿到中继地址
3. 向中继地址发 UDP 包，包头 `RSV(2) FRAG(1) ATYP(1) ADDR PORT(2)`
4. 收包时剥掉同样的包头

## 验证结果

| 测试 | 结果 |
|---|---|
| 单包回显（9 字节） | ✅ |
| 大包（1200 字节） | ✅ |
| 连续 20 包 | ✅ **20/20** |
| Clash API 流量记录 | ✅ upload 1398 / download 1398 字节 |

## 排查记录

第一次测试**失败**：回显内容前面多了 2 字节 `J\x9b`，解析出来的来源地址是 `:1`。

原因在**测试脚本**，不在代理：

```python
# 错误：IPv4 的偏移漏掉了 2 字节端口
offset = 4 + 4

# 正确
offset = 4 + 4 + 2
```

包头是 `RSV(2) + FRAG(1) + ATYP(1) + ADDR(4) + PORT(2) = 10` 字节，我按 8 算的，
所以每次多吐 2 个字节出来。

修正后全部通过。**代理本身一直是对的。**

## 引擎差异

| 引擎 | UDP |
|---|---|
| **sing-box** | ✅ 支持 |
| 原生 Swift | ❌ 只实现了 TCP CONNECT，收到 UDP ASSOCIATE 会回 `0x07`（命令不支持） |

要在原生引擎上补 UDP，需要实现 SOCKS5 UDP ASSOCIATE 的中继 socket
以及 Shadowsocks 的 UDP 包格式（`[salt][加密地址头][加密负载]`，每包独立加解密）。

## 实际意义

UDP 打通之后，这些才可能工作：

- **QUIC / HTTP3** —— 现代网站越来越多走 QUIC
- **DNS over UDP** —— 域名解析不再非得走 TCP
- **Hysteria2 / TUIC** —— 本身就是 QUIC 协议
- 游戏、语音等实时流量

> 注意：本地代理模式下，只有显式把流量指向 127.0.0.1:1080 的 App 才会经过我们，
> 所以"UDP 全放行"的效果要等 NetworkExtension 全局代理才能完全体现。
