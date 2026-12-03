import Foundation

/// A saved proxy node.
struct ServerProfile: Identifiable, Codable, Equatable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case shadowsocks
        case trojan
        case vless
        case vmess
        case hysteria2

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .shadowsocks: return "Shadowsocks"
            case .trojan: return "Trojan"
            case .vless: return "VLESS"
            case .vmess: return "VMess"
            case .hysteria2: return "Hysteria2"
            }
        }

        /// Fits the segmented control on the edit screen.
        var shortName: String {
            switch self {
            case .shadowsocks: return "SS"
            case .trojan: return "Trojan"
            case .vless: return "VLESS"
            case .vmess: return "VMess"
            case .hysteria2: return "Hy2"
            }
        }

        var usesTLS: Bool { self != .shadowsocks }

        /// Only these can run on the hand-written Swift engine.
        var supportsNativeEngine: Bool {
            switch self {
            case .shadowsocks, .trojan, .vless: return true
            case .vmess, .hysteria2: return false
            }
        }
    }

    /// Which engine handles this node.
    enum Engine: String, Codable, CaseIterable, Identifiable {
        /// Our own Swift core: small, with live traffic counters.
        case native
        /// Embedded sing-box: every protocol, no counters exposed yet.
        case singBox = "singbox"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .native: return "原生引擎"
            case .singBox: return "sing-box"
            }
        }

        var detail: String {
            switch self {
            case .native: return "轻量，支持 Shadowsocks / Trojan / VLESS，有流量统计；不支持 UDP"
            case .singBox: return "全协议内核，支持规则分流、UDP 转发与实时统计"
            }
        }
    }

    var id: UUID
    var kind: Kind
    var name: String
    var host: String
    var port: UInt16
    /// Shadowsocks cipher name.
    var method: String
    /// Shadowsocks / Trojan password.
    var password: String
    /// VLESS user id.
    var uuid: String
    /// TLS server name (Trojan / VLESS); empty means "use host".
    var sni: String
    var allowInsecure: Bool
    /// Defaults to the native engine so existing nodes keep their traffic counters.
    var engine: Engine
    /// Only meaningful for the sing-box engine.
    var routing: RoutingMode
    /// Nodes imported from Clash YAML carry a ready-made sing-box outbound and
    /// cannot be edited field-by-field.
    var rawOutboundJSON: String?
    /// Display name of the protocol for raw nodes (e.g. "VMESS").
    var protocolLabel: String
    /// Set when the node came from a saved subscription, so refreshes can replace it.
    var subscriptionID: UUID?

    // MARK: Protocol-specific options (VMess / Hysteria2)

    /// VMess `alter_id`.
    var alterId: Int
    /// VMess encryption (`auto` / `aes-128-gcm` / `chacha20-poly1305` / `none`).
    var cipher: String
    /// VMess transport: `tcp` / `ws` / `grpc`.
    var transport: String
    /// WS path or gRPC service name.
    var transportPath: String
    /// WS `Host` header.
    var transportHost: String
    /// VMess TLS switch.
    var tlsEnabled: Bool
    /// Hysteria2 obfuscation: `none` / `salamander`.
    var obfsType: String
    /// Hysteria2 obfuscation password.
    var obfsPassword: String

    init(
        id: UUID = UUID(),
        kind: Kind = .shadowsocks,
        name: String,
        host: String,
        port: UInt16,
        method: String = CipherMethod.aes256gcm.rawValue,
        password: String = "",
        uuid: String = "",
        sni: String = "",
        allowInsecure: Bool = false,
        engine: Engine = .native,
        routing: RoutingMode = .global,
        rawOutboundJSON: String? = nil,
        protocolLabel: String = "",
        subscriptionID: UUID? = nil,
        alterId: Int = 0,
        cipher: String = "auto",
        transport: String = "tcp",
        transportPath: String = "",
        transportHost: String = "",
        tlsEnabled: Bool = true,
        obfsType: String = "none",
        obfsPassword: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.host = host
        self.port = port
        self.method = method
        self.password = password
        self.uuid = uuid
        self.sni = sni
        self.allowInsecure = allowInsecure
        self.engine = engine
        self.routing = routing
        self.rawOutboundJSON = rawOutboundJSON
        self.protocolLabel = protocolLabel
        self.subscriptionID = subscriptionID
        self.alterId = alterId
        self.cipher = cipher
        self.transport = transport
        self.transportPath = transportPath
        self.transportHost = transportHost
        self.tlsEnabled = tlsEnabled
        self.obfsType = obfsType
        self.obfsPassword = obfsPassword
    }

    // Tolerate profiles saved by an older build that lacked the new fields.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .shadowsocks
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(UInt16.self, forKey: .port)
        method = try container.decodeIfPresent(String.self, forKey: .method) ?? CipherMethod.aes256gcm.rawValue
        password = try container.decodeIfPresent(String.self, forKey: .password) ?? ""
        uuid = try container.decodeIfPresent(String.self, forKey: .uuid) ?? ""
        sni = try container.decodeIfPresent(String.self, forKey: .sni) ?? ""
        allowInsecure = try container.decodeIfPresent(Bool.self, forKey: .allowInsecure) ?? false
        engine = try container.decodeIfPresent(Engine.self, forKey: .engine) ?? .native
        routing = try container.decodeIfPresent(RoutingMode.self, forKey: .routing) ?? .global
        rawOutboundJSON = try container.decodeIfPresent(String.self, forKey: .rawOutboundJSON)
        protocolLabel = try container.decodeIfPresent(String.self, forKey: .protocolLabel) ?? ""
        subscriptionID = try container.decodeIfPresent(UUID.self, forKey: .subscriptionID)
        alterId = try container.decodeIfPresent(Int.self, forKey: .alterId) ?? 0
        cipher = try container.decodeIfPresent(String.self, forKey: .cipher) ?? "auto"
        transport = try container.decodeIfPresent(String.self, forKey: .transport) ?? "tcp"
        transportPath = try container.decodeIfPresent(String.self, forKey: .transportPath) ?? ""
        transportHost = try container.decodeIfPresent(String.self, forKey: .transportHost) ?? ""
        tlsEnabled = try container.decodeIfPresent(Bool.self, forKey: .tlsEnabled) ?? true
        obfsType = try container.decodeIfPresent(String.self, forKey: .obfsType) ?? "none"
        obfsPassword = try container.decodeIfPresent(String.self, forKey: .obfsPassword) ?? ""
    }

    init(link: NodeLink) {
        self.init(
            name: link.name ?? "",
            host: link.host,
            port: link.port
        )
        switch link.protocolType {
        case .shadowsocks(let password, let method):
            self.kind = .shadowsocks
            self.password = password
            self.method = method.rawValue
        case .trojan(let password, let sni, let insecure):
            self.kind = .trojan
            self.password = password
            self.sni = sni ?? ""
            self.allowInsecure = insecure
        case .vless(let uuid, let sni, let insecure):
            self.kind = .vless
            self.uuid = uuid
            self.sni = sni ?? ""
            self.allowInsecure = insecure
        }
    }

    /// Builds a profile from any imported node. Clash nodes arrive with a raw
    /// outbound, so they are pinned to the sing-box engine.
    init(imported node: ImportedNode) {
        if let link = node.link {
            self.init(link: link)
            self.rawOutboundJSON = node.outboundJSON
            self.protocolLabel = node.displayProtocol
        } else {
            self.init(name: node.name, host: node.host, port: node.port)
            self.rawOutboundJSON = node.outboundJSON
            self.protocolLabel = node.displayProtocol
        }
        self.engine = .singBox
    }

    var isRawNode: Bool { rawOutboundJSON != nil }

    /// QUIC-based protocols have no TCP listener, so a TCP connect probe would
    /// always report them as dead.
    var isUDPOnly: Bool { kind == .hysteria2 }

    /// Used to skip duplicates when importing a subscription twice.
    func isSameNode(as other: ServerProfile) -> Bool {
        if let a = rawOutboundJSON, let b = other.rawOutboundJSON {
            return a == b && host == other.host && port == other.port
        }
        return host == other.host
            && port == other.port
            && kind == other.kind
            && password == other.password
            && uuid == other.uuid
    }

    var displayName: String { name.isEmpty ? host : name }
    var endpoint: String { "\(host):\(port)" }
    var subtitle: String {
        let label = isRawNode ? protocolLabel : kind.displayName
        return engine == .singBox ? "\(endpoint) · \(label) · sing-box" : "\(endpoint) · \(label)"
    }

    /// The protocol configuration handed to the engine, or `nil` if incomplete.
    var proxyProtocol: ProxyProtocol? {
        // Raw nodes are sing-box only; the native engine cannot speak them.
        if isRawNode { return nil }
        switch kind {
        case .shadowsocks:
            guard let method = CipherMethod.named(method) else { return nil }
            return .shadowsocks(password: password, method: method)
        case .trojan:
            guard !password.isEmpty else { return nil }
            return .trojan(password: password, sni: sni.isEmpty ? nil : sni, allowInsecure: allowInsecure)
        case .vless:
            guard !uuid.isEmpty else { return nil }
            return .vless(uuid: uuid, sni: sni.isEmpty ? nil : sni, allowInsecure: allowInsecure)
        case .vmess, .hysteria2:
            // sing-box only.
            return nil
        }
    }

    var isValid: Bool {
        guard !host.isEmpty, port > 0 else { return false }
        if isRawNode { return true }
        switch kind {
        case .vmess: return !uuid.isEmpty
        case .hysteria2: return !password.isEmpty
        case .shadowsocks, .trojan, .vless: return proxyProtocol != nil
        }
    }
}
