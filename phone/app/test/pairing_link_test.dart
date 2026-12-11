// Reading the pairing code, bare or inside the web app link the QR code holds.
import 'dart:typed_data';

import 'package:ambient_review/protocol/pairing.dart';
import 'package:ambient_review/protocol/phone_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final room = b64u(Uint8List(16));
  final mac = b64u(Uint8List.fromList(List.filled(32, 7)));
  final token = b64u(Uint8List.fromList(List.filled(16, 9)));
  final code =
      'ambient-pair:v1?relay=wss%3A%2F%2Fmac.example.ts.net%2Fambient'
      '&room=$room&mac=$mac&token=$token&name=Sam%27s%20Studio';

  test('reads the bare code', () {
    final link = PairingLink.parse(code)!;
    expect(link.relay.toString(), 'wss://mac.example.ts.net/ambient');
    expect(link.name, "Sam's Studio");
  });

  test('reads the code after # in a link to the web app', () {
    for (final url in [
      'https://example.com/review/#$code',
      'http://127.0.0.1:8080/#$code',
    ]) {
      final link = PairingLink.parse(url);
      expect(link, isNotNull, reason: url);
      expect(link!.roomId, room);
      expect(link.token, Uint8List.fromList(List.filled(16, 9)));
    }
  });

  test('rejects links without a code', () {
    expect(PairingLink.parse('https://example.com/review/'), isNull);
    expect(PairingLink.parse('https://example.com/review/#/queue'), isNull);
    expect(PairingLink.parse('ftp://example.com/#$code'), isNull);
  });
}
