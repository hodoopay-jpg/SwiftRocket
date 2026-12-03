import Foundation
import NetworkExtension
import SingBox

/// Network Extension 的 Tunnel Provider。
///
/// 工作流程：
///   1. 从 App Group 读取节点配置，拼成含 `tun` 入站的 sing-box 配置
///   2. 调 `BridgeSetupExtension` 初始化内核路径
///   3. 调 `BridgeStartTunnel`，内核会在需要时回调 `openTun`
///   4. `openTun` 里把 tun 参数转成 `NEPacketTunnelNetworkSettings` 并应用
///   5. 应用完成后取 utun 文件描述符交给内核
final class PacketTunnelProvider: NEPacketTunnelProvider {

    private enum TunnelError: LocalizedError {
        case noConfiguration
        case settingsTimeout
        case startFailed(String)

        var errorDescription: String? {
            switch self {
            case .noConfiguration: return "没有可用的节点配置"
            case .settingsTimeout: return "应用网络设置超时"
            case .startFailed(let message): return "内核启动失败：\(message)"
            }
        }
    }

    private var isStarted = false

    // MARK: - NEPacketTunnelProvider

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let configJSON = TunnelConfig.makeConfiguration() else {
            completionHandler(TunnelError.noConfiguration)
            return
        }

        BridgeSetupExtension(
            TunnelConfig.containerPath,
            TunnelConfig.workingPath,
            TunnelConfig.tempPath,
            TunnelConfig.appVersion
        )

        var startError: NSError?
        let started = BridgeStartTunnel(configJSON, self, &startError)

        guard started else {
            completionHandler(TunnelError.startFailed(startError?.localizedDescription ?? "unknown"))
            return
        }

        isStarted = true
        completionHandler(nil)
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        BridgeStopTunnel()
        isStarted = false
        completionHandler()
    }
}

// MARK: - BridgeTunBridge

extension PacketTunnelProvider: BridgeTunBridgeProtocol {

    /// 由 Go 侧在建立 tun 时同步回调。
    ///
    /// 这里必须阻塞等待 `setTunnelNetworkSettings` 完成 —— Go 侧要拿到可用的
    /// 文件描述符才能继续。回调发生在后台线程，阻塞是安全的。
    func openTun(
        _ optionsJSON: String?,
        ret0_: UnsafeMutablePointer<Int32>?,
        error: NSErrorPointer
    ) -> Bool {
        guard let optionsJSON,
              let data = optionsJSON.data(using: .utf8),
              let options = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            error?.pointee = NSError(domain: "SwiftRocket", code: 1,
                                     userInfo: [NSLocalizedDescriptionKey: "tun 参数解析失败"])
            return false
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")

        if let mtu = options["mtu"] as? Int, mtu > 0 {
            settings.mtu = NSNumber(value: mtu)
        }

        if let ipv4 = Self.makeIPv4Settings(options) {
            settings.ipv4Settings = ipv4
        }
        if let ipv6 = Self.makeIPv6Settings(options) {
            settings.ipv6Settings = ipv6
        }
        if let dns = options["dns_servers"] as? [String], !dns.isEmpty {
            settings.dnsSettings = NEDNSSettings(servers: dns)
        }

        // setTunnelNetworkSettings 是异步的，但 Go 侧要求同步返回。
        let semaphore = DispatchSemaphore(value: 0)
        var applyError: Error?

        setTunnelNetworkSettings(settings) { error in
            applyError = error
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + 10) == .timedOut {
            error?.pointee = NSError(domain: "SwiftRocket", code: 2,
                                     userInfo: [NSLocalizedDescriptionKey: "setTunnelNetworkSettings 超时"])
            return false
        }

        if let applyError {
            error?.pointee = applyError as NSError
            return false
        }

        // 设置生效后，系统已经创建 utun，扫描 fd 交给内核。
        let descriptor = BridgeGetTunFileDescriptor()
        guard descriptor >= 0 else {
            error?.pointee = NSError(domain: "SwiftRocket", code: 3,
                                     userInfo: [NSLocalizedDescriptionKey: "找不到 utun 文件描述符"])
            return false
        }

        ret0_?.pointee = descriptor
        return true
    }

    func serviceStatus(_ status: Int32, message: String?) {
        // 目前只记录；后续可通过 App Group 把状态回传给主 App。
        NSLog("[SwiftRocket] service status \(status) \(message ?? "")")
    }

    // MARK: - Settings builders

    private static func makeIPv4Settings(_ options: [String: Any]) -> NEIPv4Settings? {
        guard let prefixes = options["inet4_address"] as? [[String: Any]], !prefixes.isEmpty else {
            return nil
        }

        var addresses: [String] = []
        var masks: [String] = []
        for prefix in prefixes {
            guard let address = prefix["address"] as? String,
                  let bits = prefix["prefix"] as? Int
            else { continue }
            addresses.append(address)
            masks.append(Self.mask(forPrefix: bits, family: 32))
        }
        guard !addresses.isEmpty else { return nil }

        let settings = NEIPv4Settings(addresses: addresses, subnetMasks: masks)
        settings.includedRoutes = Self.routes(options["inet4_route_range"], family: 32) ?? [NEIPv4Route.default()]
        if let excluded = Self.routes(options["inet4_route_address"], family: 32) {
            settings.excludedRoutes = excluded
        }
        return settings
    }

    private static func makeIPv6Settings(_ options: [String: Any]) -> NEIPv6Settings? {
        guard let prefixes = options["inet6_address"] as? [[String: Any]], !prefixes.isEmpty else {
            return nil
        }

        var addresses: [String] = []
        var lengths: [NSNumber] = []
        for prefix in prefixes {
            guard let address = prefix["address"] as? String,
                  let bits = prefix["prefix"] as? Int
            else { continue }
            addresses.append(address)
            lengths.append(NSNumber(value: bits))
        }
        guard !addresses.isEmpty else { return nil }

        let settings = NEIPv6Settings(addresses: addresses, networkPrefixLengths: lengths)
        if let routes = Self.routes6(options["inet6_route_range"]) {
            settings.includedRoutes = routes
        }
        return settings
    }

    private static func routes(_ raw: Any?, family: Int32) -> [NEIPv4Route]? {
        guard let prefixes = raw as? [[String: Any]], !prefixes.isEmpty else { return nil }
        var routes: [NEIPv4Route] = []
        for prefix in prefixes {
            guard let address = prefix["address"] as? String,
                  let bits = prefix["prefix"] as? Int,
                  let mask = Optional(Self.mask(forPrefix: bits, family: family))
            else { continue }
            routes.append(NEIPv4Route(destinationAddress: address, subnetMask: mask))
        }
        return routes.isEmpty ? nil : routes
    }

    private static func routes6(_ raw: Any?) -> [NEIPv6Route]? {
        guard let prefixes = raw as? [[String: Any]], !prefixes.isEmpty else { return nil }
        var routes: [NEIPv6Route] = []
        for prefix in prefixes {
            guard let address = prefix["address"] as? String,
                  let bits = prefix["prefix"] as? Int
            else { continue }
            routes.append(NEIPv6Route(destinationAddress: address, networkPrefixLength: NSNumber(value: bits)))
        }
        return routes.isEmpty ? nil : routes
    }

    /// 192.168.1.0/24 → "255.255.255.0"
    private static func mask(forPrefix bits: Int, family: Int32) -> String {
        guard family == 32 else { return "32" }
        guard bits > 0, bits <= 32 else { return "255.255.255.255" }
        let value: UInt32 = bits == 32 ? .max : (~UInt32(0) << (32 - bits))
        return [
            String((value >> 24) & 0xFF),
            String((value >> 16) & 0xFF),
            String((value >> 8) & 0xFF),
            String(value & 0xFF),
        ].joined(separator: ".")
    }
}
