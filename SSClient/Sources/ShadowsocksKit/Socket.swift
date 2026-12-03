import Foundation
import Darwin

/// Thrown when the peer closed the connection before any byte of a read was received.
public struct EndOfStream: Error {
    public init() {}
}

/// Minimal byte source abstraction so the AEAD codec can be tested without sockets.
public protocol ByteSource {
    func readExactly(_ count: Int) throws -> Data
}

/// A blocking TCP socket wrapper (POSIX).
public final class Socket: ByteSource, @unchecked Sendable {
    public let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(fd: Int32) {
        self.fd = fd
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var noDelay: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &noDelay, socklen_t(MemoryLayout<Int32>.size))

        // Without keepalive a half-open connection (peer vanished without FIN)
        // holds two relay threads forever with no way to notice.
        var keepAlive: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &keepAlive, socklen_t(MemoryLayout<Int32>.size))

        var idle: Int32 = 30
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPALIVE, &idle, socklen_t(MemoryLayout<Int32>.size))

        var interval: Int32 = 10
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &interval, socklen_t(MemoryLayout<Int32>.size))

        var probes: Int32 = 3
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &probes, socklen_t(MemoryLayout<Int32>.size))
    }

    // MARK: - Construction

    public static func connect(host: String, port: UInt16, timeout: TimeInterval? = nil) throws -> Socket {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var result: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, String(port), &hints, &result)
        guard rc == 0, let head = result else {
            throw ShadowsocksError.socket(op: "getaddrinfo(\(host))", code: rc != 0 ? rc : EAI_NONAME)
        }
        defer { freeaddrinfo(head) }

        var lastError: Int32 = ECONNREFUSED
        var pointer: UnsafeMutablePointer<addrinfo>? = head
        while let info = pointer {
            let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd >= 0 {
                if let timeout {
                    setTimeouts(fd: fd, seconds: timeout)
                }
                if Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0 {
                    return Socket(fd: fd)
                }
                lastError = errno
                Darwin.close(fd)
            } else {
                lastError = errno
            }
            pointer = info.pointee.ai_next
        }
        throw ShadowsocksError.socket(op: "connect(\(host):\(port))", code: lastError)
    }

    public static func listen(host: String, port: UInt16, backlog: Int32 = 128) throws -> Socket {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        hints.ai_flags = AI_PASSIVE

        var result: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, String(port), &hints, &result)
        guard rc == 0, let head = result else {
            throw ShadowsocksError.socket(op: "getaddrinfo(\(host))", code: rc != 0 ? rc : EAI_NONAME)
        }
        defer { freeaddrinfo(head) }

        var lastError: Int32 = EADDRINUSE
        var pointer: UnsafeMutablePointer<addrinfo>? = head
        while let info = pointer {
            let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd >= 0 {
                var reuse: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
                if Darwin.bind(fd, info.pointee.ai_addr, info.pointee.ai_addrlen) == 0,
                   Darwin.listen(fd, backlog) == 0 {
                    return Socket(fd: fd)
                }
                lastError = errno
                Darwin.close(fd)
            } else {
                lastError = errno
            }
            pointer = info.pointee.ai_next
        }
        throw ShadowsocksError.socket(op: "listen(\(host):\(port))", code: lastError)
    }

    private static func setTimeouts(fd: Int32, seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, size)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, size)
    }

    public func setReceiveTimeout(_ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    public func accept() throws -> Socket {
        while true {
            let clientFD = Darwin.accept(fd, nil, nil)
            if clientFD >= 0 {
                return Socket(fd: clientFD)
            }
            if errno == EINTR { continue }
            throw ShadowsocksError.socket(op: "accept", code: errno)
        }
    }

    // MARK: - I/O

    public func readExactly(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var buffer = [UInt8](repeating: 0, count: count)
        var received = 0
        while received < count {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                Darwin.recv(fd, raw.baseAddress!.advanced(by: received), count - received, 0)
            }
            if n == 0 {
                if received == 0 { throw EndOfStream() }
                throw ShadowsocksError.socket(op: "recv (truncated)", code: ECONNRESET)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw ShadowsocksError.socket(op: "recv", code: errno)
            }
            received += n
        }
        return Data(buffer)
    }

    /// Reads whatever is available, up to `maxCount`. Returns empty `Data` on EOF.
    public func readSome(maxCount: Int = 65536) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: maxCount)
        while true {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                Darwin.recv(fd, raw.baseAddress!, maxCount, 0)
            }
            if n == 0 { return Data() }
            if n < 0 {
                if errno == EINTR { continue }
                throw ShadowsocksError.socket(op: "recv", code: errno)
            }
            return Data(buffer.prefix(n))
        }
    }

    public func writeAll(_ data: Data) throws {
        guard !data.isEmpty else { return }
        try data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent, 0)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    throw ShadowsocksError.socket(op: "send", code: n < 0 ? errno : EPIPE)
                }
                sent += n
            }
        }
    }

    public func shutdownWrite() {
        _ = Darwin.shutdown(fd, SHUT_WR)
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        _ = Darwin.close(fd)
    }

    deinit {
        close()
    }
}

/// Buffered reader over a `ByteSource`, so protocol handshakes don't lose pipelined bytes.
public final class BufferedReader: ByteSource {
    private let socket: Socket
    private var buffer = Data()

    public init(socket: Socket) {
        self.socket = socket
    }

    public func readExactly(_ count: Int) throws -> Data {
        while buffer.count < count {
            let chunk = try socket.readSome()
            if chunk.isEmpty { throw EndOfStream() }
            buffer.append(chunk)
        }
        let result = Data(buffer.prefix(count))
        buffer.removeFirst(count)
        return result
    }

    /// Returns any bytes already buffered (e.g. pipelined after the handshake).
    public func drainBuffered() -> Data {
        let result = buffer
        buffer.removeAll()
        return result
    }
}
