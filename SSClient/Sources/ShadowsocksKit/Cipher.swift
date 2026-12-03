import Foundation
import CryptoKit
import Security

public enum ShadowsocksError: Error, CustomStringConvertible {
    case unsupportedMethod(String)
    case invalidKeyLength(expected: Int, got: Int)
    case authenticationFailed
    case malformedAddress
    case payloadTooLarge(Int)
    case unsupportedCommand(UInt8)
    case unsupportedAddressType(UInt8)
    case invalidChunkLength
    case socket(op: String, code: Int32)
    case socksProtocolError(String)

    public var description: String {
        switch self {
        case .unsupportedMethod(let m):
            return "Unsupported cipher method: \(m)"
        case .invalidKeyLength(let expected, let got):
            return "Invalid key length: expected \(expected), got \(got)"
        case .authenticationFailed:
            return "AEAD authentication failed (wrong password or corrupted stream)"
        case .malformedAddress:
            return "Malformed target address"
        case .payloadTooLarge(let size):
            return "Chunk payload too large: \(size)"
        case .unsupportedCommand(let cmd):
            return "Unsupported SOCKS5 command: \(cmd)"
        case .unsupportedAddressType(let t):
            return "Unsupported address type: \(t)"
        case .invalidChunkLength:
            return "Invalid chunk length"
        case .socket(let op, let code):
            return "\(op) failed: \(String(cString: strerror(code))) (errno \(code))"
        case .socksProtocolError(let detail):
            return "SOCKS5 protocol error: \(detail)"
        }
    }
}

// MARK: - Cipher methods

public enum CipherMethod: String, CaseIterable, Sendable {
    case aes128gcm = "aes-128-gcm"
    case aes256gcm = "aes-256-gcm"
    case chacha20ietf = "chacha20-ietf-poly1305"

    public var keySize: Int {
        switch self {
        case .aes128gcm: return 16
        case .aes256gcm, .chacha20ietf: return 32
        }
    }

    /// Salt is the same length as the key for all supported methods.
    public var saltSize: Int { keySize }

    public var tagSize: Int { 16 }
    public var nonceSize: Int { 12 }

    /// Maximum plaintext payload per AEAD chunk (0x3FFF per SIP004).
    public var maxChunkSize: Int { 0x3FFF }

    public static func named(_ name: String) -> CipherMethod? {
        let normalized = name.lowercased()
        if let exact = CipherMethod(rawValue: normalized) { return exact }
        // Common aliases
        switch normalized {
        case "aes-256-cfb", "rc4-md5", "chacha20", "chacha20-poly1305":
            return nil
        default:
            return nil
        }
    }

    func makeBox(subkey: Data) throws -> any AEADBox {
        guard subkey.count == keySize else {
            throw ShadowsocksError.invalidKeyLength(expected: keySize, got: subkey.count)
        }
        let key = SymmetricKey(data: subkey)
        switch self {
        case .aes128gcm, .aes256gcm:
            return AESGCMBox(key: key)
        case .chacha20ietf:
            return ChaCha20IETFPoly1305Box(key: key)
        }
    }
}

// MARK: - AEAD

protocol AEADBox: Sendable {
    func seal(_ plaintext: Data, nonce: Data) throws -> Data
    func open(_ combined: Data, nonce: Data) throws -> Data
}

struct AESGCMBox: AEADBox {
    let key: SymmetricKey

    func seal(_ plaintext: Data, nonce: Data) throws -> Data {
        let n = try AES.GCM.Nonce(data: nonce)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: n)
        return sealed.ciphertext + sealed.tag
    }

    func open(_ combined: Data, nonce: Data) throws -> Data {
        // Shadowsocks carries `ciphertext || tag`; the nonce lives outside the box.
        guard combined.count >= 16 else { throw ShadowsocksError.authenticationFailed }
        let tagStart = combined.count - 16
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: nonce),
                ciphertext: combined[combined.startIndex..<combined.startIndex + tagStart],
                tag: combined[combined.startIndex + tagStart..<combined.endIndex]
            )
            return try AES.GCM.open(box, using: key)
        } catch {
            throw ShadowsocksError.authenticationFailed
        }
    }
}

struct ChaCha20IETFPoly1305Box: AEADBox {
    let key: SymmetricKey

    func seal(_ plaintext: Data, nonce: Data) throws -> Data {
        let n = try ChaChaPoly.Nonce(data: nonce)
        let sealed = try ChaChaPoly.seal(plaintext, using: key, nonce: n)
        return sealed.ciphertext + sealed.tag
    }

    func open(_ combined: Data, nonce: Data) throws -> Data {
        guard combined.count >= 16 else { throw ShadowsocksError.authenticationFailed }
        let tagStart = combined.count - 16
        do {
            let box = try ChaChaPoly.SealedBox(
                nonce: ChaChaPoly.Nonce(data: nonce),
                ciphertext: combined[combined.startIndex..<combined.startIndex + tagStart],
                tag: combined[combined.startIndex + tagStart..<combined.endIndex]
            )
            return try ChaChaPoly.open(box, using: key)
        } catch {
            throw ShadowsocksError.authenticationFailed
        }
    }
}

// MARK: - Nonce

/// 12-byte little-endian counter, as required by Shadowsocks AEAD (low 8 bytes count, high 4 are zero).
struct NonceGenerator {
    private var counter: UInt64 = 0

    mutating func next() -> Data {
        var nonce = Data(repeating: 0, count: 12)
        var littleEndian = counter.littleEndian
        withUnsafeBytes(of: &littleEndian) { raw in
            nonce.replaceSubrange(0..<8, with: raw)
        }
        counter &+= 1
        return nonce
    }
}

// MARK: - Chunk codec

/// Encrypts a plaintext stream into Shadowsocks AEAD chunks:
/// `[encrypted length (2+16)][encrypted payload (n+16)]` repeated.
public final class ChunkEncryptor {
    private let box: any AEADBox
    private var nonces = NonceGenerator()
    private let maxChunk: Int
    private let tagSize: Int

    public init(masterKey: Data, salt: Data, method: CipherMethod) throws {
        let subkey = hkdfSHA1(
            ikm: masterKey,
            salt: salt,
            info: Data("ss-subkey".utf8),
            count: method.keySize
        )
        self.box = try method.makeBox(subkey: subkey)
        self.maxChunk = method.maxChunkSize
        self.tagSize = method.tagSize
    }

    public func encrypt(_ payload: Data) throws -> Data {
        guard !payload.isEmpty else { return Data() }
        var output = Data()
        var offset = 0
        while offset < payload.count {
            let end = min(offset + maxChunk, payload.count)
            let chunk = Data(payload[offset..<end])

            var lengthBE = UInt16(chunk.count).bigEndian
            let lengthData = withUnsafeBytes(of: &lengthBE) { Data($0) }
            output.append(try box.seal(lengthData, nonce: nonces.next()))
            output.append(try box.seal(chunk, nonce: nonces.next()))

            offset = end
        }
        return output
    }
}

/// Decrypts a Shadowsocks AEAD chunk stream.
public final class ChunkDecryptor {
    private let box: any AEADBox
    private var nonces = NonceGenerator()
    private let maxChunk: Int
    private let tagSize: Int

    public init(masterKey: Data, salt: Data, method: CipherMethod) throws {
        let subkey = hkdfSHA1(
            ikm: masterKey,
            salt: salt,
            info: Data("ss-subkey".utf8),
            count: method.keySize
        )
        self.box = try method.makeBox(subkey: subkey)
        self.maxChunk = method.maxChunkSize
        self.tagSize = method.tagSize
    }

    /// Returns `nil` when the peer closed cleanly at a chunk boundary.
    public func decryptChunk(from source: some ByteSource) throws -> Data? {
        let encryptedLength: Data
        do {
            encryptedLength = try source.readExactly(2 + tagSize)
        } catch is EndOfStream {
            return nil
        }

        let lengthPlain = try box.open(encryptedLength, nonce: nonces.next())
        guard lengthPlain.count == 2 else { throw ShadowsocksError.invalidChunkLength }
        let length = Int(lengthPlain[lengthPlain.startIndex]) << 8
            | Int(lengthPlain[lengthPlain.startIndex + 1])
        guard length <= maxChunk else { throw ShadowsocksError.payloadTooLarge(length) }
        guard length > 0 else { return Data() }

        let encryptedPayload = try source.readExactly(length + tagSize)
        return try box.open(encryptedPayload, nonce: nonces.next())
    }
}

// MARK: - Random

func randomBytes(_ count: Int) -> Data {
    var bytes = [UInt8](repeating: 0, count: count)
    let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
    precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
    return Data(bytes)
}
