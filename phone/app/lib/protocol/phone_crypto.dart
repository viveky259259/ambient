// End-to-end encryption with Ambient on the Mac, as phone/PROTOCOL.md describes:
// X25519, HKDF-SHA256 and ChaCha20-Poly1305. The relay only ever sees sealed bytes.
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// base64url without padding, as the protocol writes every binary field.
String b64u(List<int> bytes) {
  return base64Url.encode(bytes).replaceAll('=', '');
}

Uint8List unb64u(String text) {
  final padded = text.padRight((text.length + 3) ~/ 4 * 4, '=');
  return Uint8List.fromList(base64Url.decode(padded));
}

/// One sealed message: its nonce and the ciphertext followed by the tag.
class Sealed {
  const Sealed(this.nonce, this.sealed);
  final Uint8List nonce;
  final Uint8List sealed;
}

class PhoneCrypto {
  PhoneCrypto._();

  static final _x25519 = X25519();
  static final _aead = Chacha20.poly1305Aead();
  static final _hmac = Hmac.sha256();
  static final _info = utf8.encode('ambient-phone v1');

  /// A new device key pair.
  static Future<SimpleKeyPair> newKeyPair() => _x25519.newKeyPair();

  /// The key pair for 32 saved private-key bytes.
  static Future<SimpleKeyPair> keyPairFromSeed(List<int> seed) =>
      _x25519.newKeyPairFromSeed(seed);

  static Future<Uint8List> publicBytes(SimpleKeyPair pair) async =>
      Uint8List.fromList((await pair.extractPublicKey()).bytes);

  /// The key both sides derive for one Mac and one device.
  static Future<SecretKey> sessionKey({
    required SimpleKeyPair own,
    required List<int> otherPublic,
    required List<int> room,
    required List<int> macPublic,
    required List<int> devicePublic,
  }) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: own,
      remotePublicKey: SimplePublicKey(otherPublic, type: KeyPairType.x25519),
    );
    final hkdf = Hkdf(hmac: _hmac, outputLength: 32);
    return hkdf.deriveKey(
      secretKey: shared,
      nonce: room,
      info: [..._info, ...macPublic, ...devicePublic],
    );
  }

  /// What binds a sealed message to its sender, recipient and kind.
  static List<int> associatedData(String from, String to, String kind) =>
      utf8.encode('$from\n$to\n$kind');

  static Future<Sealed> seal(
    List<int> plaintext, {
    required SecretKey key,
    required String from,
    required String to,
    required String kind,
    List<int>? nonce,
  }) async {
    final box = await _aead.encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce ?? _aead.newNonce(),
      aad: associatedData(from, to, kind),
    );
    return Sealed(
      Uint8List.fromList(box.nonce),
      Uint8List.fromList([...box.cipherText, ...box.mac.bytes]),
    );
  }

  /// Opens a sealed message; throws if it was changed, moved or isn't for this key.
  static Future<Uint8List> open(
    List<int> sealed, {
    required List<int> nonce,
    required SecretKey key,
    required String from,
    required String to,
    required String kind,
  }) async {
    if (sealed.length < 16) {
      throw const FormatException('sealed message too short');
    }
    final box = SecretBox(
      sealed.sublist(0, sealed.length - 16),
      nonce: nonce,
      mac: Mac(sealed.sublist(sealed.length - 16)),
    );
    final clear = await _aead.decrypt(
      box,
      secretKey: key,
      aad: associatedData(from, to, kind),
    );
    return Uint8List.fromList(clear);
  }

  /// The pairing proof sent in `hello`: HMAC-SHA256(token, devicePublic ‖ room).
  static Future<Uint8List> pairingProof({
    required List<int> token,
    required List<int> devicePublic,
    required List<int> room,
  }) async {
    final mac = await _hmac.calculateMac([
      ...devicePublic,
      ...room,
    ], secretKey: SecretKey(token));
    return Uint8List.fromList(mac.bytes);
  }
}
