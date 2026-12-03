import XCTest
@testable import ShadowsocksKit

final class ProtocolTests: XCTestCase {

    // MARK: - SHA-224 (Trojan authenticator)

    func testSHA224MatchesNISTVector() {
        XCTAssertEqual(
            sha224Hex(Data("abc".utf8)),
            "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7"
        )
    }

    // MARK: - Trojan header

    func testTrojanHeaderLayout() throws {
        let header = try TrojanConnection.buildHeader(
            password: "password",
            target: .ipv4("1.2.3.4"),
            targetPort: 80
        )

        var expected = Data()
        expected.append(contentsOf: Array("d63dc919e201d7bc4c825630d2cf25fdc93d4b2f0d46706d29038d01".utf8))
        expected.append(contentsOf: Array("\r\n".utf8))
        expected.append(0x01)                     // CONNECT
        expected.append(contentsOf: [0x01, 1, 2, 3, 4])  // ATYP=IPv4 + address
        expected.append(contentsOf: [0x00, 0x50]) // port 80
        expected.append(contentsOf: Array("\r\n".utf8))

        XCTAssertEqual(header, expected)
        // 56 hex chars + CRLF + CMD + ATYP + 4 + PORT + CRLF
        XCTAssertEqual(header.count, 56 + 2 + 1 + 1 + 4 + 2 + 2)
    }

    func testTrojanHeaderWithDomainTarget() throws {
        let header = try TrojanConnection.buildHeader(
            password: "pw",
            target: .domain("example.com"),
            targetPort: 443
        )
        let suffix = Data([0x01, 0x03, 11] + Array("example.com".utf8) + [0x01, 0xBB] + Array("\r\n".utf8))
        XCTAssertTrue(header.suffix(suffix.count) == suffix)
    }

    // MARK: - VLESS UUID

    func testVLESSUUIDParsing() throws {
        let bytes = try VLESSConnection.uuidBytes("b831381d-6324-4d53-ad4f-8cda48b30811")
        XCTAssertEqual(bytes.count, 16)
        XCTAssertEqual(bytes, [
            0xb8, 0x31, 0x38, 0x1d, 0x63, 0x24, 0x4d, 0x53,
            0xad, 0x4f, 0x8c, 0xda, 0x48, 0xb3, 0x08, 0x11,
        ])
    }

    func testVLESSRejectsBadUUID() {
        XCTAssertThrowsError(try VLESSConnection.uuidBytes("not-a-uuid"))
        XCTAssertThrowsError(try VLESSConnection.uuidBytes("b831381d-6324-4d53-ad4f-8cda48b3081"))
    }

    // MARK: - Node links

    func testTrojanLink() throws {
        let link = try NodeLinkParser.parse(
            "trojan://secret%40pass@example.com:443?sni=cdn.example.com&allowInsecure=1#%E9%A6%99%E6%B8%AF"
        )
        XCTAssertEqual(link.host, "example.com")
        XCTAssertEqual(link.port, 443)
        XCTAssertEqual(link.name, "香港")
        guard case .trojan(let password, let sni, let insecure) = link.protocolType else {
            return XCTFail("expected trojan")
        }
        XCTAssertEqual(password, "secret@pass")   // percent-decoded
        XCTAssertEqual(sni, "cdn.example.com")
        XCTAssertTrue(insecure)
    }

    func testVLESSLink() throws {
        let link = try NodeLinkParser.parse(
            "vless://b831381d-6324-4d53-ad4f-8cda48b30811@1.2.3.4:443?encryption=none&security=tls&type=tcp&sni=a.example.com#Node"
        )
        XCTAssertEqual(link.host, "1.2.3.4")
        XCTAssertEqual(link.port, 443)
        guard case .vless(let uuid, let sni, let insecure) = link.protocolType else {
            return XCTFail("expected vless")
        }
        XCTAssertEqual(uuid, "b831381d-6324-4d53-ad4f-8cda48b30811")
        XCTAssertEqual(sni, "a.example.com")
        XCTAssertFalse(insecure)
    }

    func testVLESSRejectsUnsupportedTransport() {
        XCTAssertThrowsError(
            try NodeLinkParser.parse("vless://b831381d-6324-4d53-ad4f-8cda48b30811@h:443?type=ws#X")
        )
    }

    func testShadowsocksLinkStillParses() throws {
        let link = try NodeLinkParser.parse(
            "ss://YWVzLTI1Ni1nY206dGVzdC1wYXNzd29yZA@1.2.3.4:8388#SS"
        )
        guard case .shadowsocks(let password, let method) = link.protocolType else {
            return XCTFail("expected shadowsocks")
        }
        XCTAssertEqual(password, "test-password")
        XCTAssertEqual(method, .aes256gcm)
    }

    func testUnsupportedSchemeRejected() {
        XCTAssertThrowsError(try NodeLinkParser.parse("vmess://something"))
    }
}
