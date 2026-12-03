import SwiftUI

/// Manages saved subscriptions and imports their nodes.
struct SubscriptionView: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var nameText = ""
    @State private var isLoading = false
    @State private var refreshing: Set<UUID> = []
    @State private var errorMessage: String?
    @State private var nodes: [ImportedNode] = []
    @State private var engine: ServerProfile.Engine = .singBox

    var body: some View {
        NavigationStack {
            Form {
                if !store.subscriptions.isEmpty {
                    savedSection
                }

                Section {
                    TextField("https://example.com/subscribe?token=…", text: $urlText, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .lineLimit(1...3)
                        .font(.system(.footnote, design: .monospaced))

                    TextField("名称（可留空）", text: $nameText)

                    Button {
                        Task { await load() }
                    } label: {
                        HStack {
                            if isLoading {
                                ProgressView().scaleEffect(0.8)
                                Text("正在获取…")
                            } else {
                                Label("获取订阅", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                    .disabled(isLoading || urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("添加订阅")
                } footer: {
                    Text("支持 Clash YAML、base64 与纯文本。保存后可以随时刷新，节点会整体替换而不是重复叠加。")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }

                if !nodes.isEmpty {
                    previewSection
                }
            }
            .navigationTitle("订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - Saved subscriptions

    private var savedSection: some View {
        Section {
            ForEach(store.subscriptions) { record in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.name)
                            .font(.subheadline.weight(.medium))
                        Text("\(store.nodeCount(for: record.id)) 个节点 · \(Self.relative(record.lastUpdated))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if refreshing.contains(record.id) {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Button("更新") { Task { await refresh(record) } }
                            .buttonStyle(.bordered)
                            .font(.caption)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) {
                        store.deleteSubscription(record)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }

            Button {
                Task { await refreshAll() }
            } label: {
                Label("全部更新", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!refreshing.isEmpty)
        } header: {
            Text("已保存的订阅")
        } footer: {
            Text("删除订阅会同时移除它导入的节点。")
        }
    }

    // MARK: - Preview

    private var previewSection: some View {
        Group {
            Section {
                ForEach(Array(nodes.prefix(5).enumerated()), id: \.offset) { index, node in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.name.isEmpty ? "节点 \(index + 1)" : node.name)
                            .font(.subheadline)
                        Text("\(node.displayProtocol) · \(node.host):\(node.port)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if nodes.count > 5 {
                    Text("…以及另外 \(nodes.count - 5) 个节点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("预览（共 \(nodes.count) 个）")
            }

            Section {
                Picker("引擎", selection: $engine) {
                    ForEach(ServerProfile.Engine.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("导入到")
            } footer: {
                Text(engine.detail)
            }

            Section {
                Button("保存并导入 \(nodes.count) 个节点") { save() }
            }
        }
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        errorMessage = nil
        nodes = []
        defer { isLoading = false }

        do {
            let payload = try await SubscriptionService.fetchPayload(from: urlText)
            nodes = payload.nodes
            store.mergeRules(payload.rules)
        } catch {
            errorMessage = "\(error)"
        }
    }

    private func save() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = nameText.trimmingCharacters(in: .whitespaces)
        let resolved = name.isEmpty ? (URL(string: trimmed)?.host ?? "订阅") : name

        store.applySubscription(
            id: UUID(),
            name: resolved,
            url: trimmed,
            engine: engine,
            nodes: nodes
        )
        dismiss()
    }

    private func refresh(_ record: SubscriptionRecord) async {
        refreshing.insert(record.id)
        defer { refreshing.remove(record.id) }

        do {
            let payload = try await SubscriptionService.fetchPayload(from: record.url)
            store.mergeRules(payload.rules)
            let fetched = payload.nodes
            let selectedEngine = ServerProfile.Engine(rawValue: record.engine) ?? .singBox
            store.applySubscription(
                id: record.id,
                name: record.name,
                url: record.url,
                engine: selectedEngine,
                nodes: fetched
            )
        } catch {
            errorMessage = "\(record.name) 更新失败：\(error)"
        }
    }

    private func refreshAll() async {
        for record in store.subscriptions {
            await refresh(record)
        }
    }

    private static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
