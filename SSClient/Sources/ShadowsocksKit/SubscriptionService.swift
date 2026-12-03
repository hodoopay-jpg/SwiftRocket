import Foundation

/// Fetches and parses subscription payloads.
///
/// Three shapes are accepted, which covers effectively every provider:
///   1. a Clash YAML document (`proxies:` list)
///   2. a base64-encoded blob of share links, one per line
///   3. plain-text share links, one per line
enum SubscriptionService {

    enum FetchError: Error, CustomStringConvertible {
        case badURL
        case badResponse(Int)
        case empty
        case tooLarge(Int)

        var description: String {
            switch self {
            case .badURL: return "订阅地址无效"
            case .badResponse(let code): return "服务器返回 HTTP \(code)"
            case .empty: return "订阅内容里没有可用节点"
            case .tooLarge(let bytes): return "订阅内容过大（\(bytes / 1024 / 1024) MB），已中止"
            }
        }
    }

    struct Payload {
        let nodes: [ImportedNode]
        let rules: [String]
    }

    /// Downloads a subscription and parses both its nodes and any DIRECT rules.
    static func fetchPayload(from urlString: String, session: URLSession = .shared) async throws -> Payload {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw FetchError.badURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        // Many providers gate content on the user agent.
        request.setValue("Clash/1.0 (SwiftRocket)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FetchError.badResponse(http.statusCode)
        }

        // Guard against a bogus or hostile subscription blowing up memory.
        let maxSize = 8 * 1024 * 1024
        guard data.count <= maxSize else {
            throw FetchError.tooLarge(data.count)
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw FetchError.empty
        }

        let nodes = parse(text)
        guard !nodes.isEmpty else { throw FetchError.empty }
        return Payload(nodes: nodes, rules: ClashRuleExtractor.extract(from: text))
    }

    /// Convenience wrapper that drops the rules.
    static func fetch(from urlString: String, session: URLSession = .shared) async throws -> [ImportedNode] {
        try await fetchPayload(from: urlString, session: session).nodes
    }

    /// Parses Clash YAML, base64-wrapped links, or plain-text links.
    static func parse(_ raw: String) -> [ImportedNode] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if trimmed.contains("proxies:") {
            let nodes = ClashImporter.nodes(from: trimmed)
            if !nodes.isEmpty { return nodes }
        }

        var body = trimmed
        if !trimmed.contains("://"), let decoded = SSURLParser.base64Decode(trimmed),
           let decodedText = String(data: decoded, encoding: .utf8) {
            body = decodedText
            if decodedText.contains("proxies:") {
                let nodes = ClashImporter.nodes(from: decodedText)
                if !nodes.isEmpty { return nodes }
            }
        }

        var nodes: [ImportedNode] = []
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), line.contains("://") else { continue }
            guard let link = try? NodeLinkParser.parse(line) else { continue }

            nodes.append(
                ImportedNode(
                    name: link.name ?? "\(link.host):\(link.port)",
                    host: link.host,
                    port: link.port,
                    displayProtocol: link.protocolType.displayName,
                    link: link
                )
            )
        }
        return nodes
    }
}
