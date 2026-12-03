# 用 Xcode 装到真机（免费 Apple ID）

> 你当前的实际情况：Xcode 里**没登录任何 Apple ID**、**没有连真机**、**0 个签名证书**。
> 按下面 5 步走，全程不花钱。

---

## 第 1 步：Xcode 登录 Apple ID

```
Xcode → Settings…（⌘,）→ Accounts → 左下角 "+" → Apple ID → Continue
```

登录你的 Apple ID（会要手机双因素验证）。

登录成功后，左侧会出现你的账号，右侧能看到 **Personal Team**。

> 没有 Apple ID？免费注册一个就行，不用买开发者计划。

---

## 第 2 步：连接 iPhone

1. 数据线插到 Mac
2. iPhone 弹「要信任此电脑吗」→ **信任**，输入锁屏密码
3. iPhone 打开开发者模式：
   ```
   设置 → 隐私与安全性 → 开发者模式 → 打开
   ```
   打开后手机会**重启**，重启后再确认一次

> 为什么必须先连真机：免费账号**不能** Archive 出 ipa，只能直接 Run 到已连接的设备。

---

## 第 3 步：配置签名

```bash
open SwiftRocket.xcodeproj
```

1. 左侧文件树最顶端选 **SwiftRocket**（蓝色工程图标）
2. 中间栏选 **TARGETS → SwiftRocket**
3. 顶部标签切到 **Signing & Capabilities**
4. 勾选 **☑ Automatically manage signing**
5. **Team** 下拉选 `你的名字 (Personal Team)`
6. **Bundle Identifier** 我已经设成 `com.chuzu.swiftrocket`
   —— 如果提示已被占用，改成 `com.chuzu.swiftrocket2` 之类更独特的

---

## 第 4 步：选设备 → 运行

- 顶部工具栏的设备选择器，选中你的 iPhone（在 "iOS Device" 分组下）
- 按 **⌘R**

首次编译约 30–60 秒。成功后手机上会出现 SwiftRocket 图标。

---

## 第 5 步：信任开发者

第一次点开 App 会提示「未受信任的开发者」：

```
设置 → 通用 → VPN与设备管理 → 开发者 App → 你的 Apple ID → 信任
```

然后再点开 App。

---

## 常见报错对照

| 报错 | 原因 | 解决 |
|---|---|---|
| `Failed to register bundle identifier` | Bundle ID 被别人占了 | 改成一个更独特的 ID |
| `No signing certificate found` | 没登录 Apple ID 或没选 Team | 回第 1、3 步 |
| `Device not available` | 手机没解锁 / 没信任电脑 | 解锁手机重新插 |
| `Unable to launch ... not trusted` | 没信任开发者证书 | 第 5 步 |
| `The request timed out` | 网络问题，连不上 Apple 服务器 | 换网络重试 |

---

## 关于 7 天过期

免费账号签的 App **7 天后打不开**（点开闪退或提示不可用）。

**续期方法**：保持工程不变，手机连上电脑，再按一次 **⌘R** 即可，不用重装。

想省事可以用 **AltStore**：装一次 AltServer，之后手机连同一 Wi-Fi 会自动续签。

---

## 重要：装上了能干什么

必须再强调一次，免得你白折腾：

| 能力 | 状态 |
|---|---|
| 界面、节点管理、链接导入 | ✅ 正常 |
| 在 `127.0.0.1:1080` 起 SOCKS5 服务 | ✅ 正常 |
| **让其他 App 走这个代理** | ❌ **不行** |
| 系统级 VPN 开关 | ❌ 不行 |

原因：iOS 的 Wi-Fi 代理设置只支持 **HTTP 代理**，没有 SOCKS5 选项。没有 NetworkExtension，就没有 VPN 开关。

所以现在的版本装到真机上，**是个能跑但没法被使用的演示品**。

要让真机真正能用，需要我加 **HTTP 代理**入口（免费，今天就能做）；
或者上 $99 账号做 NetworkExtension（真全局）。
