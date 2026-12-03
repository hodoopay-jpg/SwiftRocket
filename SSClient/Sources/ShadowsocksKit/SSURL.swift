import Foundation

/// A parsed `ss://` share link.
public struct ShadowsocksURL: Equatable {
    public let host: String
    public let port: UInt16
    public let method: CipherMethod
    public let password: String
    public let name: String?
    public let plugin: String?

    public init(host: String, port: UInt16, method: CipherMethod, password: String, name: String?, plugin: String?) {
        self.host = host
        self.port = port
        self.method = method
        self.password = password
        self.name = name
        self.plugin = plugin
    }
}

public enum SSURLError: Error, CustomStringConvertible {
    case notSSScheme
    case malformed
    case badBase64
    case missingSeparator
    case badPort(String)
    case unsupportedMethod(String)

    public var description: String {
        switch self {
        case .notSSScheme: return "链接不是以 ss:// 开头"
        case .malformed: return "链接格式不正确"
        case .badBase64: return "Base64 编码无法解析"
        case .missingSeparator: return "缺少 method:password 分隔符"
        case .badPort(let value): return "端口无效：\(value)"
        case .unsupportedMethod(let name): return "不支持的加密方式：\(name)"
        }
    }
}

/// Parses Shadowsocks share links in both SIP002 and legacy form.
///
/// Supported shapes:
///   ss://BASE64URL(method:password)@host:port/?plugin=...#tag        (SIP002)
///   ss://BASE64URL(method:password@host:port)#tag                    (legacy)
///   ss://method:password@host:port#tag                               (plain)
public enum SSURLParser {

    public static func parse(_ raw: String) throws -> ShadowsocksURL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("ss://") else { throw SSURLError.notSSScheme }
        text = String(text.dropFirst(5))

        // Fragment → display name
        var name: String?
        if let hashIndex = text.firstIndex(of: "#") {
            let fragment = String(text[text.index(after: hashIndex)...])
            name = fragment.removingPercentEncoding ?? fragment
            text = String(text[..<hashIndex])
        }

        // Query → plugin (kept for completeness; plugins are not implemented)
        var plugin: String?
        if let queryIndex = text.firstIndex(of: "?") {
            let query = String(text[text.index(after: queryIndex)...])
            text = String(text[..<queryIndex])
            for pair in query.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2, parts[0] == "plugin" else { continue }
                plugin = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            }
        }

        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { throw SSURLError.malformed }

        let credentials: String
        let hostPort: String

        if let atIndex = text.lastIndex(of: "@") {
            // SIP002 (or plain userinfo)
            credentials = String(text[..<atIndex])
            hostPort = String(text[text.index(after: atIndex)...])
        } else {
            // Legacy: the entire payload is base64
            guard let decoded = base64Decode(text),
                  let decodedText = String(data: decoded, encoding: .utf8),
                  let atIndex = decodedText.lastIndex(of: "@")
            else { throw SSURLError.badBase64 }
            credentials = String(decodedText[..<atIndex])
            hostPort = String(decodedText[decodedText.index(after: atIndex)...])
        }

        let (methodName, password) = try decodeCredentials(credentials)
        guard let method = CipherMethod.named(methodName) else {
            throw SSURLError.unsupportedMethod(methodName)
        }
        let (host, port) = try parseHostPort(hostPort)

        return ShadowsocksURL(
            host: host,
            port: port,
            method: method,
            password: password,
            name: name,
            plugin: plugin
        )
    }

    // MARK: - Components

    private static func decodeCredentials(_ credentials: String) throws -> (String, String) {
        // Preferred: base64url("method:password")
        if let decoded = base64Decode(credentials),
           let text = String(data: decoded, encoding: .utf8),
           text.contains(":") {
            let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(parts[0]), String(parts[1]))
        }

        // Fallback: plain "method:password" (percent-decoded)
        let plain = credentials.removingPercentEncoding ?? credentials
        guard let colon = plain.firstIndex(of: ":") else {
            throw SSURLError.missingSeparator
        }
        return (
            String(plain[..<colon]),
            String(plain[plain.index(after: colon)...])
        )
    }

    private static func parseHostPort(_ value: String) throws -> (String, UInt16) {
        if value.hasPrefix("[") {
            guard let closing = value.firstIndex(of: "]") else { throw SSURLError.malformed }
            let host = String(value[value.index(after: value.startIndex)..<closing])
            let rest = value[value.index(after: closing)...]
            guard rest.hasPrefix(":") else { throw SSURLError.malformed }
            return (host, try port(from: String(rest.dropFirst())))
        }
        guard let colon = value.lastIndex(of: ":") else { throw SSURLError.malformed }
        let host = String(value[..<colon])
        guard !host.isEmpty else { throw SSURLError.malformed }
        return (host, try port(from: String(value[value.index(after: colon)...])))
    }

    private static func port(from text: String) throws -> UInt16 {
        guard let value = UInt16(text), value > 0 else { throw SSURLError.badPort(text) }
        return value
    }

    /// Base64 decode that tolerates URL-safe alphabet and missing padding.
    static func base64Decode(_ input: String) -> Data? {
        var text = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = text.count % 4
        if remainder > 0 {
            text += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: text)
    }
}
