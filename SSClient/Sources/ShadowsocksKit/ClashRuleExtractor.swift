import Foundation

/// Extracts routing rules out of a Clash configuration's `rules:` section.
///
/// Only rules that can be expressed in a single sing-box matcher are kept, and only
/// when they resolve to `DIRECT` or `REJECT` — proxy-bound rules are pointless here
/// because the proxy outbound is already the default.
///
/// Skipped on purpose:
///   - `GEOIP` / `GEOSITE`  → the payload lives in a separate database, not the YAML.
///                             Covered by sing-box's remote rule-sets instead.
///   - `PROCESS-NAME`       → meaningless on iOS.
///   - `RULE-SET`           → the referenced list is not in this document.
///   - `MATCH` / `FINAL`    → that's our `final` outbound.
public enum ClashRuleExtractor {

    /// Normalized as `"<matcher>,<value>"`, e.g. `"domain_suffix,baidu.com"`.
    public static func extract(from yamlText: String) -> [String] {
        guard let root = YAML.parse(yamlText),
              case .map(let map) = root,
              case .list(let items)? = map["rules"]
        else {
            return []
        }

        var result: [String] = []
        var seen = Set<String>()

        for item in items {
            guard let raw = item.string else { continue }
            guard let normalized = normalize(raw), seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    /// Converts one `TYPE,VALUE,ACTION` line, or returns nil if it cannot be used.
    static func normalize(_ line: String) -> String? {
        let parts = line
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 3 else { return nil }

        let type = parts[0].uppercased()
        let value = parts[1]
        let action = parts[2].uppercased()

        // A trailing "no-resolve" flag is harmless to ignore.
        guard !value.isEmpty else { return nil }
        // REJECT (ad blocking) would need a separate reject outbound; out of scope.
        guard action == "DIRECT" else { return nil }

        switch type {
        case "DOMAIN":
            return "domain,\(value)"
        case "DOMAIN-SUFFIX":
            return "domain_suffix,\(value)"
        case "DOMAIN-KEYWORD":
            return "domain_keyword,\(value)"
        case "IP-CIDR", "IP-CIDR6":
            guard value.contains("/") else { return nil }
            return "ip_cidr,\(value)"
        default:
            return nil
        }
    }

    /// Groups normalized rules into sing-box matcher arrays:
    /// `["domain_suffix": ["a", "b"], "ip_cidr": ["1.2.3.0/24"]]`
    public static func group(_ normalized: [String]) -> [String: [String]] {
        var grouped: [String: [String]] = [:]
        for entry in normalized {
            let parts = entry.split(separator: ",", maxSplits: 1)
            guard parts.count == 2 else { continue }
            grouped[String(parts[0]), default: []].append(String(parts[1]))
        }
        return grouped
    }
}
