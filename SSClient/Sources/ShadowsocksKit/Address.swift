import Foundation
import Darwin

/// A target destination, encoded identically in SOCKS5 and in the Shadowsocks address header.
public enum TargetAddress: Equatable, CustomStringConvertible {
    case ipv4(String)
    case domain(String)
    case ipv6(String)

    public var host: String {
        switch self {
        case .ipv4(let host), .domain(let host), .ipv6(let host): return host
        }
    }

    public var description: String { host }

    private enum AddressType: UInt8 {
        case ipv4 = 0x01
        case domain = 0x03
        case ipv6 = 0x04
    }

    /// Serialized as `[ATYP][ADDR]`; the 2-byte big-endian port is appended by the caller.
    public func encoded() throws -> Data {
        switch self {
        case .ipv4(let host):
            var address = in_addr()
            guard inet_pton(AF_INET, host, &address) == 1 else {
                throw ShadowsocksError.malformedAddress
            }
            var bytes = [UInt8](repeating: 0, count: 4)
            withUnsafeBytes(of: address) { raw in
                for i in 0..<4 { bytes[i] = raw[i] }
            }
            return Data([AddressType.ipv4.rawValue] + bytes)

        case .ipv6(let host):
            var address = in6_addr()
            guard inet_pton(AF_INET6, host, &address) == 1 else {
                throw ShadowsocksError.malformedAddress
            }
            var bytes = [UInt8](repeating: 0, count: 16)
            withUnsafeBytes(of: address) { raw in
                for i in 0..<16 { bytes[i] = raw[i] }
            }
            return Data([AddressType.ipv6.rawValue] + bytes)

        case .domain(let host):
            let utf8 = Data(host.utf8)
            guard utf8.count <= 255 else { throw ShadowsocksError.malformedAddress }
            return Data([AddressType.domain.rawValue, UInt8(utf8.count)]) + utf8
        }
    }

    /// Reads an address (type byte + body) from a stream.
    public static func read(from source: some ByteSource) throws -> TargetAddress {
        let typeByte = try source.readExactly(1)[0]
        guard let type = AddressType(rawValue: typeByte) else {
            throw ShadowsocksError.unsupportedAddressType(typeByte)
        }
        switch type {
        case .ipv4:
            let bytes = try source.readExactly(4)
            return .ipv4(bytes.map(String.init).joined(separator: "."))
        case .ipv6:
            let bytes = try source.readExactly(16)
            var address = in6_addr()
            withUnsafeMutableBytes(of: &address) { raw in
                raw.copyBytes(from: bytes)
            }
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            inet_ntop(AF_INET6, &address, &buffer, socklen_t(INET6_ADDRSTRLEN))
            return .ipv6(String(cString: buffer))
        case .domain:
            let length = Int(try source.readExactly(1)[0])
            guard length > 0 else { throw ShadowsocksError.malformedAddress }
            let bytes = try source.readExactly(length)
            guard let host = String(data: bytes, encoding: .utf8) else {
                throw ShadowsocksError.malformedAddress
            }
            return .domain(host)
        }
    }

    /// `[ATYP][ADDR][PORT]` as used in the Shadowsocks TCP header.
    public func encodedWithPort(_ port: UInt16) throws -> Data {
        var bigEndianPort = port.bigEndian
        let portData = withUnsafeBytes(of: &bigEndianPort) { Data($0) }
        return try encoded() + portData
    }

    /// Best-effort classification of a hostname string.
    public static func parse(host: String) -> TargetAddress {
        if host.contains(":") { return .ipv6(host) }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) {
            return .ipv4(host)
        }
        return .domain(host)
    }
}
