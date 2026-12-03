import Foundation

/// How the node list is ordered.
enum NodeSortOrder: String, CaseIterable, Identifiable {
    case manual
    case name
    case latency

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manual: return "默认顺序"
        case .name: return "按名称"
        case .latency: return "按延迟"
        }
    }

    var icon: String {
        switch self {
        case .manual: return "list.number"
        case .name: return "textformat.abc"
        case .latency: return "speedometer"
        }
    }
}
