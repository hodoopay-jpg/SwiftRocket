import Foundation

/// A tiny YAML subset parser, just enough for Clash-style proxy lists.
///
/// Supporting the whole YAML spec would mean a parser and a dependency; Clash
/// configs are machine-generated and use a narrow subset (block maps, block
/// sequences, scalar values, and single-level flow maps), so this handles that
/// and degrades to `.scalar` on anything it does not understand.
public indirect enum YAMLValue: Equatable {
    case scalar(String)
    case map([String: YAMLValue])
    case list([YAMLValue])

    public var string: String? {
        if case .scalar(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> YAMLValue? {
        if case .map(let dict) = self { return dict[key] }
        return nil
    }

    /// Flattens nested maps into dotted keys: `ws-opts.path` → "/".
    public func flattened(prefix: String = "") -> [String: String] {
        switch self {
        case .scalar(let value):
            return prefix.isEmpty ? [:] : [prefix: value]
        case .list:
            return [:]
        case .map(let dict):
            var result: [String: String] = [:]
            for (key, value) in dict {
                let path = prefix.isEmpty ? key : "\(prefix).\(key)"
                if let scalar = value.string {
                    result[path] = scalar
                } else {
                    result.merge(value.flattened(prefix: path)) { _, new in new }
                }
            }
            return result
        }
    }
}

public enum YAML {

    /// Subscription payloads are untrusted; a deeply nested document must not be
    /// able to blow the stack.
    private static let maxDepth = 32

    public static func parse(_ text: String) -> YAMLValue? {
        var lines: [Line] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = stripComment(String(raw))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed != "---", trimmed != "..." else { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            lines.append(Line(indent: indent, content: trimmed))
        }
        guard !lines.isEmpty else { return nil }

        var index = 0
        return parseBlock(lines, &index, indent: lines[0].indent, depth: 0)
    }

    // MARK: - Internals

    struct Line {
        let indent: Int
        let content: String
    }

    private static func parseBlock(_ lines: [Line], _ index: inout Int, indent: Int, depth: Int) -> YAMLValue? {
        guard depth < maxDepth else { return nil }
        guard index < lines.count else { return nil }
        let first = lines[index]

        if first.content.hasPrefix("-") {
            return parseSequence(lines, &index, indent: indent, depth: depth)
        }
        return parseMapping(lines, &index, indent: indent, depth: depth)
    }

    private static func parseSequence(_ lines: [Line], _ index: inout Int, indent: Int, depth: Int) -> YAMLValue {
        var items: [YAMLValue] = []

        while index < lines.count {
            let line = lines[index]
            guard line.indent == indent, line.content.hasPrefix("-") else { break }

            var rest = String(line.content.dropFirst())
            if rest.hasPrefix(" ") { rest.removeFirst() }
            rest = rest.trimmingCharacters(in: .whitespaces)
            index += 1

            if rest.isEmpty {
                // Nested block belongs to this item.
                if index < lines.count, lines[index].indent > indent {
                    items.append(parseBlock(lines, &index, indent: lines[index].indent, depth: depth + 1) ?? .scalar(""))
                } else {
                    items.append(.scalar(""))
                }
            } else if let (key, value) = splitKeyValue(rest) {
                // "- key: value" starts a map item; continue consuming sibling keys.
                var dict: [String: YAMLValue] = [:]
                dict[key] = value.isEmpty
                    ? nestedOrEmpty(lines, &index, parentIndent: indent, depth: depth + 1)
                    : parseScalarOrFlow(value)

                while index < lines.count,
                      lines[index].indent > indent,
                      !lines[index].content.hasPrefix("-"),
                      let (k, v) = splitKeyValue(lines[index].content) {
                    index += 1
                    dict[k] = v.isEmpty
                        ? nestedOrEmpty(lines, &index, parentIndent: indent, depth: depth + 1)
                        : parseScalarOrFlow(v)
                }
                items.append(.map(dict))
            } else {
                items.append(parseScalarOrFlow(rest))
            }
        }
        return .list(items)
    }

    private static func parseMapping(_ lines: [Line], _ index: inout Int, indent: Int, depth: Int) -> YAMLValue {
        var dict: [String: YAMLValue] = [:]

        while index < lines.count {
            let line = lines[index]
            guard line.indent == indent else { break }
            guard let (key, value) = splitKeyValue(line.content) else { break }
            index += 1

            if value.isEmpty {
                if index < lines.count, lines[index].indent > indent {
                    dict[key] = parseBlock(lines, &index, indent: lines[index].indent, depth: depth + 1)
                } else {
                    dict[key] = .scalar("")
                }
            } else {
                dict[key] = parseScalarOrFlow(value)
            }
        }
        return .map(dict)
    }

    private static func nestedOrEmpty(_ lines: [Line], _ index: inout Int, parentIndent: Int, depth: Int) -> YAMLValue {
        guard index < lines.count, lines[index].indent > parentIndent else { return .scalar("") }
        return parseBlock(lines, &index, indent: lines[index].indent, depth: depth + 1) ?? .scalar("")
    }

    /// Splits `key: value`, respecting quotes so `name: "a: b"` survives.
    static func splitKeyValue(_ text: String) -> (String, String)? {
        var inSingle = false
        var inDouble = false
        var depth = 0

        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if ch == "{" || ch == "[" { depth += 1 }
                else if ch == "}" || ch == "]" { depth -= 1 }
                else if ch == ":" && depth == 0 {
                    let next = text.index(after: i)
                    if next == text.endIndex || text[next] == " " || text[next] == "\t" {
                        let key = text[..<i].trimmingCharacters(in: .whitespaces)
                        let value = text[next...].trimmingCharacters(in: .whitespaces)
                        guard !key.isEmpty else { return nil }
                        return (unquote(key), value)
                    }
                }
            }
            i = text.index(after: i)
        }
        return nil
    }

    static func parseScalarOrFlow(_ text: String) -> YAMLValue {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("{"), trimmed.hasSuffix("}") {
            return parseFlowMap(trimmed)
        }
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
            let inner = String(trimmed.dropFirst().dropLast())
            let parts = splitTopLevel(inner, separator: ",")
            return .list(parts.map { parseScalarOrFlow($0) })
        }
        return .scalar(unquote(trimmed))
    }

    private static func parseFlowMap(_ text: String) -> YAMLValue {
        let inner = String(text.dropFirst().dropLast())
        var dict: [String: YAMLValue] = [:]
        for pair in splitTopLevel(inner, separator: ",") {
            guard let (key, value) = splitKeyValue(pair) else { continue }
            dict[unquote(key)] = parseScalarOrFlow(value)
        }
        return .map(dict)
    }

    private static func splitTopLevel(_ text: String, separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var depth = 0

        for ch in text {
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if !inSingle && !inDouble {
                if ch == "{" || ch == "[" { depth += 1 }
                else if ch == "}" || ch == "]" { depth -= 1 }
                else if ch == separator && depth == 0 {
                    parts.append(current)
                    current = ""
                    continue
                }
            }
            current.append(ch)
        }
        if !current.isEmpty { parts.append(current) }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func unquote(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return trimmed }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
           (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    /// Removes a trailing `# comment`, ignoring `#` inside quotes.
    private static func stripComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var result = ""
        for ch in line {
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == "#" && !inSingle && !inDouble {
                break
            }
            result.append(ch)
        }
        return result
    }
}
