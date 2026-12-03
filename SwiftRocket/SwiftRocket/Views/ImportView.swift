import SwiftUI

struct ImportView: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var errorMessage: String?
    @State private var preview: NodeLink?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: text) { _, newValue in
                            preview = nil
                            errorMessage = nil
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            do {
                                preview = try NodeLinkParser.parse(trimmed)
                            } catch {
                                errorMessage = "\(error)"
                            }
                        }
                } header: {
                    Text("粘贴分享链接")
                } footer: {
                    Text("支持 ss:// · trojan:// · vless://")
                }

                if let preview {
                    Section {
                        LabeledContent("协议", value: preview.protocolType.displayName)
                        LabeledContent("服务器", value: "\(preview.host):\(preview.port)")
                        LabeledContent("名称", value: preview.name ?? "（无）")
                        if case .shadowsocks(_, let method) = preview.protocolType {
                            LabeledContent("加密", value: method.rawValue)
                        }
                    } header: {
                        Text("预览")
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }

                Section {
                    Button("导入") { importLink() }
                        .disabled(preview == nil)
                }
            }
            .navigationTitle("导入节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func importLink() {
        guard let preview else { return }
        let profile = ServerProfile(link: preview)
        store.add(profile)
        store.selectedID = profile.id
        dismiss()
    }
}
