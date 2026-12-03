import Foundation
import Darwin

/// Finds a loopback port that can actually be bound.
///
/// A proxy client should never ask the user to pick a port: 1080 is frequently
/// already taken (another proxy, a dev tool, a previous run that did not exit
/// cleanly). Instead we quietly walk forward until we find one that works and
/// report the port we actually got.
public enum PortAllocator {

    /// Preferred port first, then the following ones.
    public static func findAvailable(startingAt preferred: UInt16, attempts: Int = 20) -> UInt16? {
        for offset in 0..<attempts {
            let candidate = preferred &+ UInt16(offset)
            // Wrapping past 65535 is not useful, and ports below 1024 need root.
            if candidate < 1024 { continue }
            if isBindable(candidate) { return candidate }
        }
        return nil
    }

    /// True when a listener could be created on 127.0.0.1:port right now.
    public static func isBindable(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        // SO_REUSEADDR lets us take a port stuck in TIME_WAIT while still
        // refusing one that has an active listener.
        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse,
                   socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }
}
