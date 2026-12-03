# 通过 TestFlight 分发

## 前置条件

| 项 | 要求 |
|---|---|
| 开发者账号 | 付费 Apple Developer Program（TestFlight 必需） |
| 区域 | **中国区 App Store 禁止 VPN 类应用**，建议用非中国区账号 |
| 协议授权 | 见下方"许可证选择"，决定能否上架 |

## 一、先决定许可证（这一步不能跳）

本项目有两种构建形态：

| | 含 sing-box 内核 | 不含 sing-box |
|---|---|---|
| 切换命令 | `./scripts/toggle-engine.sh on` | `./scripts/toggle-engine.sh off` |
| 协议 | 全部（含 VMess / Hysteria2） | Shadowsocks / Trojan / VLESS |
| 许可证 | **GPL-3.0** | **MIT** |
| 上架 App Store / TestFlight | ❌ 条款冲突（VLC 先例） | ✅ 合规 |

**要上 TestFlight，必须用 `off`。**

```bash
./scripts/toggle-engine.sh off
```

切完后工程不再引用 `Frameworks/SingBox.xcframework`，App 内自动隐藏 sing-box 相关选项。

## 二、配置签名

```bash
open SwiftRocket/SwiftRocket.xcodeproj
```

1. 选中 **SwiftRocket** target → Signing & Capabilities
2. Team 选你的付费团队
3. Bundle Identifier 改成你自己的（例如 `com.yourcompany.swiftrocket`）
4. 确认 Version / Build 号

## 三、Archive 并上传

```
Xcode → 顶部设备选 "Any iOS Device (arm64)"
Product → Archive
等待完成后 Organizer 弹出 → Distribute App
→ App Store Connect → Upload
```

上传完成后，到 [App Store Connect](https://appstoreconnect.apple.com) → TestFlight 查看构建。

## 四、添加测试用户

| 类型 | 人数上限 | 是否需要审核 |
|---|---|---|
| **内部测试**（团队成员） | 100 | ❌ 不需要 |
| **外部测试**（邀请链接） | 10000 | ✅ 需要 TestFlight 审核 |

对外分发建议先用外部测试的邀请链接：TestFlight → 外部测试 → 创建群组 → 添加构建 → 提交审核。

> 注意：即使只做 TestFlight，App 描述里也不要出现"翻墙""突破封锁"等表述，
> 否则容易被拒。用"网络调试工具""代理客户端配置工具"这类中性描述。

## 五、审核要点

| 关卡 | 说明 |
|---|---|
| **NetworkExtension 授权** | 若用 NE，需在 App ID 勾选 & 说明用途 |
| **加密出口合规** | 上传时会问是否使用加密，需声明 |
| **VPN 类说明** | 需要说明 App 使用 NEVPNManager，且不收集用户数据 |

## 六、每次发版的检查清单

- [ ] `./scripts/toggle-engine.sh off`（许可证干净）
- [ ] 递增 Build 号（CFBundleVersion）
- [ ] 真机跑一遍：启动、连接、断开、切换节点
- [ ] 「关于」页确认版本号正确
- [ ] Archive → Upload → TestFlight

## 关于全局代理

当前构建仍是**本地代理**：用户需要在 Wi-Fi 设置里手动填 `127.0.0.1:1080`。

要让用户"装完就能用"，需要 NetworkExtension（Packet Tunnel），
详见项目文档中的 NE 规划。
