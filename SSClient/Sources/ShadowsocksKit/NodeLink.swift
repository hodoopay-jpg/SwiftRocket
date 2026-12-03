import Foundation

/// A node description imported from a share link, protocol-agnostic.
public struct NodeLink {
    public let host: String
    public let port: UInt16
    public let name: String?
    public let protocolType: ProxyProtocol

    public init(host: String, port: UInt16, name: String?, protocolType: ProxyProtocol) {
        self.host = host
        self.port = port
        self.name = name
        self.protocolType = protocolType
    }
}

public enum NodeLinkError: Error, CustomStringConvertible {
    case unsupportedScheme(String)
    case malformed
    case missingCredential

    public var description: String {
        switch self {
        case .unsupportedScheme(let scheme): return "不支持的链接类型：\(scheme)"
        case .malformed: return "链接格式不正确"
        case .missingCredential: return "链接缺少密码或 UUID"
        }
    }
}

/// Parses `ss://`, `trojan://` and `vless://` share links.
public enum NodeLinkParser {

    public static func parse(_ raw: String) throws -> NodeLink {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()

        if lower.hasPrefix("ss://") {
            let url = try SSURLParser.parse(text)
            return NodeLink(
                host: url.host,
                port: url.port,
                name: url.name,
                protocolType: .shadowsocks(password: url.password, method: url.method)
            )
        }
        if lower.hasPrefix("trojan://") {
            return try parseTrojan(text)
        }
        if lower.hasPrefix("vless://") {
            return try parseVLESS(text)
        }

        let scheme = text.split(separator: "://", maxSplits: 1).first.map(String.init) ?? text
        throw NodeLinkError.unsupportedScheme(scheme)
    }

    // MARK: - trojan://

    private static func parseTrojan(_ text: String) throws -> NodeLink {
        let parts = try splitLink(text, scheme: "trojan://")
        guard let password = parts.userinfo.removingPercentEncoding, !password.isEmpty else {
            throw NodeLinkError.missingCredential
        }
        let (host, port) = try parseHostPort(parts.hostPort)
        let query = parseQuery(parts.query)

        return NodeLink(
            host: host,
            port: port,
            name: parts.fragment,
            protocolType: .trojan(
                password: password,
                sni: query["sni"] ?? query["peer"],
                allowInsecure: isTruthy(query["allowinsecure"] ?? query["insecure"])
            )
        )
    }

    // MARK: - vless://

    private static func parseVLESS(_ text: String) throws -> NodeLink {
        let parts = try splitLink(text, scheme: "vless://")
        guard let uuid = parts.userinfo.removingPercentEncoding, !uuid.isEmpty else {
            throw NodeLinkError.missingCredential
        }
        let (host, port) = try parseHostPort(parts.hostPort)
        let query = parseQuery(parts.query)

        // Only the TCP transport is implemented; ws/grpc/httpupgrade need more work.
        if let transport = query["type"], !transport.isEmpty, transport != "tcp", transport != "raw" {
            throw NodeLinkError.malformed
        }

        return NodeLink(
            host: host,
            port: port,
            name: parts.fragment,
            protocolType: .vless(
                uuid: uuid,
                sni: query["sni"] ?? query["peer"],
                allowInsecure: isTruthy(query["allowinsecure"] ?? query["insecure"])
            )
        )
    }

    // MARK: - Helpers

    private struct LinkParts {
        let userinfo: String
        let hostPort: String
        let query: String
        let fragment: String?
    }

    private static func splitLink(_ text: String, scheme: String) throws -> LinkParts {
        var remainder = String(text.dropFirst(scheme.count))

        var fragment: String?
        if let hashIndex = remainder.firstIndex(of: "#") {
            let raw = String(remainder[remainder.index(after: hashIndex)...])
            fragment = raw.removingPercentEncoding ?? raw
            remainder = String(remainder[..<hashIndex])
        }

        var query = ""
        if let queryIndex = remainder.firstIndex(of: "?") {
            query = String(remainder[remainder.index(after: queryIndex)...])
            remainder = String(remainder[..<queryIndex])
        }

        while remainder.hasSuffix("/") { remainder.removeLast() }

        guard let atIndex = remainder.lastIndex(of: "@") else {
            throw NodeLinkError.malformed
        }
        let userinfo = String(remainder[..<atIndex])
        let hostPort = String(remainder[remainder.index(after: atIndex)...])
        guard !hostPort.isEmpty else { throw NodeLinkError.malformed }

        return LinkParts(userinfo: userinfo, hostPort: hostPort, query: query, fragment: fragment)
    }

    private static func parseHostPort(_ value: String) throws -> (String, UInt16) {
        if value.hasPrefix("[") {
            guard let closing = value.firstIndex(of: "]") else { throw NodeLinkError.malformed }
            let host = String(value[value.index(after: value.startIndex)..<closing])
            let rest = value[value.index(after: closing)...]
            guard rest.hasPrefix(":"), let port = UInt16(rest.dropFirst()) else {
                throw NodeLinkError.malformed
            }
            return (host, port)
        }
        guard let colon = value.lastIndex(of: ":") else { throw NodeLinkError.malformed }
        let host = String(value[..<colon])
        let portText = String(value[value.index(after: colon)...])
        guard !host.isEmpty, let port = UInt16(portText), port > 0 else {
            throw NodeLinkError.malformed
        }
        return (host, port)
    }

    private static func parseQuery(_ query: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let value = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            result[key] = value
        }
        return result
    }

    private static func isTruthy(_ value: String?) -> Bool {
        guard let value else { return false }
        return ["1", "true", "yes"].contains(value.lowercased())
    }
}
