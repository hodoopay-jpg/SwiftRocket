import Foundation
import Network

/// Measures TCP connect latency to a node, the same way every other proxy client
/// does it: time until the socket is ready, nothing else.
@MainActor
final class LatencyStore: ObservableObject {
    /// Node id → milliseconds. Missing means untested or unreachable.
    @Published private(set) var results: [UUID: Int] = [:]
    /// Nodes currently being measured.
    @Published private(set) var inFlight: Set<UUID> = []

    private let timeout: TimeInterval

    init(timeout: TimeInterval = 3) {
        self.timeout = timeout
    }

    func measure(_ profiles: [ServerProfile]) {
        for profile in profiles {
            guard !profile.isUDPOnly else { continue }
            guard !inFlight.contains(profile.id) else { continue }
            inFlight.insert(profile.id)
            Task { [weak self] in
                guard let self else { return }
                let value = await Self.ping(host: profile.host, port: profile.port, timeout: self.timeout)
                await MainActor.run {
                    _ = self.inFlight.remove(profile.id)
                    if let value {
                        self.results[profile.id] = value
                    } else {
                        self.results.removeValue(forKey: profile.id)
                    }
                }
            }
        }
    }

    func clear() {
        results.removeAll()
        inFlight.removeAll()
    }

    func latency(for id: UUID) -> Int? { results[id] }

    // MARK: - Socket ping

    nonisolated private static func ping(host: String, port: UInt16, timeout: TimeInterval) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }

        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "org.swiftrocket.latency")
            let connection = NWConnection(
                to: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
                using: .tcp
            )
            let started = DispatchTime.now()
            let lock = NSLock()
            var settled = false

            func finish(_ value: Int?) {
                lock.lock()
                let alreadyDone = settled
                settled = true
                lock.unlock()
                guard !alreadyDone else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let elapsed = DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds
                    // Sub-millisecond results would read as "0 ms", which looks broken.
                    finish(max(Int(elapsed / 1_000_000), 1))
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)

            queue.asyncAfter(deadline: .now() + timeout) {
                finish(nil)
            }
        }
    }
}
