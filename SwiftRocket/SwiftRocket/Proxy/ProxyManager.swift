import Foundation

/// Owns the proxy engine lifecycle.
///
/// Two engines are available:
///   - `.native`  — our hand-written Swift core (Shadowsocks / Trojan / VLESS), small
///                  and giving live traffic counters.
///   - `.singBox` — the embedded sing-box Go core, which supports every protocol
///                  sing-box does plus rule-based routing, but exposes no stats here.
///
/// Either way the app only listens on loopback — system-wide VPN still needs
/// NetworkExtension, which requires a paid Apple Developer account.
@MainActor
final class ProxyManager: ObservableObject {
    enum Status: Equatable {
        case stopped
        case starting
        case running(port: UInt16, server: String)
        case failed(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }

        var isBusy: Bool {
            if case .starting = self { return true }
            return false
        }

        var label: String {
            switch self {
            case .stopped: return "未连接"
            case .starting: return "启动中"
            case .running: return "运行中"
            case .failed: return "启动失败"
            }
        }
    }

    @Published private(set) var status: Status = .stopped
    @Published private(set) var stats = TrafficCounter.Snapshot(
        bytesUp: 0, bytesDown: 0, activeConnections: 0, totalConnections: 0
    )
    @Published private(set) var activeEngine: ServerProfile.Engine?
    /// Set when the preferred port was taken and we moved to another one.
    @Published private(set) var portNote: String?
    /// Live connection table from the Clash API (sing-box engine only).
    @Published private(set) var connections: [ClashConnection] = []

    /// Local listening port — same port serves SOCKS5 and HTTP under sing-box.
    var listenPort: UInt16 = 1080

    private let counter = TrafficCounter()
    private let singBox = SingBoxEngine()
    private let clashAPI = ClashAPIClient()
    private var server: SOCKS5Server?
    private var statsTimer: Timer?
    /// Invalidates in-flight starts. Bumped by every start/stop so a slow
    /// `BridgeStart` that finishes after the user hit stop cannot leave an
    /// orphaned engine bound to the port.
    private var startToken = 0

    // MARK: - Lifecycle

    func toggle(profile: ServerProfile?, customRules: [String] = []) {
        if status.isRunning {
            stop()
        } else if let profile {
            start(profile: profile, customRules: customRules)
        } else {
            status = .failed("请先添加节点")
        }
    }

    func start(profile: ServerProfile, customRules: [String] = []) {
        stop()

        activeEngine = profile.engine
        switch profile.engine {
        case .native:
            guard let protocolType = profile.proxyProtocol else {
                status = .failed("该节点只能使用 sing-box 引擎")
                activeEngine = nil
                return
            }
            startNative(profile: profile, protocolType: protocolType)
        case .singBox:
            startSingBox(profile: profile, customRules: customRules)
        }
    }

    private func startNative(profile: ServerProfile, protocolType: ProxyProtocol) {
        let configuration = ProxyConfiguration(
            host: profile.host,
            port: profile.port,
            protocolType: protocolType
        )

        // Never make the user hunt for a free port: walk forward until one binds.
        for candidate in Self.portCandidates(from: listenPort) {
            do {
                let socks = try SOCKS5Server(
                    bindHost: "127.0.0.1",
                    bindPort: candidate,
                    configuration: configuration,
                    counter: counter
                )
                server = socks
                let actual = socks.boundPort
                notePortChange(preferred: listenPort, actual: actual)
                status = .running(port: actual, server: profile.endpoint)

                let thread = Thread { [weak self] in
                    do {
                        try socks.run()
                    } catch {
                        print("native engine exited: \(error)")
                    }
                    _ = self
                }
                thread.name = "socks5-listener"
                thread.qualityOfService = .userInitiated
                thread.start()

                startStatsTimer()
                return
            } catch {
                if Self.isAddressInUse(error) { continue }
                status = .failed(Self.friendlyMessage(for: error))
                return
            }
        }
        status = .failed("本机没有可用的代理端口，请关闭其他代理软件后重试")
    }

    private static func portCandidates(from preferred: UInt16, count: Int = 20) -> [UInt16] {
        (0..<count).map { preferred &+ UInt16($0) }.filter { $0 >= 1024 }
    }

    private static func isAddressInUse(_ error: any Error) -> Bool {
        if case ShadowsocksError.socket(_, let code) = error { return code == EADDRINUSE }
        return false
    }

    private func notePortChange(preferred: UInt16, actual: UInt16) {
        portNote = actual == preferred ? nil : "端口 \(preferred) 已被占用，已自动改用 \(actual)"
    }

    /// Turns raw errno noise into something a user can act on.
    private static func friendlyMessage(for error: any Error) -> String {
        if case ShadowsocksError.socket(let op, let code) = error {
            if code == EADDRINUSE {
                return "本地端口已被占用，请更换端口或关闭占用它的程序"
            }
            if code == EACCES {
                return "没有权限绑定该端口"
            }
            return "\(op) 失败（errno \(code)）"
        }
        return "\(error)"
    }

    private func startSingBox(profile: ServerProfile, customRules: [String]) {
        guard SingBoxEngine.isAvailable else {
            status = .failed("sing-box 内核未集成到本构建")
            return
        }

        // Probe before building the config — sing-box binds this exact port.
        guard let port = PortAllocator.findAvailable(startingAt: listenPort) else {
            status = .failed("本机没有可用的代理端口，请关闭其他代理软件后重试")
            return
        }
        notePortChange(preferred: listenPort, actual: port)

        let configJSON: String
        do {
            configJSON = try SingBoxConfig.make(
                profile: profile,
                listenPort: port,
                customRules: customRules
            )
        } catch {
            status = .failed("配置生成失败：\(error)")
            return
        }

        // The Go runtime can take a second or two to come up. Blocking the main
        // thread here leaves the user staring at a blank window, so start it in
        // the background and report progress through the state machine.
        status = .starting
        let engine = singBox
        let endpoint = profile.endpoint
        let token = startToken

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try engine.start(configJSON: configJSON)
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard self.startToken == token else {
                        // Superseded by stop()/start() while we were starting.
                        engine.stop()
                        return
                    }
                    self.status = .running(port: port, server: endpoint)
                    self.startClashStats()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard self.startToken == token else { return }
                    self.status = .failed("sing-box: \(error)")
                    self.activeEngine = nil
                }
            }
        }
    }

    func stop() {
        startToken &+= 1
        statsTimer?.invalidate()
        statsTimer = nil
        clashAPI.stop()
        server?.stop()
        server = nil
        singBox.stop()
        activeEngine = nil
        portNote = nil
        connections = []
        status = .stopped
        counter.reset()
        stats = counter.snapshot
    }

    // MARK: - Stats

    /// sing-box has no counters of its own, but its Clash API does.
    private func startClashStats() {
        clashAPI.start { [weak self] snapshot in
            self?.stats = snapshot
        } onConnections: { [weak self] list in
            self?.connections = list
        }
    }

    private func startStatsTimer() {
        statsTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.stats = self.counter.snapshot
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        statsTimer = timer
    }

    func resetStats() {
        counter.reset()
        stats = counter.snapshot
    }
}
