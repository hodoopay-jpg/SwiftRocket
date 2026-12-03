import XCTest
@testable import ShadowsocksKit

final class SubscriptionTests: XCTestCase {

    private let sampleLinks = """
    # 我的机场
    ss://YWVzLTI1Ni1nY206dGVzdC1wYXNzd29yZA@1.2.3.4:8388#HK-01
    trojan://secret@example.com:443?sni=cdn.example.com#JP-02
    vless://b831381d-6324-4d53-ad4f-8cda48b30811@5.6.7.8:443?security=tls&sni=a.example.com#US-03
    """

    private let sampleClash = """
    port: 7890
    proxies:
      - name: "香港 01"
        type: ss
        server: 1.2.3.4
        port: 8388
        cipher: aes-256-gcm
        password: pass123
      - name: "日本 VMess"
        type: vmess
        server: 5.6.7.8
        port: 443
        uuid: b831381d-6324-4d53-ad4f-8cda48b30811
        alterId: 0
        cipher: auto
        tls: true
        network: ws
        ws-opts:
          path: /ws
          headers:
            Host: cdn.example.com
    proxy-groups:
      - name: 节点选择
        type: select
        proxies:
          - "香港 01"
    """

    // MARK: - Link parsing

    func testParsesPlainTextLinks() {
        let nodes = SubscriptionService.parse(sampleLinks)
        XCTAssertEqual(nodes.count, 3)
        XCTAssertEqual(nodes[0].name, "HK-01")
        XCTAssertEqual(nodes[1].name, "JP-02")
        XCTAssertEqual(nodes[2].name, "US-03")
        XCTAssertEqual(nodes[0].displayProtocol, "Shadowsocks")
        XCTAssertNotNil(nodes[0].link)
    }

    func testParsesBase64Links() {
        let encoded = Data(sampleLinks.utf8).base64EncodedString()
        XCTAssertEqual(SubscriptionService.parse(encoded).count, 3)
    }

    func testSkipsJunk() {
        let text = """
        # comment
        not a link
        ss://YWVzLTI1Ni1nY206cHc@1.2.3.4:8388#A
        vmess://unsupported
        """
        let nodes = SubscriptionService.parse(text)
        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(nodes[0].name, "A")
    }

    func testEmptyInput() {
        XCTAssertTrue(SubscriptionService.parse("").isEmpty)
        XCTAssertTrue(SubscriptionService.parse("   \n ").isEmpty)
    }

    // MARK: - Clash parsing

    func testParsesClashProxies() {
        let nodes = SubscriptionService.parse(sampleClash)
        XCTAssertEqual(nodes.count, 2, "proxy-groups 不应被当成节点")

        XCTAssertEqual(nodes[0].name, "香港 01")
        XCTAssertEqual(nodes[0].host, "1.2.3.4")
        XCTAssertEqual(nodes[0].port, 8388)

        XCTAssertEqual(nodes[1].name, "日本 VMess")
        XCTAssertEqual(nodes[1].displayProtocol, "VMESS")
        XCTAssertNotNil(nodes[1].outboundJSON)
    }

    func testClashOutboundContents() throws {
        let proxies = ClashImporter.proxies(from: sampleClash)
        XCTAssertEqual(proxies.count, 2)

        let vmess = proxies[1]
        let outbound = try XCTUnwrap(ClashImporter.outbound(vmess))

        XCTAssertEqual(outbound["type"] as? String, "vmess")
        XCTAssertEqual(outbound["server"] as? String, "5.6.7.8")
        XCTAssertEqual(outbound["server_port"] as? Int, 443)
        XCTAssertEqual(outbound["uuid"] as? String, "b831381d-6324-4d53-ad4f-8cda48b30811")

        let transport = try XCTUnwrap(outbound["transport"] as? [String: Any])
        XCTAssertEqual(transport["type"] as? String, "ws")
        XCTAssertEqual(transport["path"] as? String, "/ws")
        XCTAssertEqual((transport["headers"] as? [String: String])?["Host"], "cdn.example.com")

        let tls = try XCTUnwrap(outbound["tls"] as? [String: Any])
        XCTAssertEqual(tls["enabled"] as? Bool, true)
        XCTAssertEqual(tls["server_name"] as? String, "cdn.example.com")
    }

    func testClashUnsupportedTypesAreSkipped() {
        let yaml = """
        proxies:
          - name: SSR节点
            type: ssr
            server: 1.1.1.1
            port: 8388
          - name: 正常节点
            type: trojan
            server: 2.2.2.2
            port: 443
            password: pw
        """
        let nodes = SubscriptionService.parse(yaml)
        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(nodes[0].name, "正常节点")
    }

    func testClashSkipsPluginNodes() throws {
        // SIP003 plugins are not implemented, so such nodes must not be imported.
        let yaml = """
        proxies:
          - name: 带插件
            type: ss
            server: 1.1.1.1
            port: 8388
            cipher: chacha20-ietf-poly1305
            password: pw
            plugin: obfs
            plugin-opts:
              mode: http
          - name: 无插件
            type: ss
            server: 2.2.2.2
            port: 8388
            cipher: aes-256-gcm
            password: pw
        """
        let nodes = SubscriptionService.parse(yaml)
        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(nodes[0].name, "无插件")
    }

    func testBase64WrappedClash() {
        let encoded = Data(sampleClash.utf8).base64EncodedString()
        XCTAssertEqual(SubscriptionService.parse(encoded).count, 2)
    }

    // MARK: - Fetching

    func testFetchDecodesBase64Payload() async throws {
        let encoded = Data(sampleLinks.utf8).base64EncodedString()
        let session = makeSession { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Clash/1.0 (SwiftRocket)")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(encoded.utf8))
        }
        let nodes = try await SubscriptionService.fetch(from: "https://example.com/sub", session: session)
        XCTAssertEqual(nodes.count, 3)
    }

    func testFetchSurfacesHTTPErrors() async {
        let session = makeSession { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }
        do {
            _ = try await SubscriptionService.fetch(from: "https://example.com/sub", session: session)
            XCTFail("应当抛错")
        } catch let error as SubscriptionService.FetchError {
            guard case .badResponse(let code) = error else { return XCTFail("错误类型不对: \(error)") }
            XCTAssertEqual(code, 403)
        } catch {
            XCTFail("错误类型不对: \(error)")
        }
    }

    func testFetchRejectsBadURL() async {
        do {
            _ = try await SubscriptionService.fetch(from: "not a url")
            XCTFail("应当抛错")
        } catch is SubscriptionService.FetchError {
        } catch {
            XCTFail("错误类型不对: \(error)")
        }
    }

    func testFetchRejectsEmptyPayload() async {
        let session = makeSession { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("no links here".utf8))
        }
        do {
            _ = try await SubscriptionService.fetch(from: "https://example.com/sub", session: session)
            XCTFail("应当抛错")
        } catch let error as SubscriptionService.FetchError {
            guard case .empty = error else { return XCTFail("错误类型不对: \(error)") }
        } catch {
            XCTFail("错误类型不对: \(error)")
        }
    }

    // MARK: - Helpers

    private func makeSession(
        handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)
    ) -> URLSession {
        StubURLProtocol.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }
}

// MARK: - YAML

final class YAMLTests: XCTestCase {

    func testParsesNestedMap() {
        let yaml = """
        a:
          b: 1
          c:
            d: two
        """
        let value = YAML.parse(yaml)
        XCTAssertEqual(value?["a"]?["b"]?.string, "1")
        XCTAssertEqual(value?["a"]?["c"]?["d"]?.string, "two")
    }

    func testParsesFlowMap() {
        let yaml = """
        options: {path: /ws, Host: cdn.example.com}
        """
        let value = YAML.parse(yaml)
        XCTAssertEqual(value?["options"]?["path"]?.string, "/ws")
        XCTAssertEqual(value?["options"]?["Host"]?.string, "cdn.example.com")
    }

    func testIgnoresCommentsAndQuotes() {
        let yaml = """
        # 顶部注释
        name: "香港 #1"   # 行尾注释
        value: 'a: b'
        """
        let value = YAML.parse(yaml)
        XCTAssertEqual(value?["name"]?.string, "香港 #1")
        XCTAssertEqual(value?["value"]?.string, "a: b")
    }

    func testParsesSequenceOfMaps() {
        let yaml = """
        list:
          - name: a
            port: 1
          - name: b
            port: 2
        """
        guard case .list(let items)? = YAML.parse(yaml)?["list"] else {
            return XCTFail("应为列表")
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1]["name"]?.string, "b")
    }

    func testDeeplyNestedDocumentDoesNotCrash() {
        // 订阅内容不可信，深层嵌套不能把栈打爆。
        var lines: [String] = []
        for depth in 0..<500 {
            lines.append(String(repeating: "  ", count: depth) + "k\(depth):")
        }
        lines.append(String(repeating: "  ", count: 500) + "value: 1")

        // 不要求解析成功，只要求不崩溃、能返回。
        _ = YAML.parse(lines.joined(separator: "\n"))
        XCTAssertTrue(true)
    }

    func testFlattenedPaths() {
        let yaml = """
        ws-opts:
          path: /ws
          headers:
            Host: cdn.example.com
        """
        let flat = YAML.parse(yaml)?.flattened() ?? [:]
        XCTAssertEqual(flat["ws-opts.path"], "/ws")
        XCTAssertEqual(flat["ws-opts.headers.Host"], "cdn.example.com")
    }
}

// MARK: - Stub networking

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
