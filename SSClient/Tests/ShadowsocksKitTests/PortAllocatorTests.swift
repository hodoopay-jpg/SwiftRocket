import XCTest
@testable import ShadowsocksKit

final class PortAllocatorTests: XCTestCase {

    func testFreePortIsBindable() {
        // 49152 以上是动态端口段，测试机基本不会占用。
        let port: UInt16 = 55831
        XCTAssertTrue(PortAllocator.isBindable(port))
        XCTAssertEqual(PortAllocator.findAvailable(startingAt: port), port)
    }

    func testSkipsOccupiedPort() throws {
        let occupied: UInt16 = 55832
        let listener = try Socket.listen(host: "127.0.0.1", port: occupied)
        defer { listener.close() }

        XCTAssertFalse(PortAllocator.isBindable(occupied), "已监听的端口不应判为可用")

        let found = PortAllocator.findAvailable(startingAt: occupied)
        XCTAssertNotNil(found)
        XCTAssertGreaterThan(found!, occupied, "应顺延到下一个端口")
    }

    func testReturnsNilWhenAllCandidatesUnusable() {
        // attempts=0 时没有候选，应返回 nil 而不是崩溃。
        XCTAssertNil(PortAllocator.findAvailable(startingAt: 55833, attempts: 0))
    }

    func testIgnoresPrivilegedPorts() {
        // 从 1 开始且只看两个候选（1、2）时，都应被特权端口规则跳过。
        XCTAssertNil(PortAllocator.findAvailable(startingAt: 1, attempts: 2))
    }
}
