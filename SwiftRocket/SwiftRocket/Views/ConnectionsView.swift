import SwiftUI

/// Live connection table, fed by sing-box's Clash API.
struct ConnectionsView: View {
    @EnvironmentObject private var proxy: ProxyManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if proxy.connections.isEmpty {
                    ContentUnavailableView(
                        "没有活动连接",
                        systemImage: "link.badge.plus",
                        description: Text("有流量经过代理时，这里会显示实时连接。")
                    )
                } else {
                    List(proxy.connections) { connection in
                        row(connection)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("连接详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func row(_ connection: ClashConnection) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(connection.host)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(connection.network)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }

            Text(connection.destination)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Label(Format.bytes(connection.upload), systemImage: "arrow.up")
                Label(Format.bytes(connection.download), systemImage: "arrow.down")
                if let started = connection.started {
                    Label(Self.elapsed(since: started), systemImage: "clock")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }

    private static func elapsed(since date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h"
    }
}
