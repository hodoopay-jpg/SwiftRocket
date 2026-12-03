import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var store: ProfileStore
    @EnvironmentObject private var proxy: ProxyManager
    @EnvironmentObject private var latency: LatencyStore

    @State private var showingImport = false
    @State private var showingSubscription = false
    @State private var showingGuide = false
    @State private var searchText = ""
    @State private var showingConnections = false
    @State private var showingAbout = false
    @AppStorage("nodeSortOrder") private var sortRaw = NodeSortOrder.manual.rawValue
    @State private var editingProfile: ServerProfile?
    @State private var copied = false

    private var isConnected: Bool { proxy.status.isRunning }

    var body: some View {
        NavigationStack {
            ZStack {
                background
                ScrollView {
                    VStack(spacing: 24) {
                        powerButton
                        statsRow
                        nodesSection
                        limitationNote
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("SwiftRocket")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索节点")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            showingImport = true
                        } label: {
                            Label("粘贴链接", systemImage: "link")
                        }
                        Button {
                            showingSubscription = true
                        } label: {
                            Label("订阅导入", systemImage: "arrow.down.circle")
                        }
                        Divider()
                        Button {
                            showingAbout = true
                        } label: {
                            Label("关于", systemImage: "info.circle")
                        }
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingProfile = ServerProfile(
                            name: "", host: "", port: 8388,
                            method: CipherMethod.aes256gcm.rawValue, password: ""
                        )
                    } label: {
                        Label("添加", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingImport) {
                ImportView()
            }
            .sheet(isPresented: $showingSubscription) {
                SubscriptionView()
            }
            .sheet(isPresented: $showingGuide) {
                SetupGuideView()
            }
            .sheet(isPresented: $showingConnections) {
                ConnectionsView()
            }
            .sheet(isPresented: $showingAbout) {
                AboutView()
            }
            .onReceive(NotificationCenter.default.publisher(for: .showSetupGuide)) { _ in
                showingGuide = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .showConnections)) { _ in
                showingConnections = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .showAbout)) { _ in
                showingAbout = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .showVMessEditor)) { _ in
                editingProfile = ServerProfile(
                    kind: .vmess,
                    name: "", host: "", port: 443,
                    password: "", uuid: "",
                    engine: .singBox
                )
            }
            .sheet(item: $editingProfile) { profile in
                ServerEditView(profile: profile)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var filteredProfiles: [ServerProfile] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.profiles }
        return store.profiles.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.host.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }

    private var sortedProfiles: [ServerProfile] {
        let base = filteredProfiles
        switch NodeSortOrder(rawValue: sortRaw) ?? .manual {
        case .manual:
            return base
        case .name:
            return base.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .latency:
            return base.sorted {
                let left = latency.latency(for: $0.id) ?? Int.max
                let right = latency.latency(for: $1.id) ?? Int.max
                if left == right {
                    return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
                }
                return left < right
            }
        }
    }

    private func latencyColor(_ ms: Int) -> Color {
        switch ms {
        case ..<300: return .green
        case ..<800: return .orange
        default: return .red
        }
    }

    // MARK: - Background

    private var background: some View {
        LinearGradient(
            colors: [
                Color(red: 0.05, green: 0.06, blue: 0.12),
                Color(red: 0.08, green: 0.09, blue: 0.19),
                Color(red: 0.04, green: 0.05, blue: 0.09),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    // MARK: - Power button

    private var powerButton: some View {
        VStack(spacing: 16) {
            Button {
                proxy.toggle(profile: store.selected, customRules: store.customRules)
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: isConnected
                                    ? [Color(red: 0.13, green: 0.77, blue: 0.47), Color(red: 0.02, green: 0.55, blue: 0.42)]
                                    : [Color.white.opacity(0.14), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 168, height: 168)
                        .overlay {
                            Circle().strokeBorder(.white.opacity(isConnected ? 0.35 : 0.12), lineWidth: 1)
                        }
                        .shadow(color: isConnected ? .green.opacity(0.45) : .clear, radius: 34)

                    VStack(spacing: 8) {
                        Image(systemName: isConnected ? "stop.fill" : "power")
                            .font(.system(size: 42, weight: .semibold))
                        Text(proxy.status.label)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .animation(.easeInOut(duration: 0.25), value: isConnected)

            statusDetail
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private var statusDetail: some View {
        switch proxy.status {
        case .stopped:
            if let profile = store.selected {
                Text("当前节点：\(profile.displayName) · \(profile.endpoint)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("还没有节点，点右上角 + 添加")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

        case .running(let port, let server):
            VStack(spacing: 6) {
                Button {
                    UIPasteboard.general.string = "127.0.0.1:\(port)"
                    withAnimation { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        withAnimation { copied = false }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        // String(port) instead of "\(port)": SwiftUI text interpolation
                        // would otherwise localize the number as "1,080".
                        Text(verbatim: "SOCKS5  127.0.0.1:" + String(port))
                            .font(.system(.footnote, design: .monospaced))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(copied ? .green : .white.opacity(0.85))
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    Text(server)
                    if let engine = proxy.activeEngine {
                        Text("·").foregroundStyle(.tertiary)
                        Text(engine.displayName)
                            .foregroundStyle(engine == .singBox ? .purple : .secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if let note = proxy.portNote {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text("保持 App 在前台，切到后台代理会暂停")
                    .font(.caption2)
                    .foregroundStyle(.orange.opacity(0.85))
            }

        case .starting:
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.8)
                Text("正在启动 sing-box 内核…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

        case .failed(let message):
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
    }

    // MARK: - Stats

    private var statsRow: some View {
        HStack(spacing: 12) {
            statCard(title: "上行", value: Format.bytes(proxy.stats.bytesUp), icon: "arrow.up.circle.fill", tint: .blue)
            statCard(title: "下行", value: Format.bytes(proxy.stats.bytesDown), icon: "arrow.down.circle.fill", tint: .green)
            statCard(
                title: "连接",
                value: "\(proxy.stats.activeConnections)",
                icon: "link.circle.fill",
                tint: .orange,
                action: proxy.status.isRunning ? { showingConnections = true } : nil
            )
        }
    }

    private func statCard(
        title: String,
        value: String,
        icon: String,
        tint: Color,
        action: (() -> Void)? = nil
    ) -> some View {
        let content = VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.07), lineWidth: 1)
        }

        return Group {
            if let action {
                Button(action: action) { content }.buttonStyle(.plain)
            } else {
                content
            }
        }
    }

    // MARK: - Nodes

    private var nodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("节点")
                    .font(.headline)
                Spacer()
                Menu {
                    Picker("排序", selection: $sortRaw) {
                        ForEach(NodeSortOrder.allCases) { order in
                            Label(order.displayName, systemImage: order.icon).tag(order.rawValue)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption)
                }

                Button {
                    latency.measure(store.profiles)
                } label: {
                    Label("测速", systemImage: "speedometer")
                        .font(.caption)
                }
                .disabled(store.profiles.isEmpty)

                Text(verbatim: String(store.profiles.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if store.profiles.isEmpty {
                Text("暂无节点")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(sortedProfiles) { profile in
                    nodeRow(profile)
                }
            }
        }
    }

    private func nodeRow(_ profile: ServerProfile) -> some View {
        let isSelected = store.selected?.id == profile.id
        return HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(isSelected ? Color.green.opacity(0.18) : Color.white.opacity(0.07))
                    .frame(width: 40, height: 40)
                Image(systemName: isSelected ? "checkmark" : "server.rack")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isSelected ? .green : .white.opacity(0.6))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(profile.displayName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(profile.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if let ms = latency.latency(for: profile.id) {
                Text(verbatim: "\(ms) ms")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(latencyColor(ms))
            } else if latency.inFlight.contains(profile.id) {
                ProgressView().scaleEffect(0.6)
            }

            Button {
                editingProfile = profile
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isSelected ? Color.white.opacity(0.10) : Color.white.opacity(0.05))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isSelected ? Color.green.opacity(0.35) : Color.white.opacity(0.07), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isConnected else { return }
            store.selectedID = profile.id
        }
        .contextMenu {
            Button {
                editingProfile = profile
            } label: {
                Label("编辑", systemImage: "slider.horizontal.3")
            }
            Button(role: .destructive) {
                store.delete(profile)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    // MARK: - Footnote


    /// The message under the node list explains what this build can and cannot do.
    /// The port actually in use, so the instructions never contradict the UI.
    private var currentPort: UInt16 {
        if case .running(let port, _) = proxy.status { return port }
        return proxy.listenPort
    }

    private var limitationText: String {
        let address = "127.0.0.1:" + String(currentPort)
        if proxy.activeEngine == .singBox {
            return """
            App 内置 sing-box 内核，在 \(address) 同时提供 SOCKS5 与 HTTP 代理。
            真机用法：设置 → Wi-Fi → 当前网络 → 配置代理 → 手动，填 \(address)。
            端口被占用时会自动顺延，以上面显示的为准。
            需保持 App 在前台；后台常驻与全局 VPN 需要 NetworkExtension 权限（付费账号）。
            """
        }
        return """
        当前为 App 内置的本地 SOCKS5 代理（\(address)），iOS 系统设置不支持 SOCKS5，需应用自行配置。
        切换到 sing-box 引擎可获得 HTTP 代理，从而被系统代理设置直接使用。
        """
    }

    private var limitationNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(limitationText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .onTapGesture { showingGuide = true }
    }
}

#Preview {
    RootView()
        .environmentObject(ProfileStore(fileName: "preview.json"))
        .environmentObject(ProxyManager())
}
