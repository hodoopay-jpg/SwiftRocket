import XCTest
@testable import ShadowsocksKit

final class ShadowsocksKitTests: XCTestCase {

    // MARK: - Reference vectors (independently computed with Python's hashlib/hmac)

    func testMasterKeyDerivationMatchesEVPBytesToKey() {
        let key256 = deriveMasterKey(password: "test-password", keyLength: 32)
        XCTAssertEqual(
            key256.map { String(format: "%02x", $0) }.joined(),
            "dfb450efddbb5387197c84460623675b69f2cebcd8ef520a3dfddef7c3d540b2"
        )

        let key128 = deriveMasterKey(password: "test-password", keyLength: 16)
        XCTAssertEqual(
            key128.map { String(format: "%02x", $0) }.joined(),
            "dfb450efddbb5387197c84460623675b"
        )
    }

    func testHKDFSHA1MatchesReference() {
        let key256 = deriveMasterKey(password: "test-password", keyLength: 32)
        let salt32 = Data(0..<32)
        let subkey = hkdfSHA1(ikm: key256, salt: salt32, info: Data("ss-subkey".utf8), count: 32)
        XCTAssertEqual(
            subkey.map { String(format: "%02x", $0) }.joined(),
            "7b6ca12d45ef79467432717aaa6a6ae6e1dd046a505fb2ebaaac602210919595"
        )

        let key128 = deriveMasterKey(password: "test-password", keyLength: 16)
        let salt16 = Data(0..<16)
        let subkey128 = hkdfSHA1(ikm: key128, salt: salt16, info: Data("ss-subkey".utf8), count: 16)
        XCTAssertEqual(
            subkey128.map { String(format: "%02x", $0) }.joined(),
            "780f000955954fb33743812b1002261b"
        )
    }

    // MARK: - Chunk codec

    func testChunkRoundTripForAllMethods() throws {
        for method in CipherMethod.allCases {
            let masterKey = deriveMasterKey(password: "hunter2", keyLength: method.keySize)
            let salt = Data((0..<method.saltSize).map { UInt8($0) })

            let payloads: [Data] = [
                Data(),
                Data("a".utf8),
                Data(repeating: 0xAB, count: 1000),
                Data(repeating: 0xCD, count: 0x3FFF),        // exactly one full chunk
                Data(repeating: 0xEF, count: 0x3FFF + 1),    // spills into a second chunk
                Data(repeating: 0x11, count: 70_000),        // several chunks
            ]

            let encryptor = try ChunkEncryptor(masterKey: masterKey, salt: salt, method: method)
            let decryptor = try ChunkDecryptor(masterKey: masterKey, salt: salt, method: method)

            for payload in payloads {
                let ciphertext = try encryptor.encrypt(payload)
                let source = MemorySource(data: ciphertext)

                var recovered = Data()
                while let chunk = try decryptor.decryptChunk(from: source) {
                    recovered.append(chunk)
                }
                XCTAssertEqual(recovered, payload, "round trip mismatch for \(method.rawValue), \(payload.count) bytes")
            }
        }
    }

    func testChunkBoundaryIsEncryptedSeparately() throws {
        // A 0x3FFF payload must produce exactly one length field + one payload field.
        let method = CipherMethod.aes256gcm
        let masterKey = deriveMasterKey(password: "pw", keyLength: method.keySize)
        let salt = Data(repeating: 7, count: method.saltSize)
        let encryptor = try ChunkEncryptor(masterKey: masterKey, salt: salt, method: method)

        let oneChunk = try encryptor.encrypt(Data(repeating: 0, count: 0x3FFF))
        XCTAssertEqual(oneChunk.count, (2 + 16) + (0x3FFF + 16))

        let twoChunks = try ChunkEncryptor(masterKey: masterKey, salt: salt, method: method)
            .encrypt(Data(repeating: 0, count: 0x3FFF + 1))
        XCTAssertEqual(twoChunks.count, ((2 + 16) + (0x3FFF + 16)) + ((2 + 16) + (1 + 16)))
    }

    func testWrongPasswordFailsAuthentication() throws {
        let method = CipherMethod.aes256gcm
        let salt = Data(repeating: 3, count: method.saltSize)
        let encryptor = try ChunkEncryptor(
            masterKey: deriveMasterKey(password: "correct", keyLength: method.keySize),
            salt: salt,
            method: method
        )
        let decryptor = try ChunkDecryptor(
            masterKey: deriveMasterKey(password: "wrong", keyLength: method.keySize),
            salt: salt,
            method: method
        )
        let ciphertext = try encryptor.encrypt(Data("secret".utf8))

        XCTAssertThrowsError(try decryptor.decryptChunk(from: MemorySource(data: ciphertext))) { error in
            guard case ShadowsocksError.authenticationFailed = error else {
                return XCTFail("expected authenticationFailed, got \(error)")
            }
        }
    }

    // MARK: - Address encoding

    func testAddressEncodingRoundTrip() throws {
        let cases: [(TargetAddress, UInt16)] = [
            (.ipv4("1.2.3.4"), 80),
            (.ipv4("192.168.1.1"), 1080),
            (.domain("example.com"), 443),
            (.domain("a.b.c.d.example.org"), 8080),
            (.ipv6("2001:db8::1"), 443),
        ]

        for (address, port) in cases {
            let encoded = try address.encodedWithPort(port)
            let source = MemorySource(data: encoded)
            let decoded = try TargetAddress.read(from: source)
            let portBytes = try source.readExactly(2)
            let decodedPort = UInt16(portBytes[0]) << 8 | UInt16(portBytes[1])

            XCTAssertEqual(decoded, address)
            XCTAssertEqual(decodedPort, port)
        }
    }

    func testAddressEncodingMatchesSpecBytes() throws {
        XCTAssertEqual(try TargetAddress.ipv4("1.2.3.4").encoded(), Data([0x01, 1, 2, 3, 4]))
        XCTAssertEqual(try TargetAddress.domain("ab.com").encoded(), Data([0x03, 6] + Array("ab.com".utf8)))
    }

    func testParseHostClassification() {
        XCTAssertEqual(TargetAddress.parse(host: "1.2.3.4"), .ipv4("1.2.3.4"))
        XCTAssertEqual(TargetAddress.parse(host: "example.com"), .domain("example.com"))
        XCTAssertEqual(TargetAddress.parse(host: "::1"), .ipv6("::1"))
    }
}

// MARK: - Test doubles

final class MemorySource: ByteSource {
    private let data: Data
    private var offset = 0

    init(data: Data) {
        self.data = data
    }

    func readExactly(_ count: Int) throws -> Data {
        guard offset + count <= data.count else { throw EndOfStream() }
        let start = data.startIndex + offset
        let result = Data(data[start..<start + count])
        offset += count
        return result
    }
}
