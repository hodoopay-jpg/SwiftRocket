# NetworkExtension 集成

目标：让用户在 App 里点一下开关就能全局代理，不用再手动配 127.0.0.1。

## 已完成（代码层面）

| 层 | 文件 | 状态 |
|---|---|---|
| Go 桥接 | `tools/bridge/tunnel.go` | ✅ 编译并已打包进 XCFramework |
| 扩展实现 | `SwiftRocket/Tunnel/PacketTunnelProvider.swift` | ✅ 已写 |
| 扩展配置读取 | `SwiftRocket/Tunnel/TunnelConfig.swift` | ✅ 已写 |
| 扩展 Info.plist | `SwiftRocket/Tunnel/Info.plist` | ✅ 已写 |
| 扩展 entitlements | `SwiftRocket/Tunnel/PacketTunnel.entitlements` | ✅ 已写 |
| App entitlements | `SwiftRocket/SwiftRocket/App.entitlements` | ✅ 已写 |
| 主 App 侧隧道管理 | — | ❌ 待写（需要 target 存在后才能编译） |

### 桥接层暴露的接口

```objc
int32_t BridgeGetTunFileDescriptor(void);
BOOL BridgeSetupExtension(NSString *basePath, NSString *workingPath,
                          NSString *tempPath, NSString *appVersion, NSError **error);
BOOL BridgeStartTunnel(NSString *configJSON, id<BridgeTunBridge> bridge, NSError **error);
void BridgeStopTunnel(void);

@protocol BridgeTunBridge <NSObject>
- (BOOL)openTun:(NSString *)optionsJSON ret0:(int32_t *)ret0 error:(NSError **)error;
- (void)serviceStatus:(int32_t)status message:(NSString *)message;
@end
```

**设计要点**：libbox 的 `PlatformInterface` 有 25 个方法、`CommandServerHandler` 有 7 个，
全部在 Go 侧 stub 掉了，Swift 只实现 2 个。TUN 参数以 JSON 传给 Swift，
Swift 转成 `NEPacketTunnelNetworkSettings` 应用后返回 utun 的 fd。

---

## 待你在 Xcode 里完成（约 10 分钟）

扩展 target 必须由 Xcode 创建 —— 手改 `project.pbxproj` 加 appex target 极易把工程写坏。

### 1. 新建 Tunnel Target

```
Xcode → File → New → Target…
→ 选 Network Extension
→ Packet Tunnel Provider
→ Product Name: PacketTunnel
→ Language: Swift
→ 勾选 "Embed in Application": SwiftRocket
```

Bundle Identifier 建议 `com.chuzu.swiftrocket.tunnel`。

### 2. 替换生成的源码

Xcode 会生成一个 `PacketTunnelProvider.swift`，**删掉它**，然后把 `SwiftRocket/Tunnel/` 下这两个文件加入该 target：

- `PacketTunnelProvider.swift`
- `TunnelConfig.swift`

### 3. 配置 Info.plist

把扩展 target 的 Info.plist 指向 `SwiftRocket/Tunnel/Info.plist`
（Build Settings → `INFOPLIST_FILE`）。

关键是这段：

```xml
<key>NSExtension</key>
<dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.networking.networkextension.packet-tunnel</string>
    <key>NSExtensionPrincipalClass</key>
    <string>$(PRODUCT_MODULE_NAME).PacketTunnelProvider</string>
</dict>
```

### 4. 开通能力（两个 target 都要）

| Target | Signing & Capabilities 里添加 |
|---|---|
| **SwiftRocket**（主 App） | App Groups → `group.com.chuzu.swiftrocket` |
| **PacketTunnel**（扩展） | App Groups → 同上<br>Network Extensions → 勾 **Packet Tunnel** |

> Xcode 会自动去开发者后台注册这些能力。若报错，先到
> [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list)
> 手动给两个 App ID 勾选对应能力。

### 5. 让扩展链接 sing-box 框架

1. 把 `SwiftRocket/Frameworks/SingBox.xcframework` 拖进 **PacketTunnel** target
2. 在 PacketTunnel 的 Build Settings → `Other Linker Flags` 加上：
   ```
   -ObjC
   -lresolv
   ```
3. `$(inherited)` 保留

### 6. entitlements 指向

| Target | Code Signing Entitlements |
|---|---|
| SwiftRocket | `SwiftRocket/App.entitlements` |
| PacketTunnel | `Tunnel/PacketTunnel.entitlements` |

### 7. 部署版本

两个 target 的 `IPHONEOS_DEPLOYMENT_TARGET` 都设为 17.0。

---

## 还剩的代码（我来写）

扩展跑起来之前，主 App 还需要：

1. **`TunnelManager`** —— 用 `NETunnelProviderManager` 保存/启动/停止隧道
2. **配置写入** —— 启动前把完整的 sing-box 配置（含 tun 入站）写到 App Group 的
   `tunnel-config.json`
3. **UI** —— 主界面开关切换成"全局模式"，与现有的"本地代理模式"并存

这些要等 target 建好、扩展能编译后再写，否则无法验证。

### 将要写入的 tun 配置形态

```json
{
  "log": { "level": "warn" },
  "inbounds": [{
    "type": "tun",
    "tag": "tun-in",
    "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
    "mtu": 9000,
    "auto_route": true,
    "strict_route": false,
    "stack": "gvisor"
  }],
  "outbounds": [ …节点…, { "type": "direct", "tag": "direct" } ],
  "route": { "final": "proxy" }
}
```

---

## 验证方法

真机上：

1. App 里开启全局代理
2. 系统顶栏出现 VPN 图标
3. Safari 访问 <https://ip111.cn> —— 出口 IP 应变成节点所在地
4. 关闭开关后 IP 恢复

如果第 2 步没出现图标 → 看 Xcode 控制台里扩展的日志；
如果图标出现但无法上网 → 问题在 `openTun` 的 settings 或路由配置，把日志贴给我。

---

## 已知限制

| 项 | 说明 |
|---|---|
| 内存限制 | NE 扩展约 50 MB，sing-box 已内置 OOM 处理 |
| 中国区 App Store | 仍不允许 VPN 类应用，需非中国区账号 |
| 许可证 | 链接 sing-box（GPL-3.0）后不可上 App Store，见 NOTICE |
| 无法本地验证 | 模拟器不支持 NE，必须真机 + 付费账号签名 |
