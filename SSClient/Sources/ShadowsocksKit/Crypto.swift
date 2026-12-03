import Foundation
import CryptoKit
import CommonCrypto

/// HMAC-SHA1.
func hmacSHA1(key: Data, message: Data) -> Data {
    let mac = HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: key))
    return Data(mac)
}

/// HKDF-SHA1 as required by the Shadowsocks AEAD spec (SIP004).
///
/// `subkey = HKDF_SHA1(salt = salt, IKM = masterKey, info = "ss-subkey", L = keySize)`
func hkdfSHA1(ikm: Data, salt: Data, info: Data, count: Int) -> Data {
    // Extract
    let prk = hmacSHA1(key: salt, message: ikm)

    // Expand
    var okm = Data()
    var t = Data()
    var counter: UInt8 = 1
    while okm.count < count {
        t = hmacSHA1(key: prk, message: t + info + Data([counter]))
        okm.append(t)
        counter &+= 1
    }
    return Data(okm.prefix(count))
}

/// Derives the Shadowsocks master key from a password (OpenSSL `EVP_BytesToKey`, MD5, 1 round).
public func deriveMasterKey(password: String, keyLength: Int) -> Data {
    let pw = Data(password.utf8)
    var result = Data()
    var previous = Data()
    while result.count < keyLength {
        let digest = Insecure.MD5.hash(data: previous + pw)
        previous = Data(digest)
        result.append(previous)
    }
    return Data(result.prefix(keyLength))
}

/// Hex-encoded SHA-224, used as Trojan's password authenticator.
///
/// CryptoKit has no SHA-224, so this drops down to CommonCrypto.
func sha224Hex(_ data: Data) -> String {
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
    data.withUnsafeBytes { raw in
        _ = CC_SHA224(raw.baseAddress, CC_LONG(data.count), &digest)
    }
    return digest.map { String(format: "%02x", $0) }.joined()
}
