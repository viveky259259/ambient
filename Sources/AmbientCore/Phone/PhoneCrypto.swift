import CryptoKit
import Foundation

/// End-to-end encryption between Ambient and a paired phone or browser, as `phone/PROTOCOL.md` describes: X25519,
/// HKDF-SHA256 and ChaCha20-Poly1305. The relay in between only ever sees sealed bytes.
public enum PhoneCrypto {
    public static let info = Data("ambient-phone v1".utf8)

    /// The key both sides derive for one Mac and one device.
    public static func sessionKey(own: Curve25519.KeyAgreement.PrivateKey, other: Curve25519.KeyAgreement.PublicKey,
                                  room: Data, macPublic: Data, devicePublic: Data) throws -> SymmetricKey {
        let shared = try own.sharedSecretFromKeyAgreement(with: other)
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: room,
                                              sharedInfo: info + macPublic + devicePublic, outputByteCount: 32)
    }

    /// What binds a sealed message to its sender, recipient and kind, so the relay can't move it.
    public static func associatedData(from: String, to: String, kind: String) -> Data {
        Data("\(from)\n\(to)\n\(kind)".utf8)
    }

    /// Seals `plaintext` with a fresh random nonce, or `nonce` when a test needs a fixed one.
    public static func seal(_ plaintext: Data, key: SymmetricKey, from: String, to: String, kind: String,
                            nonce: Data? = nil) throws -> (nonce: Data, sealed: Data) {
        let n = try nonce.map { try ChaChaPoly.Nonce(data: $0) } ?? ChaChaPoly.Nonce()
        let box = try ChaChaPoly.seal(plaintext, using: key, nonce: n,
                                      authenticating: associatedData(from: from, to: to, kind: kind))
        return (Data(n), box.ciphertext + box.tag)
    }

    public static func open(_ sealed: Data, nonce: Data, key: SymmetricKey, from: String, to: String,
                            kind: String) throws -> Data {
        guard sealed.count >= 16 else { throw PhoneCryptoError.tooShort }
        let box = try ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: nonce),
                                           ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        return try ChaChaPoly.open(box, using: key, authenticating: associatedData(from: from, to: to, kind: kind))
    }

    /// The pairing proof a device sends in its `hello`: HMAC-SHA256(token, devicePublic ‖ room).
    public static func pairingProof(token: Data, devicePublic: Data, room: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: devicePublic + room, using: SymmetricKey(data: token)))
    }

    /// Checks a proof in constant time.
    public static func verify(proof: Data, token: Data, devicePublic: Data, room: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: devicePublic + room, using: SymmetricKey(data: token))
    }
}

public enum PhoneCryptoError: Error, Equatable {
    case tooShort
    case badEncoding
}

/// base64url without padding, as the protocol writes every binary field.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}
