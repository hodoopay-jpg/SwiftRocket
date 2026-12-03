import Foundation

/// One live connection as reported by sing-box's Clash API.
struct ClashConnection: Identifiable, Equatable {
    let id: String
    let host: String
    let destination: String
    let network: String
    let rule: String
    let upload: Int
    let download: Int
    let started: Date?

    var totalBytes: Int { upload + download }

    /// sing-box emits timestamps with nanosecond precision
    /// (`2026-12-03T03:32:12.123456789Z`), which the default ISO8601 parser rejects,
    /// so fractional seconds are tried first and then trimmed as a fallback.
    private static func parseTimestamp(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }

        // Last resort: drop the fractional part entirely.
        if let dot = text.firstIndex(of: "."), let z = text.lastIndex(of: "Z") {
            let trimmed = text[..<dot] + text[z...]
            return plain.date(from: String(trimmed))
        }
        return nil
    }

    /// Builds from a raw `/connections` entry.
    static func parse(_ object: [String: Any]) -> ClashConnection? {
        guard let id = object["id"] as? String else { return nil }
        let metadata = object["metadata"] as? [String: Any] ?? [:]

        let host = (metadata["host"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let ip = metadata["destinationIP"] as? String ?? ""
        let port = metadata["destinationPort"] as? String ?? ""

        let destination: String
        if ip.contains(":") {
            destination = "[\(ip)]:\(port)"          // IPv6 literal
        } else {
            destination = "\(ip):\(port)"
        }

        var started: Date?
        if let text = object["start"] as? String {
            started = Self.parseTimestamp(text)
        }

        return ClashConnection(
            id: id,
            host: host ?? destination,
            destination: destination,
            network: (metadata["network"] as? String ?? "").uppercased(),
            rule: object["rule"] as? String ?? "",
            upload: object["upload"] as? Int ?? 0,
            download: object["download"] as? Int ?? 0,
            started: started
        )
    }
}
