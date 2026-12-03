import Foundation

// MARK: - Logging

public enum SSLog {
    nonisolated(unsafe) public static var enabled = false

    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    public static func debug(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        print("[\(formatter.string(from: Date()))] \(message())")
    }

    public static func error(_ message: String) {
        print("[\(formatter.string(from: Date()))] ERROR \(message)")
    }
}

// MARK: - Server configuration

public struct ShadowsocksServer: Sendable {
    public let host: String
    public let port: UInt16
    public let password: String
    public let method: CipherMethod

    public init(host: String, port: UInt16, password: String, method: CipherMethod) {
        self.host = host
        self.port = port
        self.password = password
        self.method = method
    }

    /// Master key derived from the password via `EVP_BytesToKey`.
    public var masterKey: Data {
        deriveMasterKey(password: password, keyLength: method.keySize)
    }
}

// MARK: - TCP connection

/// An established Shadowsocks TCP tunnel to the remote server.
///
/// Wire format (client side):
///   1. client sends `salt` in the clear
///   2. client sends the target address header, AEAD-encrypted
///   3. both directions exchange AEAD chunks
///
/// The server's own salt arrives as the first `saltSize` bytes of its response stream.
public final class ShadowsocksTCPConnection: ProxyConnection {
    private let socket: Socket
    private let method: CipherMethod
    private let masterKey: Data
    private let encryptor: ChunkEncryptor

    private var decryptor: ChunkDecryptor?
    private var remoteSaltRead = false

    private init(socket: Socket, method: CipherMethod, masterKey: Data, encryptor: ChunkEncryptor) {
        self.socket = socket
        self.method = method
        self.masterKey = masterKey
        self.encryptor = encryptor
    }

    /// Connects to the Shadowsocks server and sends the encrypted target header.
    public static func connect(
        server: ShadowsocksServer,
        target: TargetAddress,
        targetPort: UInt16,
        timeout: TimeInterval? = 30
    ) throws -> ShadowsocksTCPConnection {
        let socket = try Socket.connect(host: server.host, port: server.port, timeout: timeout)

        let salt = randomBytes(server.method.saltSize)
        let encryptor = try ChunkEncryptor(
            masterKey: server.masterKey,
            salt: salt,
            method: server.method
        )

        // 1. Salt goes out in the clear.
        try socket.writeAll(salt)

        // 2. Encrypted target header, as the first chunk.
        let header = try target.encodedWithPort(targetPort)
        try socket.writeAll(try encryptor.encrypt(header))

        SSLog.debug("connected to \(server.host):\(server.port) → \(target):\(targetPort)")

        return ShadowsocksTCPConnection(
            socket: socket,
            method: server.method,
            masterKey: server.masterKey,
            encryptor: encryptor
        )
    }

    public func send(_ data: Data) throws {
        guard !data.isEmpty else { return }
        try socket.writeAll(try encryptor.encrypt(data))
    }

    /// Returns empty `Data` once the peer has closed the stream.
    public func receive() throws -> Data {
        if !remoteSaltRead {
            let salt = try socket.readExactly(method.saltSize)
            decryptor = try ChunkDecryptor(masterKey: masterKey, salt: salt, method: method)
            remoteSaltRead = true
        }
        guard let decryptor else { return Data() }
        guard let payload = try decryptor.decryptChunk(from: socket) else {
            return Data()
        }
        return payload
    }

    public func shutdownWrite() {
        socket.shutdownWrite()
    }

    public func close() {
        socket.close()
    }
}
