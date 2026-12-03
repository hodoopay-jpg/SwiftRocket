import Foundation

/// Thread-safe traffic accounting shared between the proxy engine and the UI.
public final class TrafficCounter: @unchecked Sendable {
    public struct Snapshot: Sendable, Equatable {
        public let bytesUp: Int
        public let bytesDown: Int
        public let activeConnections: Int
        public let totalConnections: Int
    }

    private let lock = NSLock()
    private var up = 0
    private var down = 0
    private var active = 0
    private var total = 0

    public init() {}

    public func addUp(_ count: Int) {
        guard count > 0 else { return }
        lock.lock(); up &+= count; lock.unlock()
    }

    public func addDown(_ count: Int) {
        guard count > 0 else { return }
        lock.lock(); down &+= count; lock.unlock()
    }

    public func connectionOpened() {
        lock.lock(); active += 1; total += 1; lock.unlock()
    }

    public func connectionClosed() {
        lock.lock(); active = max(0, active - 1); lock.unlock()
    }

    public func reset() {
        lock.lock(); up = 0; down = 0; total = 0; lock.unlock()
    }

    public var snapshot: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(bytesUp: up, bytesDown: down, activeConnections: active, totalConnections: total)
    }
}
