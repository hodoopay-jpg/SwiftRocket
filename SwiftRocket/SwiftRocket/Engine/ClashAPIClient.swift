import Foundation

/// Reads live statistics out of sing-box's Clash API.
///
/// Only `GET /connections` is used. It returns the live connection table plus
/// cumulative `uploadTotal` / `downloadTotal` counters:
///
/// ```json
/// { "connections": [...], "uploadTotal": 2429, "downloadTotal": 8530273 }
/// ```
///
/// The more obvious `GET /traffic` streaming endpoint reports `{"up":0,"down":0}`
/// in this sing-box build, so the totals above are the reliable source.
final class ClashAPIClient {

    private let port: UInt16
    private var pollTask: Task<Void, Never>?

    private var onStats: (@MainActor (TrafficCounter.Snapshot) -> Void)?
    private var onConnections: (@MainActor ([ClashConnection]) -> Void)?
    private var peakConnections = 0

    init(port: UInt16 = 9090) {
        self.port = port
    }

    var isRunning: Bool { pollTask != nil }

    // MARK: - Lifecycle

    func start(
        onStats: @escaping @MainActor (TrafficCounter.Snapshot) -> Void,
        onConnections: @escaping @MainActor ([ClashConnection]) -> Void
    ) {
        stop()
        self.onStats = onStats
        self.onConnections = onConnections
        pollTask = Task { [weak self] in await self?.poll() }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        onStats = nil
        onConnections = nil
        peakConnections = 0
    }

    // MARK: - Polling

    private func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func refresh() async {
        guard let url = URL(string: "http://127.0.0.1:\(port)/connections") else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 3

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

            let up = object["uploadTotal"] as? Int ?? 0
            let down = object["downloadTotal"] as? Int ?? 0
            let rawList = object["connections"] as? [[String: Any]] ?? []
            if rawList.count > peakConnections { peakConnections = rawList.count }

            let snapshot = TrafficCounter.Snapshot(
                bytesUp: up,
                bytesDown: down,
                activeConnections: rawList.count,
                totalConnections: peakConnections
            )
            let connections = rawList.compactMap(ClashConnection.parse)

            let statsHandler = onStats
            let connectionsHandler = onConnections
            await MainActor.run {
                statsHandler?(snapshot)
                connectionsHandler?(connections)
            }
        } catch {
            // API not up yet, or the box is stopping — retry next tick.
        }
    }
}
