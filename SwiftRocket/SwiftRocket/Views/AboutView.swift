import SwiftUI

/// About / diagnostics screen. Every TestFlight build must be identifiable, so the
/// version and build number are front and centre — otherwise testers cannot tell
/// which build they are running.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(short) (\(build))"
    }

    private var engineStatus: String {
        guard SingBoxEngine.isAvailable else { return "未集成（MIT 构建）" }
        // The embedded core reports "unknown" unless a version was stamped in at build time.
        let version = SingBoxEngine.version
        return version.contains("unknown") ? "已集成" : "已集成（\(version)）"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("版本", value: version)
                    LabeledContent("sing-box 内核", value: engineStatus)
                    LabeledContent("原生引擎", value: "已内置")
                } header: {
                    Text("当前构建")
                }

                Section {
                    Text("""
                    这是 App 内置的本地代理，在 127.0.0.1 上同时提供 SOCKS5 与 HTTP。
                    iOS 系统设置只支持 HTTP 代理，需要在 Wi-Fi 设置里手动填写。
                    端口被占用时会自动顺延。
                    """)
                    .font(.footnote)
                } header: {
                    Text("工作方式")
                }

                Section {
                    row("协议", "Shadowsocks / Trojan / VLESS" + (SingBoxEngine.isAvailable ? " / VMess / Hysteria2" : ""))
                    row("传输", "TCP / WebSocket / gRPC" + (SingBoxEngine.isAvailable ? " / QUIC" : ""))
                    row("订阅", "Clash YAML / base64 / 纯文本")
                    row("分流", SingBoxEngine.isAvailable ? "全局 / 绕过大陆 / 智能规则集" : "仅全局")
                } header: {
                    Text("能力")
                }

                Section {
                    Link("项目源码", destination: URL(string: "https://github.com/hodoopay-jpg/SwiftRocket")!)
                    Text("本项目的协议实现为独立编写，采用 MIT 许可证。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if SingBoxEngine.isAvailable {
                        Text("可选内核 sing-box 采用 GPL-3.0，链接它的构建需整体遵循 GPL-3.0，不可上架 App Store。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("许可")
                }
            }
            .navigationTitle("关于")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.footnote)
        }
        .padding(.vertical, 2)
    }
}
