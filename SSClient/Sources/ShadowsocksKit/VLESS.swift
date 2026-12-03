import Foundation

/// VLESS client over plain TLS (no REALITY / XTLS).
///
/// Request:
/// ```
/// Version(0)  UUID(16)  AddonsLen(0)  CMD(1)  Port(2)  ATYP  ADDR  payload...
/// ```
/// Response:
/// ```
/// Version(1)  AddonsLen(1)  Addons(N)  payload...
/// ```
///
/// The response header must be stripped before the caller sees anything, and it
/// may arrive split across arbitrary TCP segments, so it is parsed incrementally.
public final class VLESSConnection: ProxyConnection {
    private let stream: TLSStream

    private var headerBuffer = Data()
    private var headerConsumed = false

    private init(stream: TLSStream) {
        self.stream = stream
    }

    static func connect(
        host: String,
        port: UInt16,
        uuid: String,
        serverName: String,
        allowInsecure: Bool,
        target: TargetAddress,
        targetPort: UInt16
    ) throws -> VLESSConnection {
        let stream = try TLSStream(
            host: host,
            port: port,
            options: .init(serverName: serverName, allowInsecure: allowInsecure, alpn: ["h2", "http/1.1"])
        )
        try stream.start()

        var header = Data()
        header.append(0x00)                                  // version
        header.append(contentsOf: try uuidBytes(uuid))       // 16-byte UUID
        header.append(0x00)                                  // addon length
        header.append(0x01)                                  // command: TCP
        header.append(Data.bigEndianPort(targetPort))
        header.append(try target.encoded())

        try stream.write(header)

        SSLog.debug("vless connected → \(target):\(targetPort) via \(host):\(port)")

        return VLESSConnection(stream: stream)
    }

    public func send(_ data: Data) throws {
        try stream.write(data)
    }

    public func receive() throws -> Data {
        while !headerConsumed {
            let chunk = try stream.readSome()
            if chunk.isEmpty { return Data() }
            headerBuffer.append(chunk)

            guard headerBuffer.count >= 2 else { continue }
            let addonLength = Int(headerBuffer[headerBuffer.startIndex + 1])
            let headerLength = 2 + addonLength
            guard headerBuffer.count >= headerLength else { continue }

            let payload = Data(headerBuffer.dropFirst(headerLength))
            headerBuffer.removeAll()
            headerConsumed = true

            if !payload.isEmpty { return payload }
        }
        return try stream.readSome()
    }

    public func shutdownWrite() {
        // TLS has no half-close.
    }

    public func close() {
        stream.close()
    }

    // MARK: - UUID

    static func uuidBytes(_ text: String) throws -> [UInt8] {
        let hex = text.replacingOccurrences(of: "-", with: "").lowercased()
        guard hex.count == 32 else {
            throw ShadowsocksError.malformedAddress
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else {
                throw ShadowsocksError.malformedAddress
            }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}
