// The pairing link Ambient shows as a QR code (or text to paste on the web).
import 'dart:typed_data';

import 'phone_crypto.dart';

class PairingLink {
  const PairingLink({
    required this.relay,
    required this.room,
    required this.macPublic,
    required this.token,
    required this.name,
  });

  /// Reads `ambient-pair:v1?relay=…&room=…&mac=…&token=…&name=…`, alone or after the `#` of a link to the web
  /// app (what the QR code holds when the Mac knows where the web app is); null if it isn't one.
  static PairingLink? parse(String text) {
    var trimmed = text.trim();
    final hash = trimmed.indexOf('#');
    if (hash >= 0 &&
        (trimmed.startsWith('https://') || trimmed.startsWith('http://'))) {
      trimmed = trimmed.substring(hash + 1);
    }
    const prefix = 'ambient-pair:v1?';
    if (!trimmed.startsWith(prefix)) return null;
    final Map<String, String> query;
    try {
      query = Uri.splitQueryString(trimmed.substring(prefix.length));
    } on FormatException {
      return null;
    }
    final relay = Uri.tryParse(query['relay'] ?? '');
    if (relay == null || !(relay.scheme == 'wss' || relay.scheme == 'ws')) {
      return null;
    }
    try {
      final room = unb64u(query['room'] ?? '');
      final mac = unb64u(query['mac'] ?? '');
      final token = unb64u(query['token'] ?? '');
      if (room.length != 16 || mac.length != 32 || token.length != 16) {
        return null;
      }
      return PairingLink(
        relay: relay,
        room: room,
        macPublic: mac,
        token: token,
        name: query['name'] ?? 'Mac',
      );
    } on FormatException {
      return null;
    }
  }

  final Uri relay;
  final Uint8List room;
  final Uint8List macPublic;
  final Uint8List token;
  final String name;

  String get roomId => b64u(room);

  /// The WebSocket address for this device in the Mac's room.
  Uri socketFor(String devicePublic) => relay.replace(
    path: '${relay.path.replaceAll(RegExp(r'/$'), '')}/v1/rooms/$roomId',
    queryParameters: {'as': devicePublic},
  );
}
