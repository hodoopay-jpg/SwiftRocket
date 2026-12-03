import Foundation

/// Trojan client: standard TLS, then a plain-text header, then the raw stream.
///
/// ```
/// hex(SHA224(password)) CRLF
/// CMD  ATYP  DST.ADDR  DST.PORT  CRLF
/// payload...
/// ```
///
/// CMD: `0x01` CONNECT. The server replies with nothing — it simply starts relaying.
public final class TrojanConnection: ProxyConnection {
    private let stream: TLSStream

    private init(stream: TLSStream) {
        self.stream = stream
    }

    static func connect(
        host: String,
        port: UInt16,
        password: String,
        serverName: String,
        allowInsecure: Bool,
        target: TargetAddress,
        targetPort: UInt16
    ) throws -> TrojanConnection {
        let stream = try TLSStream(
            host: host,
            port: port,
            options: .init(serverName: serverName, allowInsecure: allowInsecure, alpn: ["http/1.1"])
        )
        try stream.start()

        try stream.write(buildHeader(password: password, target: target, targetPort: targetPort))

        SSLog.debug("trojan connected → \(target):\(targetPort) via \(host):\(port)")

        return TrojanConnection(stream: stream)
    }

    /// Trojan request header, kept separate so it can be unit tested without TLS.
    /// `hex(SHA224(password)) CRLF CMD ATYP ADDR PORT CRLF`
    static func buildHeader(password: String, target: TargetAddress, targetPort: UInt16) throws -> Data {
        var header = Data()
        header.append(contentsOf: Array(sha224Hex(Data(password.utf8)).utf8))
        header.append(contentsOf: Array("\r\n".utf8))
        header.append(0x01) // CONNECT
        header.append(try target.encoded())
        header.append(Data.bigEndianPort(targetPort))
        header.append(contentsOf: Array("\r\n".utf8))
        return header
    }

    public func send(_ data: Data) throws {
        try stream.write(data)
    }

    public func receive() throws -> Data {
        try stream.readSome()
    }

    public func shutdownWrite() {
        // TLS has no half-close; closing is deferred to close().
    }

    public func close() {
        stream.close()
    }
}
