import SwiftUI

struct ServerEditView: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ServerProfile
    @State private var portText: String
    @State private var validationError: String?

    init(profile: ServerProfile) {
        _draft = State(initialValue: profile)
        _portText = State(initialValue: profile.port == 0 ? "" : String(profile.port))
    }

    private var isNew: Bool {
        !store.profiles.contains { $0.id == draft.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                if draft.isRawNode {
                    Section {
                        LabeledContent("协议", value: draft.protocolLabel.isEmpty ? "订阅节点" : draft.protocolLabel)
                        Text(draft.rawOutboundJSON ?? "")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("订阅节点（只读）")
                    } footer: {
                        Text("该节点由订阅导入，参数不可编辑，固定使用 sing-box 引擎。")
                    }
                } else {
                Section {
                        Picker("协议", selection: $draft.kind) {
                            ForEach(ServerProfile.Kind.allCases) { kind in
                                Text(kind.shortName).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    Section {
                        Picker("引擎", selection: $draft.engine) {
                            ForEach(ServerProfile.Engine.allCases) { engine in
                                Text(engine.displayName).tag(engine)
                            }
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("引擎")
                    } footer: {
                        Text(draft.engine.detail)
                    }

                    if draft.engine == .singBox {
                        Section {
                            Picker("分流", selection: $draft.routing) {
                                ForEach(RoutingMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                        } header: {
                            Text("分流规则")
                        } footer: {
                            Text(draft.routing.detail)
                        }
                    }
                }

                Section {
                    TextField("名称（可留空）", text: $draft.name)
                } header: {
                    Text("名称")
                }

                Section {
                    TextField("服务器地址", text: $draft.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    HStack {
                        Text("端口")
                        Spacer()
                        TextField(draft.kind.usesTLS ? "443" : "8388", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 110)
                    }
                } header: {
                    Text("服务器")
                }

                if !draft.isRawNode { credentialSection }

                if let validationError {
                    Section {
                        Text(validationError).foregroundStyle(.red).font(.footnote)
                    }
                }

                Section {
                    Button(isNew ? "添加节点" : "保存修改") { save() }
                        .disabled(!isFormValid)
                }
            }
            .navigationTitle(isNew ? "添加节点" : "编辑节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var credentialSection: some View {
        switch draft.kind {
        case .shadowsocks:
            Section {
                Picker("加密方式", selection: $draft.method) {
                    ForEach(CipherMethod.allCases, id: \.rawValue) { method in
                        Text(method.rawValue).tag(method.rawValue)
                    }
                }
                SecureField("密码", text: $draft.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("加密")
            }

        case .trojan:
            Section {
                SecureField("密码", text: $draft.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("SNI（留空则用服务器地址）", text: $draft.sni)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("跳过证书校验", isOn: $draft.allowInsecure)
            } header: {
                Text("认证")
            } footer: {
                Text("Trojan 使用标准 TLS 伪装。跳过证书校验会降低安全性，仅建议在自签证书时使用。")
            }

        case .vless:
            Section {
                TextField("UUID", text: $draft.uuid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                TextField("SNI（留空则用服务器地址）", text: $draft.sni)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("跳过证书校验", isOn: $draft.allowInsecure)
            } header: {
                Text("认证")
            } footer: {
                Text("当前仅支持 VLESS over TCP + TLS，不支持 REALITY / XTLS / WebSocket。")
            }

        case .vmess:
            Section {
                TextField("UUID", text: $draft.uuid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))

                HStack {
                    Text("Alter ID")
                    Spacer()
                    TextField("0", value: $draft.alterId, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                }

                Picker("加密", selection: $draft.cipher) {
                    Text("auto").tag("auto")
                    Text("aes-128-gcm").tag("aes-128-gcm")
                    Text("chacha20-poly1305").tag("chacha20-poly1305")
                    Text("none").tag("none")
                }
            } header: {
                Text("VMess")
            }

            Section {
                Picker("传输", selection: $draft.transport) {
                    Text("TCP").tag("tcp")
                    Text("WS").tag("ws")
                    Text("gRPC").tag("grpc")
                }
                .pickerStyle(.segmented)

                if draft.transport != "tcp" {
                    TextField(draft.transport == "grpc" ? "service name" : "路径，如 /ws", text: $draft.transportPath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if draft.transport == "ws" {
                    TextField("Host 请求头（可留空）", text: $draft.transportHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("传输层")
            }

            Section {
                Toggle("启用 TLS", isOn: $draft.tlsEnabled)
                if draft.tlsEnabled {
                    TextField("SNI（留空则用服务器地址）", text: $draft.sni)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("跳过证书校验", isOn: $draft.allowInsecure)
                }
            } header: {
                Text("TLS")
            }

        case .hysteria2:
            Section {
                SecureField("密码", text: $draft.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("认证")
            }

            Section {
                Picker("混淆", selection: $draft.obfsType) {
                    Text("无").tag("none")
                    Text("salamander").tag("salamander")
                }
                .pickerStyle(.segmented)

                if draft.obfsType == "salamander" {
                    SecureField("混淆密码", text: $draft.obfsPassword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("混淆")
            }

            Section {
                TextField("SNI（留空则用服务器地址）", text: $draft.sni)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("跳过证书校验", isOn: $draft.allowInsecure)
            } header: {
                Text("TLS")
            } footer: {
                Text("Hysteria2 基于 QUIC（UDP）。请确认服务器端口是 UDP 服务。")
            }
        }
    }

    private var isFormValid: Bool {
        guard !draft.host.trimmingCharacters(in: .whitespaces).isEmpty,
              let port = UInt16(portText), port > 0
        else { return false }
        if draft.isRawNode { return true }

        switch draft.kind {
        case .shadowsocks: return !draft.password.isEmpty
        case .trojan: return !draft.password.isEmpty
        case .vless: return !draft.uuid.isEmpty
        case .vmess: return !draft.uuid.isEmpty
        case .hysteria2: return !draft.password.isEmpty
        }
    }

    private func save() {
        guard let port = UInt16(portText), port > 0 else {
            validationError = "端口必须是 1–65535 之间的数字"
            return
        }
        var profile = draft
        profile.port = port
        profile.host = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)

        guard profile.proxyProtocol != nil else {
            validationError = "配置不完整"
            return
        }

        if isNew {
            store.add(profile)
            store.selectedID = profile.id
        } else {
            store.update(profile)
        }
        dismiss()
    }
}
