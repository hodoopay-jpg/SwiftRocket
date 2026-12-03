import Foundation

/// A saved subscription URL so nodes can be refreshed without re-pasting.
struct SubscriptionRecord: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var url: String
    var lastUpdated: Date
    var nodeCount: Int
    /// Engine the imported nodes should use (`ServerProfile.Engine.rawValue`).
    var engine: String

    init(
        id: UUID = UUID(),
        name: String,
        url: String,
        lastUpdated: Date = Date(),
        nodeCount: Int = 0,
        engine: String = ServerProfile.Engine.singBox.rawValue
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.lastUpdated = lastUpdated
        self.nodeCount = nodeCount
        self.engine = engine
    }

    var isStale: Bool {
        Date().timeIntervalSince(lastUpdated) > 12 * 3600
    }
}
