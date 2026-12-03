import Foundation

/// Which proxy protocol is spoken to the remote server.
public enum ProxyProtocol: Sendable, Equatable {
    case shadowsocks(password: String, method: CipherMethod)
    case trojan(password: String, sni: String?, allowInsecure: Bool)
    case vless(uuid: String, sni: String?, allowInsecure: Bool)

    public var displayName: String {
        switch self {
        case .shadowsocks: return "Shadowsocks"
        case .trojan: return "Trojan"
        case .vless: return "VLESS"
        }
    }
}

/// Everything needed to reach and authenticate against one remote node.
public struct ProxyConfiguration: Sendable {
    public let host: String
    public let port: UInt16
    public let protocolType: ProxyProtocol

    public init(host: String, port: UInt16, protocolType: ProxyProtocol) {
        self.host = host
        self.port = port
        self.protocolType = protocolType
    }
}

/// A tunnel to the remote server that carries a raw byte stream.
///
/// Every protocol (Shadowsocks, Trojan, VLESS) reduces to:
///   1. connect (plain TCP, or TLS for Trojan/VLESS)
///   2. send a protocol-specific header describing the target
///   3. exchange raw bytes
public protocol ProxyConnection: AnyObject {
    func send(_ data: Data) throws
    /// Returns empty `Data` once the remote side has closed the stream.
    func receive() throws -> Data
    func shutdownWrite()
    func close()
}

public enum ProxyClientFactory {
    public static func connect(
        configuration: ProxyConfiguration,
        target: TargetAddress,
        targetPort: UInt16
    ) throws -> any ProxyConnection {
        switch configuration.protocolType {
        case .shadowsocks(let password, let method):
            let server = ShadowsocksServer(
                host: configuration.host,
                port: configuration.port,
                password: password,
                method: method
            )
            return try ShadowsocksTCPConnection.connect(
                server: server,
                target: target,
                targetPort: targetPort
            )

        case .trojan(let password, let sni, let allowInsecure):
            return try TrojanConnection.connect(
                host: configuration.host,
                port: configuration.port,
                password: password,
                serverName: sni ?? configuration.host,
                allowInsecure: allowInsecure,
                target: target,
                targetPort: targetPort
            )

        case .vless(let uuid, let sni, let allowInsecure):
            return try VLESSConnection.connect(
                host: configuration.host,
                port: configuration.port,
                uuid: uuid,
                serverName: sni ?? configuration.host,
                allowInsecure: allowInsecure,
                target: target,
                targetPort: targetPort
            )
        }
    }
}

// MARK: - Shared header helpers

extension Data {
    static func bigEndianPort(_ port: UInt16) -> Data {
        var value = port.bigEndian
        // Explicit module qualification: inside a Data extension, the bare name
        // resolves to Data.withUnsafeBytes(_:) instead of the global function.
        return Swift.withUnsafeBytes(of: &value) { Data($0) }
    }
}
