import Foundation

/// 扩展进程读取配置的唯一入口。
///
/// 扩展不直接理解节点模型 —— 主 App 会在启动隧道前把**完整的 sing-box 配置**
/// （含 tun 入站与节点出站）写进 App Group 容器，扩展原样读取即可。
/// 这样扩展不依赖 ServerProfile 等模型，两边的耦合降到最低。
enum TunnelConfig {

    /// 必须与主 App 的 entitlement 保持一致。
    static let appGroupIdentifier = "group.com.chuzu.swiftrocket"

    /// App Group 里约定的文件名。
    static let configurationFileName = "tunnel-config.json"

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    static var containerPath: String {
        containerURL?.path ?? NSTemporaryDirectory()
    }

    static var workingPath: String {
        let url = containerURL?.appendingPathComponent("singbox", isDirectory: true)
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("singbox")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    static var tempPath: String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("singbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    static var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    /// 读取主 App 预先生成的配置。
    static func makeConfiguration() -> String? {
        guard let url = containerURL?.appendingPathComponent(configurationFileName),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty
        else {
            return nil
        }
        return text
    }
}
