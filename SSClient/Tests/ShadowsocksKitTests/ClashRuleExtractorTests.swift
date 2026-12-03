import XCTest
@testable import ShadowsocksKit

final class ClashRuleExtractorTests: XCTestCase {

    private let yaml = """
    proxies:
      - name: A
        type: ss
        server: 1.2.3.4
        port: 8388
        cipher: aes-256-gcm
        password: pw
    rules:
      - DOMAIN-SUFFIX,baidu.com,DIRECT
      - DOMAIN,exact.example.com,DIRECT
      - DOMAIN-KEYWORD,google,DIRECT
      - IP-CIDR,192.168.0.0/16,DIRECT
      - IP-CIDR6,2001:db8::/32,DIRECT
      - DOMAIN-SUFFIX,blocked.com,REJECT
      - DOMAIN-SUFFIX,proxied.com,Proxy
      - GEOIP,CN,DIRECT
      - GEOSITE,cn,DIRECT
      - RULE-SET,some-set,DIRECT
      - PROCESS-NAME,Telegram,DIRECT
      - MATCH,DIRECT
      - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
    """

    func testExtractsSupportedMatchers() {
        let rules = ClashRuleExtractor.extract(from: yaml)
        XCTAssertTrue(rules.contains("domain_suffix,baidu.com"))
        XCTAssertTrue(rules.contains("domain,exact.example.com"))
        XCTAssertTrue(rules.contains("domain_keyword,google"))
        XCTAssertTrue(rules.contains("ip_cidr,192.168.0.0/16"))
        XCTAssertTrue(rules.contains("ip_cidr,2001:db8::/32"))
        // Trailing "no-resolve" must not break the value.
        XCTAssertTrue(rules.contains("ip_cidr,10.0.0.0/8"))
    }

    func testSkipsRulesThatCannotBeExpressed() {
        let rules = ClashRuleExtractor.extract(from: yaml)
        XCTAssertEqual(rules.count, 6, "只应保留 6 条：3 个域名类 + 3 个 IP 类，实际得到 \(rules)")

        for skipped in ["geoip", "geosite", "rule", "process", "match"] {
            XCTAssertFalse(rules.contains { $0.contains(skipped) }, "不应包含 \(skipped)")
        }
        // REJECT 与代理指向的规则都要丢掉。
        XCTAssertFalse(rules.contains { $0.contains("blocked.com") })
        XCTAssertFalse(rules.contains { $0.contains("proxied.com") })
    }

    func testDeduplicates() {
        let duplicated = """
        rules:
          - DOMAIN-SUFFIX,a.com,DIRECT
          - DOMAIN-SUFFIX,a.com,DIRECT
          - DOMAIN-SUFFIX,b.com,DIRECT
        """
        XCTAssertEqual(ClashRuleExtractor.extract(from: duplicated).count, 2)
    }

    func testGrouping() {
        let rules = ClashRuleExtractor.extract(from: yaml)
        let grouped = ClashRuleExtractor.group(rules)

        XCTAssertEqual(grouped["domain_suffix"], ["baidu.com"])
        XCTAssertEqual(grouped["ip_cidr"]?.count, 3)
        XCTAssertNil(grouped["domain_keyword"]?.first.flatMap { $0.isEmpty ? nil : $0 } == nil ? "x" : nil)
    }

    func testMissingRulesSectionIsEmpty() {
        XCTAssertTrue(ClashRuleExtractor.extract(from: "proxies: []").isEmpty)
        XCTAssertTrue(ClashRuleExtractor.extract(from: "").isEmpty)
    }
}
