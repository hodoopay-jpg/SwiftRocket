import Foundation

/// Builds sing-box JSON configurations from our node model.
///
/// The generated config always uses a `mixed` inbound, which serves **SOCKS5 and
/// HTTP on the same port**. The HTTP half is what makes the app usable on a real
/// iPhone, because iOS's built-in Wi-Fi proxy settings only speak HTTP.
enum SingBoxConfig {

    enum BuildError: Error, CustomStringConvertible {
        case unsupportedNode
        case encodingFailed

        var description: String {
            switch self {
            case .unsupportedNode: return "该节点无法转换为 sing-box 配置"
            case .encodingFailed: return "配置序列化失败"
            }
        }
    }

    static func make(
        profile: ServerProfile,
        listenPort: UInt16,
        customRules: [String] = []
    ) throws -> String {
        let outbound = try makeOutbound(profile: profile)

        let config: [String: Any] = [
            "log": ["level": "warn"],
            "inbounds": [
                [
                    "type": "mixed",
                    "tag": "in",
                    "listen": "127.0.0.1",
                    "listen_port": Int(listenPort),
                ]
            ],
            "outbounds": [
                outbound,
                ["type": "direct", "tag": "direct"],
            ],
            "route": routeSection(profile.routing, customRules: customRules),
            // Exposes /traffic and /connections on loopback for the stats panel.
            "experimental": [
                "clash_api": ["external_controller": "127.0.0.1:9090"]
            ],
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else {
            throw BuildError.encodingFailed
        }
        return text
    }

    /// Builds the routing section from three sources:
    ///   1. private networks — always direct
    ///   2. provider rules extracted from Clash `rules:` — always direct
    ///   3. the mode-specific layer (built-in list, or remote rule-sets)
    static func routeSection(_ mode: RoutingMode, customRules: [String]) -> [String: Any] {
        var rules: [[String: Any]] = [
            ["ip_is_private": true, "outbound": "direct"]
        ]

        // Provider-supplied DIRECT rules.
        let grouped = ClashRuleExtractor.group(customRules)
        for key in grouped.keys.sorted() {
            guard let values = grouped[key], !values.isEmpty else { continue }
            rules.append([key: values, "outbound": "direct"])
        }

        var ruleSets: [[String: Any]] = []

        switch mode {
        case .global:
            break

        case .bypassMainland:
            rules.append([
                "domain_suffix": RoutingMode.mainlandDomainSuffixes,
                "outbound": "direct",
            ])

        case .smart:
            ruleSets = [
                [
                    "type": "remote",
                    "tag": "geosite-cn",
                    "format": "binary",
                    "url": "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs",
                    "download_detour": "direct",
                ],
                [
                    "type": "remote",
                    "tag": "geoip-cn",
                    "format": "binary",
                    "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs",
                    "download_detour": "direct",
                ],
            ]
            rules.append(["rule_set": ["geosite-cn"], "outbound": "direct"])
            rules.append(["rule_set": ["geoip-cn"], "outbound": "direct"])
        }

        var route: [String: Any] = [
            "rules": rules,
            "final": "proxy",
        ]
        if !ruleSets.isEmpty {
            route["rule_set"] = ruleSets
        }
        return route
    }

    private static func makeOutbound(profile: ServerProfile) throws -> [String: Any] {
        // Nodes imported from Clash already carry a complete sing-box outbound.
        if let raw = profile.rawOutboundJSON,
           let data = raw.data(using: .utf8),
           var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            dict["tag"] = "proxy"
            return dict
        }

        var outbound: [String: Any] = [
            "tag": "proxy",
            "server": profile.host,
            "server_port": Int(profile.port),
        ]

        switch profile.kind {
        case .shadowsocks:
            outbound["type"] = "shadowsocks"
            outbound["method"] = profile.method
            outbound["password"] = profile.password

        case .trojan:
            outbound["type"] = "trojan"
            outbound["password"] = profile.password
            outbound["tls"] = tlsOptions(profile)

        case .vless:
            outbound["type"] = "vless"
            outbound["uuid"] = profile.uuid
            outbound["tls"] = tlsOptions(profile)

        case .vmess:
            outbound["type"] = "vmess"
            outbound["uuid"] = profile.uuid
            outbound["alter_id"] = profile.alterId
            outbound["security"] = profile.cipher
            if profile.tlsEnabled {
                outbound["tls"] = tlsOptions(profile)
            }
            if let transport = transportOptions(profile) {
                outbound["transport"] = transport
            }

        case .hysteria2:
            outbound["type"] = "hysteria2"
            outbound["password"] = profile.password
            outbound["tls"] = tlsOptions(profile)
            if profile.obfsType == "salamander", !profile.obfsPassword.isEmpty {
                outbound["obfs"] = ["type": "salamander", "password": profile.obfsPassword]
            }
        }

        guard outbound["type"] != nil else { throw BuildError.unsupportedNode }
        return outbound
    }

    /// VMess-style transport layer (tcp needs no transport block at all).
    private static func transportOptions(_ profile: ServerProfile) -> [String: Any]? {
        switch profile.transport {
        case "ws":
            var ws: [String: Any] = ["type": "ws"]
            if !profile.transportPath.isEmpty { ws["path"] = profile.transportPath }
            if !profile.transportHost.isEmpty { ws["headers"] = ["Host": profile.transportHost] }
            return ws
        case "grpc":
            var grpc: [String: Any] = ["type": "grpc"]
            if !profile.transportPath.isEmpty { grpc["service_name"] = profile.transportPath }
            return grpc
        default:
            return nil
        }
    }

    private static func tlsOptions(_ profile: ServerProfile) -> [String: Any] {
        var tls: [String: Any] = ["enabled": true]
        // uTLS fingerprint mimicry blocks indefinitely on iOS in our standalone
        // (non-NetworkExtension) setup, so it is disabled explicitly.
        tls["utls"] = ["enabled": false]
        if !profile.sni.isEmpty {
            tls["server_name"] = profile.sni
        }
        if profile.allowInsecure {
            tls["insecure"] = true
        }
        return tls
    }
}
