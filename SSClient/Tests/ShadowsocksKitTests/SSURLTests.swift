import XCTest
@testable import ShadowsocksKit

final class SSURLTests: XCTestCase {

    func testSIP002Link() throws {
        let url = try SSURLParser.parse(
            "ss://YWVzLTI1Ni1nY206dGVzdC1wYXNzd29yZA@1.2.3.4:8388#%E6%88%91%E7%9A%84%E8%8A%82%E7%82%B9"
        )
        XCTAssertEqual(url.host, "1.2.3.4")
        XCTAssertEqual(url.port, 8388)
        XCTAssertEqual(url.method, .aes256gcm)
        XCTAssertEqual(url.password, "test-password")
        XCTAssertEqual(url.name, "我的节点")
    }

    func testLegacyBase64Link() throws {
        let url = try SSURLParser.parse(
            "ss://Y2hhY2hhMjAtaWV0Zi1wb2x5MTMwNTpwQHNzOncwcmRAZXhhbXBsZS5jb206ODM4OA#Legacy"
        )
        XCTAssertEqual(url.host, "example.com")
        XCTAssertEqual(url.port, 8388)
        XCTAssertEqual(url.method, .chacha20ietf)
        // Password containing both ':' and '@' must survive intact.
        XCTAssertEqual(url.password, "p@ss:w0rd")
        XCTAssertEqual(url.name, "Legacy")
    }

    func testPlainCredentialsLink() throws {
        let url = try SSURLParser.parse("ss://aes-128-gcm:secret@example.org:443")
        XCTAssertEqual(url.host, "example.org")
        XCTAssertEqual(url.port, 443)
        XCTAssertEqual(url.method, .aes128gcm)
        XCTAssertEqual(url.password, "secret")
        XCTAssertNil(url.name)
    }

    func testPluginQueryIsParsedOut() throws {
        let url = try SSURLParser.parse(
            "ss://YWVzLTI1Ni1nY206dGVzdC1wYXNzd29yZA@1.2.3.4:8388/?plugin=obfs-local%3Bobfs%3Dhttp#WithPlugin"
        )
        XCTAssertEqual(url.host, "1.2.3.4")
        XCTAssertEqual(url.plugin, "obfs-local;obfs=http")
    }

    func testIPv6Link() throws {
        let url = try SSURLParser.parse(
            "ss://YWVzLTEyOC1nY206c2VjcmV0@[2001:db8::1]:8388#V6"
        )
        XCTAssertEqual(url.host, "2001:db8::1")
        XCTAssertEqual(url.port, 8388)
        XCTAssertEqual(url.method, .aes128gcm)
    }

    func testRejectsInvalidLinks() {
        XCTAssertThrowsError(try SSURLParser.parse("http://example.com"))
        XCTAssertThrowsError(try SSURLParser.parse("ss://!!!notbase64!!!@host:8388"))
        XCTAssertThrowsError(try SSURLParser.parse("ss://YWVzLTI1Ni1nY206cHc@host:0"))
        XCTAssertThrowsError(try SSURLParser.parse("ss://" + Data("des-cbc:pass".utf8).base64EncodedString() + "@h:1"))
    }

    func testTrafficCounter() {
        let counter = TrafficCounter()
        counter.connectionOpened()
        counter.addUp(100)
        counter.addDown(250)
        counter.connectionOpened()

        let snapshot = counter.snapshot
        XCTAssertEqual(snapshot.bytesUp, 100)
        XCTAssertEqual(snapshot.bytesDown, 250)
        XCTAssertEqual(snapshot.activeConnections, 2)
        XCTAssertEqual(snapshot.totalConnections, 2)

        counter.connectionClosed()
        XCTAssertEqual(counter.snapshot.activeConnections, 1)

        counter.reset()
        XCTAssertEqual(counter.snapshot.bytesUp, 0)
        XCTAssertEqual(counter.snapshot.bytesDown, 0)
    }
}
