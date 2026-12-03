import Foundation

/// Persists the node list and subscription records as JSON in Application Support.
@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [ServerProfile] = []
    @Published private(set) var subscriptions: [SubscriptionRecord] = []
    /// Normalized DIRECT rules harvested from imported Clash configs.
    @Published private(set) var customRules: [String] = []
    @Published var selectedID: UUID?

    /// While true, `save()` is a no-op so a bulk import writes once at the end.
    private var isBatching = false

    private let fileURL: URL
    private let subscriptionsURL: URL
    private let rulesURL: URL

    init(fileName: String = "profiles.json") {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = base.appendingPathComponent(fileName)
        self.subscriptionsURL = base.appendingPathComponent("subscriptions.json")
        self.rulesURL = base.appendingPathComponent("rules.json")
        load()
        loadSubscriptions()
        loadRules()
    }

    var selected: ServerProfile? {
        if let selectedID, let match = profiles.first(where: { $0.id == selectedID }) {
            return match
        }
        return profiles.first
    }

    // MARK: - Nodes

    /// Adds a node unless an equivalent one already exists. Returns whether it was added.
    @discardableResult
    func add(_ profile: ServerProfile) -> Bool {
        guard !profiles.contains(where: { $0.isSameNode(as: profile) }) else { return false }
        profiles.append(profile)
        if selectedID == nil { selectedID = profile.id }
        save()
        return true
    }

    func update(_ profile: ServerProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile
        save()
    }

    func delete(_ profile: ServerProfile) {
        profiles.removeAll { $0.id == profile.id }
        if selectedID == profile.id { selectedID = profiles.first?.id }
        save()
    }

    func delete(at offsets: IndexSet) {
        let removed = offsets.map { profiles[$0] }
        profiles.remove(atOffsets: offsets)
        if let selectedID, removed.contains(where: { $0.id == selectedID }) {
            self.selectedID = profiles.first?.id
        }
        save()
    }

    // MARK: - Subscriptions

    /// Imports a freshly fetched subscription, replacing any nodes it produced before.
    func applySubscription(
        id: UUID,
        name: String,
        url: String,
        engine: ServerProfile.Engine,
        nodes: [ImportedNode]
    ) {
        let wasSelected = profiles.first { $0.id == selectedID }?.subscriptionID == id

        // Drop the previous generation of this subscription's nodes.
        profiles.removeAll { $0.subscriptionID == id }

        var added = 0
        var firstNewID: UUID?
        isBatching = true
        for node in nodes {
            var profile = ServerProfile(imported: node)
            profile.subscriptionID = id
            if !profile.isRawNode { profile.engine = engine }
            guard add(profile) else { continue }
            added += 1
            if firstNewID == nil { firstNewID = profile.id }
        }

        isBatching = false

        if wasSelected, let firstNewID, selectedID == nil || !profiles.contains(where: { $0.id == selectedID }) {
            selectedID = firstNewID
        }

        let record = SubscriptionRecord(
            id: id,
            name: name,
            url: url,
            lastUpdated: Date(),
            nodeCount: added,
            engine: engine.rawValue
        )
        if let index = subscriptions.firstIndex(where: { $0.id == id }) {
            subscriptions[index] = record
        } else {
            subscriptions.append(record)
        }
        save()
        saveSubscriptions()
    }

    func deleteSubscription(_ record: SubscriptionRecord) {
        profiles.removeAll { $0.subscriptionID == record.id }
        subscriptions.removeAll { $0.id == record.id }
        if let selectedID, !profiles.contains(where: { $0.id == selectedID }) {
            self.selectedID = profiles.first?.id
        }
        save()
        saveSubscriptions()
    }

    func nodeCount(for subscriptionID: UUID) -> Int {
        profiles.filter { $0.subscriptionID == subscriptionID }.count
    }

    /// Merges newly extracted rules in, keeping order and dropping duplicates.
    func mergeRules(_ rules: [String]) {
        guard !rules.isEmpty else { return }
        let existing = Set(customRules)
        let additions = rules.filter { !existing.contains($0) }
        guard !additions.isEmpty else { return }
        customRules.append(contentsOf: additions)
        saveRules()
    }

    func clearRules() {
        customRules.removeAll()
        saveRules()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            seedIfNeeded()
            return
        }
        do {
            let decoded = try JSONDecoder().decode([ServerProfile].self, from: data)
            profiles = decoded
            selectedID = decoded.first?.id
            if decoded.isEmpty { seedIfNeeded() }
        } catch {
            profiles = []
            seedIfNeeded()
        }
    }

    private func loadSubscriptions() {
        guard let data = try? Data(contentsOf: subscriptionsURL),
              let decoded = try? JSONDecoder().decode([SubscriptionRecord].self, from: data)
        else { return }
        subscriptions = decoded
    }

    private func save() {
        guard !isBatching else { return }
        do {
            let data = try JSONEncoder().encode(profiles)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("ProfileStore save failed: \(error)")
        }
    }

    private func loadRules() {
        guard let data = try? Data(contentsOf: rulesURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else { return }
        customRules = decoded
    }

    private func saveRules() {
        do {
            let data = try JSONEncoder().encode(customRules)
            try data.write(to: rulesURL, options: .atomic)
        } catch {
            print("ProfileStore rules save failed: \(error)")
        }
    }

    private func saveSubscriptions() {
        do {
            let data = try JSONEncoder().encode(subscriptions)
            try data.write(to: subscriptionsURL, options: .atomic)
        } catch {
            print("ProfileStore subscriptions save failed: \(error)")
        }
    }

    /// First launch gets one example node so the UI isn't empty.
    private func seedIfNeeded() {
        guard profiles.isEmpty else { return }
        profiles = [
            ServerProfile(
                name: "示例节点（本地测试）",
                host: "127.0.0.1",
                port: 18388,
                method: CipherMethod.aes256gcm.rawValue,
                password: "test-password"
            )
        ]
        selectedID = profiles.first?.id
        save()
    }
}
