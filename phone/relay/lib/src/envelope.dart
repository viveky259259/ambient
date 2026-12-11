import 'dart:convert';

/// The role identifier reserved for the Mac side of a room.
const String macRole = 'mac';

/// Maximum allowed WebSocket frame size in bytes (1 MiB).
const int maxFrameBytes = 1024 * 1024;

/// Maximum allowed character length of the optional `name` field in `hello`.
const int maxHelloNameLength = 64;

final RegExp _roomPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');
final RegExp _keyPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
final RegExp _noncePattern = RegExp(r'^[A-Za-z0-9_-]{16}$');

/// Envelope kinds understood by the relay.
enum EnvelopeKind {
  /// Device pairing introduction, always routed to `mac`.
  hello,

  /// Latest encrypted state snapshot, cached per recipient.
  state,

  /// Encrypted point-to-point message.
  msg,
}

/// A validated envelope ready to be routed by the relay.
class Envelope {
  /// Creates a validated envelope.
  const Envelope({
    required this.kind,
    required this.from,
    required this.to,
    required this.raw,
  });

  /// The envelope kind.
  final EnvelopeKind kind;

  /// The verified sender role (`mac` or device public key).
  final String from;

  /// The declared destination role (`mac` or device public key).
  final String to;

  /// The exact raw JSON text frame to forward untouched.
  final String raw;

  /// The effective routing recipient (`hello` is always delivered to `mac`).
  String get recipient => kind == EnvelopeKind.hello ? macRole : to;
}

/// Returns whether [value] is a valid 22-character base64url room ID.
bool isValidRoom(String value) => _roomPattern.hasMatch(value);

/// Returns whether [value] is `mac` or a 43-character base64url public key.
bool isValidRole(String value) =>
    value == macRole || _keyPattern.hasMatch(value);

/// Returns whether [value] is a valid 16-character base64url nonce.
bool isValidNonce(String value) => _noncePattern.hasMatch(value);

/// Computes the byte length of an incoming WebSocket [frame].
int frameByteLength(Object? frame) {
  if (frame is String) {
    if (frame.length > maxFrameBytes) {
      return frame.length;
    }
    return utf8.encode(frame).length;
  }
  if (frame is List<int>) {
    return frame.length;
  }
  return 0;
}

/// Parses and validates a raw JSON text frame from a socket with [expectedFrom].
///
/// Returns `null` if the frame is malformed or violates any protocol invariant.
Envelope? parseEnvelope(String raw, {required String expectedFrom}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return null;
  }

  if (decoded is! Map<String, Object?>) {
    return null;
  }

  final version = decoded['v'];
  if (version is! int || version != 1) {
    return null;
  }

  final kind = _parseKind(decoded['kind']);
  if (kind == null) {
    return null;
  }

  final from = decoded['from'];
  if (from is! String || from != expectedFrom) {
    return null;
  }

  final to = decoded['to'];
  if (to is! String || !isValidRole(to)) {
    return null;
  }

  if (!_isAllowedDirection(kind: kind, from: from, to: to)) {
    return null;
  }

  final validPayload = switch (kind) {
    EnvelopeKind.hello => _isValidHello(decoded),
    EnvelopeKind.state || EnvelopeKind.msg => _isValidEncrypted(decoded),
  };
  if (!validPayload) {
    return null;
  }

  return Envelope(kind: kind, from: from, to: to, raw: raw);
}

bool _isAllowedDirection({
  required EnvelopeKind kind,
  required String from,
  required String to,
}) {
  if (from == macRole) {
    return (kind == EnvelopeKind.state || kind == EnvelopeKind.msg) &&
        to != macRole;
  }
  return (kind == EnvelopeKind.hello || kind == EnvelopeKind.msg) &&
      to == macRole;
}

EnvelopeKind? _parseKind(Object? value) {
  return switch (value) {
    'hello' => EnvelopeKind.hello,
    'state' => EnvelopeKind.state,
    'msg' => EnvelopeKind.msg,
    _ => null,
  };
}

bool _isValidHello(Map<String, Object?> map) {
  final proof = map['proof'];
  if (proof is! String || proof.isEmpty) {
    return false;
  }
  final name = map['name'];
  if (name != null && (name is! String || name.length > maxHelloNameLength)) {
    return false;
  }
  return true;
}

bool _isValidEncrypted(Map<String, Object?> map) {
  final nonce = map['n'];
  if (nonce is! String || !isValidNonce(nonce)) {
    return false;
  }
  final ciphertext = map['c'];
  if (ciphertext is! String || ciphertext.isEmpty) {
    return false;
  }
  return true;
}
