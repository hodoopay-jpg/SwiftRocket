import Foundation

#if canImport(SingBox)
import SingBox

/// Swift wrapper around the embedded sing-box core (Go, via gomobile).
///
/// The Go side is intentionally tiny — see `tools/bridge/bridge.go`. It takes the
/// whole configuration as JSON, the same format `sing-box run` reads, and exposes
/// only start / stop / check / version.
///
/// gomobile binds Go's `error` return as the classic Objective-C
/// `BOOL f(..., NSError **)` convention, hence the pointer dance below.
final class SingBoxEngine {

    struct EngineError: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    private(set) var isRunning = false
    private(set) var lastError: String?

    static var isAvailable: Bool { true }

    static var version: String {
        BridgeVersion()
    }

    func start(configJSON: String) throws {
        if isRunning { stop() }

        var nsError: NSError?
        let started = BridgeStart(configJSON, &nsError)
        guard started else {
            let message = nsError?.localizedDescription ?? "sing-box 启动失败"
            isRunning = false
            lastError = message
            throw EngineError(message: message)
        }
        isRunning = true
        lastError = nil
    }

    func stop() {
        guard isRunning else { return }
        BridgeStop()
        isRunning = false
    }

    static func validate(configJSON: String) throws {
        var nsError: NSError?
        let ok = BridgeCheck(configJSON, &nsError)
        guard ok else {
            throw EngineError(message: nsError?.localizedDescription ?? "配置无效")
        }
    }
}

#else

/// Fallback when the sing-box XCFramework has not been linked into the target.
final class SingBoxEngine {

    struct Unavailable: Error, CustomStringConvertible {
        var description: String { "sing-box 内核未编译进本构建" }
    }

    private(set) var isRunning = false
    private(set) var lastError: String?

    static var isAvailable: Bool { false }
    static var version: String { "未集成" }

    func start(configJSON: String) throws { throw Unavailable() }
    func stop() {}
    static func validate(configJSON: String) throws { throw Unavailable() }
}

#endif
