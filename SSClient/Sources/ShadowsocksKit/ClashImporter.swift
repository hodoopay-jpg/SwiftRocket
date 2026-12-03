import Foundation

/// One proxy entry parsed out of a Clash configuration file.
public struct ClashProxy {
    public let name: String
    public let type: String
    public let server: String
    public let port: UInt16
    /// All scalar fields, flattened with dotted paths (`ws-opts.path` → "/").
    public let fields: [String: String]

    public init(name: String, type: String, server: String, port: UInt16, fields: [String: String]) {
        self.name = name
        self.type = type
        self.server = server
        self.port = port
        self.fields = fields
    }
}

/// A node produced by any importer (share link or Clash config).
///
/// Nodes that map onto our native protocols carry a `link`; everything else only
/// carries a ready-made sing-box outbound, which is why Clash imports require the
/// sing-box engine.
public struct ImportedNode {
    public let name: String
    public let host: String
    public let port: UInt16
    public let displayProtocol: String
    public let link: NodeLink?
    public let outboundJSON: String?

    public init(name: String, host: String, port: UInt16, displayProtocol: String,
                link: NodeLink? = nil, outboundJSON: String? = nil) {
        self.name = name
        self.host = host
        self.port = port
        self.displayProtocol = displayProtocol
        self.link = link
        self.outboundJSON = outboundJSON
    }
}

public enum ClashImporter {

    /// Extracts every proxy entry from a Clash YAML document.
    public static func proxies(from text: String) -> [ClashProxy] {
        guard let root = YAML.parse(text),
              case .map(let rootMap) = root,
              case .list(let items)? = rootMap["proxies"]
        else {
            return []
        }

        return items.compactMap { item in
            let fields = item.flattened()
            guard let name = fields["name"],
                  let type = fields["type"],
                  let server = fields["server"],
                  let portText = fields["port"],
                  let port = UInt16(portText), port > 0
            else { return nil }

            return ClashProxy(name: name, type: type.lowercased(), server: server, port: port, fields: fields)
        }
    }

    /// Converts a Clash proxy into a sing-box outbound object, or `nil` if the
    /// protocol is not supported by sing-box (e.g. SSR).
    public static func outbound(_ proxy: ClashProxy) -> [String: Any]? {
        var dict: [String: Any] = [
            "tag": "proxy",
            "server": proxy.server,
            "server_port": Int(proxy.port),
        ]

        func string(_ key: String) -> String? {
            guard let value = proxy.fields[key], !value.isEmpty else { return nil }
            return value
        }
        func bool(_ key: String) -> Bool {
            ["true", "1", "yes"].contains((proxy.fields[key] ?? "").lowercased())
        }
        var tls: [String: Any] {
            var options: [String: Any] = ["enabled": true, "utls": ["enabled": false]]
            if let sni = string("sni") ?? string("servername") ?? string("ws-opts.headers.Host")
                ?? string("ws-opts.headers.host") {
                options["server_name"] = sni
            }
            if bool("skip-cert-verify") || bool("insecure") {
                options["insecure"] = true
            }
            return options
        }
        var transport: [String: Any]? {
            let network = string("network") ?? "tcp"
            switch network {
            case "ws":
                var ws: [String: Any] = ["type": "ws"]
                if let path = string("ws-opts.path") { ws["path"] = path }
                if let host = string("ws-opts.headers.Host") ?? string("ws-opts.headers.host") {
                    ws["headers"] = ["Host": host]
                }
                return ws
            case "grpc":
                var grpc: [String: Any] = ["type": "grpc"]
                if let service = string("grpc-opts.grpc-service-name") {
                    grpc["service_name"] = service
                }
                return grpc
            default:
                return nil
            }
        }

        switch proxy.type {
        case "ss", "shadowsocks":
            // SIP003 plugins are not implemented; importing such a node would
            // produce a config that silently fails to connect.
            if let plugin = string("plugin"), !plugin.isEmpty { return nil }
            dict["type"] = "shadowsocks"
            dict["method"] = string("cipher") ?? "aes-256-gcm"
            dict["password"] = string("password") ?? ""

        case "trojan":
            dict["type"] = "trojan"
            dict["password"] = string("password") ?? ""
            dict["tls"] = tls

        case "vmess":
            dict["type"] = "vmess"
            dict["uuid"] = string("uuid") ?? ""
            dict["security"] = string("cipher") ?? "auto"
            if let alter = string("alterId") ?? string("alterid"), let value = Int(alter) {
                dict["alter_id"] = value
            }
            if proxy.fields["tls"] == "true" || string("security") == "tls" {
                dict["tls"] = tls
            }
            if let transport { dict["transport"] = transport }

        case "vless":
            dict["type"] = "vless"
            dict["uuid"] = string("uuid") ?? ""
            if let flow = string("flow") { dict["flow"] = flow }
            if string("security") == "tls" || string("security") == "reality" {
                dict["tls"] = tls
            }
            if let transport { dict["transport"] = transport }

        case "hysteria2", "hy2":
            dict["type"] = "hysteria2"
            dict["password"] = string("password") ?? string("auth") ?? ""
            dict["tls"] = tls
            if let obfs = string("obfs"), obfs == "salamander",
               let obfsPassword = string("obfs-password") {
                dict["obfs"] = ["type": "salamander", "password": obfsPassword]
            }

        case "tuic":
            dict["type"] = "tuic"
            dict["uuid"] = string("uuid") ?? ""
            dict["password"] = string("password") ?? ""
            dict["tls"] = tls

        case "ssr", "http", "socks5", "snell", "wireguard":
            return nil

        default:
            return nil
        }

        return dict
    }

    /// Turns Clash proxies into importable nodes.
    public static func nodes(from text: String) -> [ImportedNode] {
        proxies(from: text).compactMap { proxy in
            guard let outbound = outbound(proxy),
                  let data = try? JSONSerialization.data(withJSONObject: outbound, options: [.sortedKeys]),
                  let json = String(data: data, encoding: .utf8)
            else { return nil }

            return ImportedNode(
                name: proxy.name,
                host: proxy.server,
                port: proxy.port,
                displayProtocol: proxy.type.uppercased(),
                outboundJSON: json
            )
        }
    }
}
