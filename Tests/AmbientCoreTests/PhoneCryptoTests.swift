@testable import AmbientCore
import CryptoKit
import XCTest

/// The fixed vector in phone/PROTOCOL.md. phone/app/test/crypto_vector_test.dart checks the same numbers, so
/// Ambient and the app can't drift apart.
final class PhoneCryptoTests: XCTestCase {
    private let macPrivate = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data((1...32).map { UInt8($0) }))
    private let devicePrivate = try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data((33...64).map { UInt8($0) }))
    private let room = Data((0..<16).map { UInt8($0 * 3) })
    private let nonce = Data((0..<12).map { UInt8(200 + $0) })
    private let token = Data((0..<16).map { UInt8(100 + $0) })
    private let plaintext = Data(#"{"type":"refresh","id":"vector"}"#.utf8)

    private var macPublic: Data { macPrivate.publicKey.rawRepresentation }
    private var devicePublic: Data { devicePrivate.publicKey.rawRepresentation }

    private func key(_ own: Curve25519.KeyAgreement.PrivateKey, _ other: Curve25519.KeyAgreement.PublicKey) throws -> SymmetricKey {
        try PhoneCrypto.sessionKey(own: own, other: other, room: room, macPublic: macPublic, devicePublic: devicePublic)
    }

    func testVectorKeysAndProof() throws {
        XCTAssertEqual(Base64URL.encode(macPublic), "B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9_AsrhtHHw")
        XCTAssertEqual(Base64URL.encode(devicePublic), "WGmv9FBUlzLLqu1eXfmzCm2jHLDldCutWtShp2jxpns")
        XCTAssertEqual(Base64URL.encode(room), "AAMGCQwPEhUYGx4hJCcqLQ")
        let macSide = try key(macPrivate, devicePrivate.publicKey)
        let deviceSide = try key(devicePrivate, macPrivate.publicKey)
        XCTAssertEqual(macSide, deviceSide)
        let hex = macSide.withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "14016809a6c58aea71c4365bf7fbdd76766dac08885869496cbc845b7abf73a5")
        let proof = PhoneCrypto.pairingProof(token: token, devicePublic: devicePublic, room: room)
        XCTAssertEqual(Base64URL.encode(proof), "zoHe2agawv_vX756K796my83zZ4sxOD9ZDmNlaPWQCk")
        XCTAssertTrue(PhoneCrypto.verify(proof: proof, token: token, devicePublic: devicePublic, room: room))
        XCTAssertFalse(PhoneCrypto.verify(proof: proof, token: Data(repeating: 0, count: 16), devicePublic: devicePublic, room: room))
    }

    func testVectorSealAndOpen() throws {
        let k = try key(macPrivate, devicePrivate.publicKey)
        let to = Base64URL.encode(devicePublic)
        let sealed = try PhoneCrypto.seal(plaintext, key: k, from: "mac", to: to, kind: "state", nonce: nonce)
        XCTAssertEqual(Base64URL.encode(sealed.sealed), "-8w5oto_l1vwveiGHnohZynbf2vDFUYcjlUAH-iaMHdw8djXq0HFgqCsO0IvCeWB")
        XCTAssertEqual(try PhoneCrypto.open(sealed.sealed, nonce: nonce, key: k, from: "mac", to: to, kind: "state"), plaintext)
    }

    func testMovedMessageDoesNotOpen() throws {
        let k = try key(macPrivate, devicePrivate.publicKey)
        let to = Base64URL.encode(devicePublic)
        let sealed = try PhoneCrypto.seal(plaintext, key: k, from: "mac", to: to, kind: "state")
        XCTAssertThrowsError(try PhoneCrypto.open(sealed.sealed, nonce: sealed.nonce, key: k, from: "mac", to: "someone-else", kind: "state"))
        XCTAssertThrowsError(try PhoneCrypto.open(sealed.sealed, nonce: sealed.nonce, key: k, from: "mac", to: to, kind: "msg"))
        XCTAssertThrowsError(try PhoneCrypto.open(Data([1, 2]), nonce: sealed.nonce, key: k, from: "mac", to: to, kind: "state"))
    }

    func testBase64URLRoundTrip() {
        for n in 0..<40 {
            let data = Data((0..<n).map { UInt8(($0 * 37 + 11) % 256) })
            XCTAssertEqual(Base64URL.decode(Base64URL.encode(data)), data)
        }
        XCTAssertFalse(Base64URL.encode(Data([0xfb, 0xff])).contains("="))
    }
}
