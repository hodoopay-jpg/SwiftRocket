import Foundation
import Network
import Security

/// A blocking byte stream over a TLS connection, built on Network.framework.
///
/// Network.framework is callback-based; this wrapper exposes `read`/`write` that
/// block the calling thread so the proxy engine can stay a simple, synchronous
/// state machine.
public final class TLSStream: @unchecked Sendable {
    public struct Options {
        public var serverName: String
        public var allowInsecure: Bool
        public var alpn: [String]

        public init(serverName: String, allowInsecure: Bool = false, alpn: [String] = ["http/1.1"]) {
            self.serverName = serverName
            self.allowInsecure = allowInsecure
            self.alpn = alpn
        }
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "org.swiftrocket.tls")

    private let lock = NSLock()
    private var buffer = Data()
    private var ready = false
    private var eof = false
    private var failure: (any Error)?
    private var drained = false
    /// Set when the buffer grows past the high-water mark; reading resumes the
    /// receive loop once it drains below the low-water mark.
    private var paused = false

    private static let highWaterMark = 4 * 1024 * 1024
    private static let lowWaterMark = 1 * 1024 * 1024

    private let readable = DispatchSemaphore(value: 0)

    private let host: String
    private let port: UInt16

    public init(host: String, port: UInt16, options: Options) throws {
        self.host = host
        self.port = port

        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions

        sec_protocol_options_set_tls_server_name(secOptions, options.serverName)

        for proto in options.alpn {
            sec_protocol_options_add_tls_application_protocol(secOptions, proto)
        }

        if options.allowInsecure {
            sec_protocol_options_set_verify_block(secOptions, { _, _, complete in
                complete(true)
            }, queue)
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.connectionTimeout = 15

        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        parameters.allowLocalEndpointReuse = true

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ShadowsocksError.socket(op: "tls(endpoint)", code: EINVAL)
        }

        self.connection = NWConnection(
            to: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            using: parameters
        )
    }

    // MARK: - Lifecycle

    public func start(timeout: TimeInterval = 15) throws {
        let readySemaphore = DispatchSemaphore(value: 0)
        let startLock = NSLock()
        var startFailure: (any Error)?

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lock.lock()
                self.ready = true
                self.lock.unlock()
                readySemaphore.signal()
                self.receiveLoop()
            case .failed(let error):
                startLock.lock()
                startFailure = error
                startLock.unlock()
                self.fail(error)
                readySemaphore.signal()
            case .cancelled:
                readySemaphore.signal()
            default:
                break
            }
        }

        connection.start(queue: queue)

        if readySemaphore.wait(timeout: .now() + timeout) == .timedOut {
            connection.cancel()
            throw ShadowsocksError.socket(op: "tls handshake \(host):\(port)", code: ETIMEDOUT)
        }

        startLock.lock()
        let failure = startFailure
        startLock.unlock()
        if let failure { throw failure }

        lock.lock()
        let isReady = ready
        let currentFailure = self.failure
        lock.unlock()

        if let currentFailure { throw currentFailure }
        guard isReady else {
            throw ShadowsocksError.socket(op: "tls handshake \(host):\(port)", code: ECONNREFUSED)
        }
    }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            self.lock.lock()
            if let data, !data.isEmpty {
                self.buffer.append(data)
            }
            if let error, self.failure == nil {
                self.failure = error
            }
            if isComplete {
                self.eof = true
            }
            let overflow = self.buffer.count >= Self.highWaterMark
            if overflow { self.paused = true }
            self.lock.unlock()

            self.readable.signal()

            if error == nil && !isComplete && !overflow {
                self.receiveLoop()
            }
        }
    }

    private func fail(_ error: any Error) {
        lock.lock()
        if failure == nil { failure = error }
        lock.unlock()
        readable.signal()
    }

    // MARK: - I/O

    public func readSome() throws -> Data {
        while true {
            lock.lock()
            // Discard a protocol response header before the caller sees any bytes.
            if pendingHeaderSkip > 0, !buffer.isEmpty {
                let skip = min(pendingHeaderSkip, buffer.count)
                buffer.removeFirst(skip)
                pendingHeaderSkip -= skip
            }
            if !buffer.isEmpty {
                let chunk = buffer
                buffer.removeAll(keepingCapacity: true)
                let shouldResume = paused && buffer.count < Self.lowWaterMark
                if shouldResume { paused = false }
                lock.unlock()
                if shouldResume { receiveLoop() }
                return chunk
            }

            let finished = eof || failure != nil
            let error = failure
            lock.unlock()

            if finished {
                if let error { throw error }
                return Data()
            }

            if readable.wait(timeout: .now() + 300) == .timedOut {
                throw ShadowsocksError.socket(op: "tls read timeout", code: ETIMEDOUT)
            }
        }
    }

    /// Bytes to silently discard from the head of the inbound stream (VLESS response header).
    private var pendingHeaderSkip = 0

    public func skipInboundHeader(bytes: Int) {
        lock.lock()
        pendingHeaderSkip += bytes
        lock.unlock()
    }

    public func write(_ data: Data) throws {
        guard !data.isEmpty else { return }

        let semaphore = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        var sendError: (any Error)?

        connection.send(content: data, completion: .contentProcessed { error in
            if let error {
                resultLock.lock()
                sendError = error
                resultLock.unlock()
            }
            semaphore.signal()
        })

        if semaphore.wait(timeout: .now() + 60) == .timedOut {
            throw ShadowsocksError.socket(op: "tls write timeout", code: ETIMEDOUT)
        }

        resultLock.lock()
        let error = sendError
        resultLock.unlock()
        if let error { throw error }
    }

    public func close() {
        connection.cancel()
    }
}
