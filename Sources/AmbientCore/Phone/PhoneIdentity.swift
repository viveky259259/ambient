import AmbientBase
import CryptoKit
import Foundation

/// This Mac's side of the phone link: its key, its room on the relay, and the devices paired with it. Kept in
/// ~/.ambient/phone/identity.json, readable only by the user, like the rest of Ambient's state.
public struct PhoneIdentity: Codable, Equatable, Sendable {
    public struct Device: Codable, Equatable, Sendable, Identifiable {
        /// The device's X25519 public key, b64url: its address on the relay.
        public let key: String
        public var name: String
        public let pairedAt: Date
        public var id: String { key }

        public init(key: String, name: String, pairedAt: Date) {
            self.key = key
            self.name = name
            self.pairedAt = pairedAt
        }
    }

    public var macPrivate: String
    public var room: String
    public var relay: URL?
    public var devices: [Device]

    /// A new identity: a fresh key and room, no relay and no devices.
    public static func make() -> PhoneIdentity {
        var room = Data(count: 16)
        _ = room.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        return PhoneIdentity(macPrivate: Base64URL.encode(Curve25519.KeyAgreement.PrivateKey().rawRepresentation),
                             room: Base64URL.encode(room), relay: nil, devices: [])
    }

    public var privateKey: Curve25519.KeyAgreement.PrivateKey {
        get throws {
            guard let data = Base64URL.decode(macPrivate) else { throw PhoneCryptoError.badEncoding }
            return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
        }
    }

    public var macPublic: Data {
        get throws { try privateKey.publicKey.rawRepresentation }
    }

    public var roomBytes: Data {
        get throws {
            guard let data = Base64URL.decode(room), data.count == 16 else { throw PhoneCryptoError.badEncoding }
            return data
        }
    }

    /// The key for messages to and from one device.
    public func key(for device: String) throws -> SymmetricKey {
        guard let devicePublic = Base64URL.decode(device), devicePublic.count == 32 else {
            throw PhoneCryptoError.badEncoding
        }
        return try PhoneCrypto.sessionKey(own: privateKey,
                                          other: Curve25519.KeyAgreement.PublicKey(rawRepresentation: devicePublic),
                                          room: roomBytes, macPublic: macPublic, devicePublic: devicePublic)
    }

    /// The socket address of the Mac in its room.
    public var socketURL: URL? {
        relay.flatMap { Self.socketURL(relay: $0, room: room) }
    }

    /// The Mac's socket address in `room` on `relay`, under whatever path the relay is mounted at.
    public static func socketURL(relay: URL, room: String) -> URL? {
        guard var parts = URLComponents(url: relay, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = parts.path.replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression) + "/v1/rooms/\(room)"
        parts.queryItems = [URLQueryItem(name: "as", value: PhoneEnvelope.mac)]
        return parts.url
    }
}

/// A one-time pairing code: valid for one device and ten minutes.
public struct PairingOffer: Equatable, Sendable {
    public let token: Data
    public let expires: Date

    public static let lifetime: TimeInterval = 600

    public static func make(now: Date = Date()) -> PairingOffer {
        var token = Data(count: 16)
        _ = token.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        return PairingOffer(token: token, expires: now.addingTimeInterval(lifetime))
    }

    /// The text of the QR code.
    public func uri(identity: PhoneIdentity, macName: String) throws -> String {
        guard let relay = identity.relay else { throw PhoneLinkError.noRelay }
        var parts = URLComponents()
        parts.queryItems = [
            URLQueryItem(name: "relay", value: relay.absoluteString),
            URLQueryItem(name: "room", value: identity.room),
            URLQueryItem(name: "mac", value: Base64URL.encode(try identity.macPublic)),
            URLQueryItem(name: "token", value: Base64URL.encode(token)),
            URLQueryItem(name: "name", value: macName),
        ]
        // URLComponents leaves ':' and '/' alone in values; the app reads them with a standard query parser either way.
        let query = (parts.percentEncodedQuery ?? "")
            .replacingOccurrences(of: ":", with: "%3A").replacingOccurrences(of: "/", with: "%2F")
        return "ambient-pair:v1?" + query
    }

    /// What the QR code holds: a link that opens the web app at `webApp` and pairs it, with the code after `#` so
    /// it never reaches the server that hosts the app. Without a web app, the bare code for Ambient Review to scan.
    public static func link(uri: String, webApp: URL?) -> String {
        guard let webApp, ["https", "http"].contains(webApp.scheme?.lowercased() ?? ""), webApp.host != nil else {
            return uri
        }
        let base = webApp.absoluteString
        return String(base[..<(base.firstIndex(of: "#") ?? base.endIndex)]) + "#" + uri
    }

    /// Whether a `hello` proves the device saw this code. One use: the caller drops the offer after a match.
    public func accepts(_ hello: PhoneEnvelope, identity: PhoneIdentity, now: Date = Date()) -> Bool {
        guard now < expires, hello.kind == "hello", hello.to == PhoneEnvelope.mac,
              let devicePublic = Base64URL.decode(hello.from), devicePublic.count == 32,
              let proof = hello.proof.flatMap(Base64URL.decode), let room = try? identity.roomBytes else { return false }
        return PhoneCrypto.verify(proof: proof, token: token, devicePublic: devicePublic, room: room)
    }
}

public enum PhoneLinkError: Error, Equatable {
    case noRelay
}

/// Reads and writes the identity file.
public struct PhoneIdentityStore: Sendable {
    public let url: URL

    public init(paths: AmbientPaths) {
        url = paths.home.appendingPathComponent("phone/identity.json")
    }

    public init(url: URL) {
        self.url = url
    }

    /// The saved identity, or a new one (saved) when there is none.
    public func load() throws -> PhoneIdentity {
        if let data = try? Data(contentsOf: url) {
            return try PhoneJSON.decoder.decode(PhoneIdentity.self, from: data)
        }
        let identity = PhoneIdentity.make()
        try save(identity)
        return identity
    }

    public func save(_ identity: PhoneIdentity) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try PhoneJSON.encoder.encode(identity)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
