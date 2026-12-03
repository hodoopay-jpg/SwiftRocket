import Foundation
import ShadowsocksKit

// sslocal — a minimal multi-protocol proxy client, in Swift.
//
// usage: sslocal -s <server:port> -p <protocol> -k <password> [-m <method>] [-l <bind:port>]

let arguments = CommandLine.arguments.dropFirst()

func usage() -> Never {
    print("""
    sslocal — SOCKS5 proxy client (Swift)

    USAGE:
      sslocal -s <host:port> -p <protocol> -k <password> [options]
      sslocal -s <host:port> -p vless -u <uuid> [options]

    OPTIONS:
      -s, --server <host:port>   Remote server address (required)
      -p, --protocol <name>      shadowsocks | trojan | vless   (default: shadowsocks)
      -k, --password <password>  Password (shadowsocks / trojan)
      -u, --uuid <uuid>          User UUID (vless)
      -m, --method <method>      Cipher: \(CipherMethod.allCases.map(\.rawValue).joined(separator: ", "))
      -l, --local <host:port>    Local SOCKS5 bind address (default 127.0.0.1:1080)
          --sni <name>           TLS server name (trojan / vless); defaults to the server host
          --insecure             Skip TLS certificate verification
      -v, --verbose              Verbose logging
      -h, --help                 Show this help
    """)
    exit(1)
}

func parseHostPort(_ value: String, defaultHost: String? = nil) -> (host: String, port: UInt16)? {
    if value.hasPrefix("[") {
        guard let closing = value.firstIndex(of: "]") else { return nil }
        let host = String(value[value.index(after: value.startIndex)..<closing])
        let rest = value[value.index(after: closing)...]
        guard rest.hasPrefix(":"), let port = UInt16(rest.dropFirst()) else { return nil }
        return (host, port)
    }
    guard let colon = value.lastIndex(of: ":"),
          let port = UInt16(value[value.index(after: colon)...])
    else { return nil }
    let host = String(value[..<colon])
    return (host.isEmpty ? (defaultHost ?? "127.0.0.1") : host, port)
}

enum ProtocolKind: String {
    case shadowsocks, trojan, vless
}

var serverHost: String?
var serverPort: UInt16?
var password: String?
var uuid: String?
var protocolKind = ProtocolKind.shadowsocks
var method = CipherMethod.aes256gcm
var bindHost = "127.0.0.1"
var bindPort: UInt16 = 1080
var sni: String?
var insecure = false

var iterator = arguments.makeIterator()
func nextValue(_ flag: String) -> String {
    guard let value = iterator.next() else {
        FileHandle.standardError.write("missing value for \(flag)\n".data(using: .utf8)!)
        usage()
    }
    return value
}

while let argument = iterator.next() {
    switch argument {
    case "-s", "--server":
        guard let parsed = parseHostPort(nextValue(argument)) else {
            FileHandle.standardError.write("invalid server address\n".data(using: .utf8)!)
            usage()
        }
        serverHost = parsed.host
        serverPort = parsed.port
    case "-p", "--protocol":
        let name = nextValue(argument).lowercased()
        guard let parsed = ProtocolKind(rawValue: name) else {
            FileHandle.standardError.write("unsupported protocol: \(name)\n".data(using: .utf8)!)
            usage()
        }
        protocolKind = parsed
    case "-k", "--password":
        password = nextValue(argument)
    case "-u", "--uuid":
        uuid = nextValue(argument)
    case "-m", "--method":
        let name = nextValue(argument)
        guard let parsed = CipherMethod.named(name) else {
            FileHandle.standardError.write("unsupported cipher: \(name)\n".data(using: .utf8)!)
            usage()
        }
        method = parsed
    case "-l", "--local":
        guard let parsed = parseHostPort(nextValue(argument)) else {
            FileHandle.standardError.write("invalid local bind address\n".data(using: .utf8)!)
            usage()
        }
        bindHost = parsed.host
        bindPort = parsed.port
    case "--sni":
        sni = nextValue(argument)
    case "--insecure":
        insecure = true
    case "-v", "--verbose":
        SSLog.enabled = true
    case "-h", "--help":
        usage()
    default:
        FileHandle.standardError.write("unknown argument: \(argument)\n".data(using: .utf8)!)
        usage()
    }
}

guard let serverHost, let serverPort else {
    FileHandle.standardError.write("missing required arguments\n".data(using: .utf8)!)
    usage()
}

let protocolType: ProxyProtocol
switch protocolKind {
case .shadowsocks:
    guard let password else {
        FileHandle.standardError.write("shadowsocks requires -k <password>\n".data(using: .utf8)!)
        usage()
    }
    protocolType = .shadowsocks(password: password, method: method)
case .trojan:
    guard let password else {
        FileHandle.standardError.write("trojan requires -k <password>\n".data(using: .utf8)!)
        usage()
    }
    protocolType = .trojan(password: password, sni: sni, allowInsecure: insecure)
case .vless:
    guard let uuid else {
        FileHandle.standardError.write("vless requires -u <uuid>\n".data(using: .utf8)!)
        usage()
    }
    protocolType = .vless(uuid: uuid, sni: sni, allowInsecure: insecure)
}

let configuration = ProxyConfiguration(host: serverHost, port: serverPort, protocolType: protocolType)

do {
    let socksServer = try SOCKS5Server(bindHost: bindHost, bindPort: bindPort, configuration: configuration)
    print("""
    ▸ sslocal (Swift) \(protocolType.displayName)
    ▸ remote   \(serverHost):\(serverPort)
    ▸ local    socks5://\(bindHost):\(socksServer.boundPort)
    """)
    try socksServer.run()
} catch {
    FileHandle.standardError.write("fatal: \(error)\n".data(using: .utf8)!)
    exit(1)
}
