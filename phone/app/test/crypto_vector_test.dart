// The fixed vector from phone/PROTOCOL.md. Tests/AmbientCoreTests/PhoneCryptoTests.swift checks the same
// numbers with CryptoKit, so the app and Ambient can't drift apart.
import 'dart:convert';

import 'package:ambient_review/protocol/phone_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> range(int start, int count, [int step = 1]) {
  return List.generate(count, (i) => (start + i * step) & 0xff);
}

void main() {
  final macSeed = range(1, 32);
  final deviceSeed = range(33, 32);
  final room = range(0, 16, 3);
  final nonce = range(200, 12);
  final token = range(100, 16);
  final plaintext = utf8.encode('{"type":"refresh","id":"vector"}');

  test('keys, session key and pairing proof match CryptoKit', () async {
    final mac = await PhoneCrypto.keyPairFromSeed(macSeed);
    final device = await PhoneCrypto.keyPairFromSeed(deviceSeed);
    final macPublic = await PhoneCrypto.publicBytes(mac);
    final devicePublic = await PhoneCrypto.publicBytes(device);
    expect(b64u(macPublic), 'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9_AsrhtHHw');
    expect(b64u(devicePublic), 'WGmv9FBUlzLLqu1eXfmzCm2jHLDldCutWtShp2jxpns');
    expect(b64u(room), 'AAMGCQwPEhUYGx4hJCcqLQ');

    final key = await PhoneCrypto.sessionKey(
      own: device,
      otherPublic: macPublic,
      room: room,
      macPublic: macPublic,
      devicePublic: devicePublic,
    );
    final hex = (await key.extractBytes())
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    expect(
      hex,
      '14016809a6c58aea71c4365bf7fbdd76766dac08885869496cbc845b7abf73a5',
    );

    final proof = await PhoneCrypto.pairingProof(
      token: token,
      devicePublic: devicePublic,
      room: room,
    );
    expect(b64u(proof), 'zoHe2agawv_vX756K796my83zZ4sxOD9ZDmNlaPWQCk');
  });

  test('seal matches CryptoKit and opens only for the same route', () async {
    final mac = await PhoneCrypto.keyPairFromSeed(macSeed);
    final device = await PhoneCrypto.keyPairFromSeed(deviceSeed);
    final macPublic = await PhoneCrypto.publicBytes(mac);
    final devicePublic = await PhoneCrypto.publicBytes(device);
    final key = await PhoneCrypto.sessionKey(
      own: mac,
      otherPublic: devicePublic,
      room: room,
      macPublic: macPublic,
      devicePublic: devicePublic,
    );
    final to = b64u(devicePublic);
    final sealed = await PhoneCrypto.seal(
      plaintext,
      key: key,
      from: 'mac',
      to: to,
      kind: 'state',
      nonce: nonce,
    );
    expect(
      b64u(sealed.sealed),
      '-8w5oto_l1vwveiGHnohZynbf2vDFUYcjlUAH-iaMHdw8djXq0HFgqCsO0IvCeWB',
    );
    final clear = await PhoneCrypto.open(
      sealed.sealed,
      nonce: nonce,
      key: key,
      from: 'mac',
      to: to,
      kind: 'state',
    );
    expect(clear, plaintext);
    await expectLater(
      PhoneCrypto.open(
        sealed.sealed,
        nonce: nonce,
        key: key,
        from: 'mac',
        to: 'someone-else',
        kind: 'state',
      ),
      throwsA(anything),
    );
  });

  test('base64url round trip without padding', () {
    for (var n = 0; n < 40; n++) {
      final data = List.generate(n, (i) => (i * 37 + 11) % 256);
      expect(unb64u(b64u(data)), data);
      expect(b64u(data).contains('='), isFalse);
    }
  });
}
