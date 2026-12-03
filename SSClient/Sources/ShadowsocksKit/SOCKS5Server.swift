import Foundation
import Darwin

/// A local SOCKS5 server that forwards every CONNECT through a Shadowsocks server.
public final class SOCKS5Server {
    private let listener: Socket
    private let configuration: ProxyConfiguration
    private let counter: TrafficCounter?
    private let stateLock = NSLock()
    private var stopped = false

    /// Each connection costs two OS threads in the native engine, so an unbounded
    /// accept loop is a denial-of-service waiting to happen. sing-box can afford
    /// unlimited connections because goroutines are cheap; we cannot.
    public static let maxConcurrentConnections = 128
    private let slots = DispatchSemaphore(value: SOCKS5Server.maxConcurrentConnections)

    /// Connections rejected so far because the cap was hit.
    public private(set) var rejectedConnections = 0

    public init(
        bindHost: String,
        bindPort: UInt16,
        configuration: ProxyConfiguration,
        counter: TrafficCounter? = nil
    ) throws {
        self.listener = try Socket.listen(host: bindHost, port: bindPort)
        self.configuration = configuration
        self.counter = counter
    }

    /// The actual bound port (useful when `bindPort` was 0).
    public var boundPort: UInt16 {
        var address = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(listener.fd, sockaddrPointer, &length)
            }
        }
        guard result == 0 else { return 0 }
        return withUnsafeBytes(of: &address) { raw -> UInt16 in
            // Port is the two bytes right after the 2-byte family on Darwin.
            UInt16(raw[2]) << 8 | UInt16(raw[3])
        }
    }

    /// Asking the server to stop closes the listening socket, which makes `run()` return.
    public func stop() {
        stateLock.lock()
        stopped = true
        stateLock.unlock()
        listener.close()
    }

    private var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }

    /// Blocking accept loop. Returns once `stop()` has been called.
    public func run() throws {
        SSLog.debug("SOCKS5 listening on 127.0.0.1:\(boundPort)")
        while !isStopped {
            let client: Socket
            do {
                client = try listener.accept()
            } catch {
                if isStopped { break }
                SSLog.error("accept failed: \(error)")
                usleep(10_000)
                continue
            }
            guard slots.wait(timeout: .now()) == .success else {
                // Shed load rather than spawn unbounded threads.
                stateLock.lock()
                rejectedConnections += 1
                stateLock.unlock()
                SSLog.error("connection limit reached, dropping client")
                client.close()
                continue
            }

            // Deliberately a real Thread, not the GCD pool: handle() blocks in
            // relay()'s group.wait(), and blocking pool threads while waiting on
            // other pool tasks starves the pool and deadlocks.
            let worker = Thread { [weak self] in
                defer { self?.slots.signal() }
                self?.handle(client)
            }
            worker.name = "socks-conn"
            worker.stackSize = 512 * 1024
            worker.start()
        }
    }

    // MARK: - Connection handling

    private func handle(_ client: Socket) {
        defer { client.close() }
        let reader = BufferedReader(socket: client)
        do {
            let target = try negotiate(reader: reader, client: client)
            guard let target else { return }

            let connection = try ProxyClientFactory.connect(
                configuration: configuration,
                target: target.address,
                targetPort: target.port
            )
            defer { connection.close() }
            counter?.connectionOpened()
            defer { counter?.connectionClosed() }

            // Tell the SOCKS client the tunnel is up.
            try client.writeAll(Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))

            // Anything the client pipelined already belongs to the tunnel.
            let leftover = reader.drainBuffered()
            if !leftover.isEmpty {
                try connection.send(leftover)
            }

            relay(client: client, connection: connection)
        } catch is EndOfStream {
            // Client went away mid-handshake; nothing to report.
        } catch {
            SSLog.debug("connection ended: \(error)")
        }
    }

    private struct Target {
        let address: TargetAddress
        let port: UInt16
    }

    /// Performs the SOCKS5 greeting + CONNECT request. Returns `nil` after a failed request reply.
    private func negotiate(reader: BufferedReader, client: Socket) throws -> Target? {
        // Greeting: VER | NMETHODS | METHODS...
        let version = try reader.readExactly(1)[0]
        guard version == 0x05 else {
            throw ShadowsocksError.socksProtocolError("unsupported SOCKS version \(version)")
        }
        let methodCount = Int(try reader.readExactly(1)[0])
        _ = try reader.readExactly(methodCount)

        // No authentication.
        try client.writeAll(Data([0x05, 0x00]))

        // Request: VER | CMD | RSV | ATYP | ADDR | PORT
        let head = try reader.readExactly(3)
        let command = head[1]
        guard command == 0x01 else {
            try client.writeAll(Data([0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            throw ShadowsocksError.unsupportedCommand(command)
        }

        let address = try TargetAddress.read(from: reader)
        let portBytes = try reader.readExactly(2)
        let port = UInt16(portBytes[0]) << 8 | UInt16(portBytes[1])

        SSLog.debug("SOCKS5 CONNECT \(address):\(port)")
        return Target(address: address, port: port)
    }

    // MARK: - Relay

    private func relay(client: Socket, connection: any ProxyConnection) {
        let group = DispatchGroup()
        let counter = self.counter

        // client → remote
        group.enter()
        let upstream = Thread {
            defer { group.leave() }
            do {
                while true {
                    let data = try client.readSome()
                    if data.isEmpty { break }
                    try connection.send(data)
                    counter?.addUp(data.count)
                }
            } catch {
                SSLog.debug("upstream closed: \(error)")
            }
            connection.shutdownWrite()
        }

        // remote → client
        group.enter()
        let downstream = Thread {
            defer { group.leave() }
            do {
                while true {
                    let data = try connection.receive()
                    if data.isEmpty { break }
                    try client.writeAll(data)
                    counter?.addDown(data.count)
                }
            } catch {
                SSLog.debug("downstream closed: \(error)")
            }
            client.shutdownWrite()
        }

        upstream.name = "relay-up"
        upstream.stackSize = 256 * 1024
        downstream.name = "relay-down"
        downstream.stackSize = 256 * 1024
        upstream.start()
        downstream.start()
        group.wait()
    }
}
