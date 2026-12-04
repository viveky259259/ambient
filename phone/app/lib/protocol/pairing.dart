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

  /// Reads `ambient-pair:v1?relay=…&room=…&mac=…&token=…&name=…`; null if it isn't one.
  static PairingLink? parse(String text) {
    final trimmed = text.trim();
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
