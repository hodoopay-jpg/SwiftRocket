import SwiftUI

extension Notification.Name {
    static let showSetupGuide = Notification.Name("showSetupGuide")
    static let showConnections = Notification.Name("showConnections")
    static let showVMessEditor = Notification.Name("showVMessEditor")
    static let showAbout = Notification.Name("showAbout")
}

@main
struct SwiftRocketApp: App {
    @StateObject private var store = ProfileStore()
    @StateObject private var proxy = ProxyManager()
    @StateObject private var latency = LatencyStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(proxy)
                .environmentObject(latency)
                .task {
                    await handleLaunchArguments()
                }
        }
    }

    /// Writes a marker into the app's Documents directory so automated runs can
    /// confirm a headless import or connection actually happened.
    nonisolated static func writeDiagnostic(_ message: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("diagnostic.txt")
        guard let data = (message + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    /// Headless hooks used for automated verification on the simulator:
    ///   --listen-port N      override the local proxy port
    ///   --subscribe <url>    import a subscription before connecting
    ///   --autostart          start the proxy with the selected node
    ///
    /// Order matters: imports must finish before autostart picks a node.
    /// Saved subscriptions older than 12 hours are refreshed in the background on
    /// launch, so机场 rotations show up without the user doing anything.
    @MainActor
    private func refreshStaleSubscriptions() async {
        let stale = store.subscriptions.filter(\.isStale)
        guard !stale.isEmpty else { return }
        for record in stale {
            do {
                let payload = try await SubscriptionService.fetchPayload(from: record.url)
                store.mergeRules(payload.rules)
                let nodes = payload.nodes
                let engine = ServerProfile.Engine(rawValue: record.engine) ?? .singBox
                store.applySubscription(
                    id: record.id,
                    name: record.name,
                    url: record.url,
                    engine: engine,
                    nodes: nodes
                )
                Self.writeDiagnostic("auto-refreshed \(record.name): \(nodes.count) nodes")
            } catch {
                Self.writeDiagnostic("auto-refresh failed \(record.name): \(error)")
            }
        }
    }

    @MainActor
    private func handleLaunchArguments() async {
        let arguments = ProcessInfo.processInfo.arguments

        if let index = arguments.firstIndex(of: "--listen-port"),
           index + 1 < arguments.count,
           let port = UInt16(arguments[index + 1]) {
            proxy.listenPort = port
        }

        Self.writeDiagnostic("launch args: \(arguments.joined(separator: " "))")

        if let index = arguments.firstIndex(of: "--subscribe"), index + 1 < arguments.count {
            let url = arguments[index + 1]
            Self.writeDiagnostic("subscribe requested: \(url)")
            do {
                let payload = try await SubscriptionService.fetchPayload(from: url)
                store.mergeRules(payload.rules)
                let nodes = payload.nodes
                let id = UUID()
                let name = URL(string: url)?.host ?? "订阅"
                store.applySubscription(id: id, name: name, url: url, engine: .singBox, nodes: nodes)
                if let first = store.profiles.first(where: { $0.subscriptionID == id }) {
                    store.selectedID = first.id
                }
                Self.writeDiagnostic("imported \(nodes.count) nodes from subscription")
            } catch {
                Self.writeDiagnostic("subscription failed: \(error)")
            }
        }

        if arguments.contains("--show-guide") {
            NotificationCenter.default.post(name: .showSetupGuide, object: nil)
        }

        if arguments.contains("--show-connections") {
            NotificationCenter.default.post(name: .showConnections, object: nil)
        }

        if arguments.contains("--show-vmess-editor") {
            NotificationCenter.default.post(name: .showVMessEditor, object: nil)
        }

        if arguments.contains("--show-about") {
            NotificationCenter.default.post(name: .showAbout, object: nil)
        }

        if arguments.contains("--test-latency") {
            latency.measure(store.profiles)
            Self.writeDiagnostic("latency test started for \(store.profiles.count) nodes")
        }

        if !arguments.contains("--no-auto-refresh") {
            await refreshStaleSubscriptions()
        }

        if arguments.contains("--autostart"), let profile = store.selected {
            proxy.start(profile: profile, customRules: store.customRules)
            Self.writeDiagnostic("autostart: \(profile.displayName) [\(profile.engine.rawValue)]")
        }
    }
}
