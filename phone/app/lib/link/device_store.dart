// Persistence for the device's X25519 seed and the paired Mac's connection info.
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/pairing.dart';
import '../protocol/phone_crypto.dart';

/// A Mac this device has paired with.
class PairedMac {
  const PairedMac({
    required this.relay,
    required this.room,
    required this.macPublic,
    required this.name,
  });

  factory PairedMac.fromPairing(PairingLink link) => PairedMac(
    relay: link.relay,
    room: Uint8List.fromList(link.room),
    macPublic: Uint8List.fromList(link.macPublic),
    name: link.name,
  );

  final Uri relay;
  final Uint8List room;
  final Uint8List macPublic;
  final String name;

  String get roomId => b64u(room);

  /// The WebSocket address for this device in the Mac's room.
  Uri socketFor(String devicePublic) => relay.replace(
    path: '${relay.path.replaceAll(RegExp(r'/$'), '')}/v1/rooms/$roomId',
    queryParameters: {'as': devicePublic},
  );
}

/// Storage for the device's key seed and paired Mac.
abstract class DeviceStore {
  Future<Uint8List?> loadSeed();
  Future<void> saveSeed(Uint8List seed);

  Future<PairedMac?> loadMac();
  Future<void> saveMac(PairedMac mac);
  Future<void> clearMac();
}

/// [DeviceStore] backed by [SharedPreferences].
class SharedPreferencesDeviceStore implements DeviceStore {
  SharedPreferencesDeviceStore({Future<SharedPreferences> Function()? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance;

  static const _seedKey = 'ambient.device.seed';
  static const _relayKey = 'ambient.mac.relay';
  static const _roomKey = 'ambient.mac.room';
  static const _macPublicKey = 'ambient.mac.public';
  static const _macNameKey = 'ambient.mac.name';

  final Future<SharedPreferences> Function() _prefs;

  @override
  Future<Uint8List?> loadSeed() async {
    final prefs = await _prefs();
    final encoded = prefs.getString(_seedKey);
    if (encoded == null) return null;
    try {
      final bytes = unb64u(encoded);
      return bytes.length == 32 ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> saveSeed(Uint8List seed) async {
    if (seed.length != 32) {
      throw ArgumentError.value(seed.length, 'seed', 'must be 32 bytes');
    }
    final prefs = await _prefs();
    await prefs.setString(_seedKey, b64u(seed));
  }

  @override
  Future<PairedMac?> loadMac() async {
    final prefs = await _prefs();
    final relayText = prefs.getString(_relayKey);
    final roomText = prefs.getString(_roomKey);
    final publicText = prefs.getString(_macPublicKey);
    if (relayText == null || roomText == null || publicText == null) {
      return null;
    }
    final relay = Uri.tryParse(relayText);
    if (relay == null || !(relay.scheme == 'wss' || relay.scheme == 'ws')) {
      return null;
    }
    try {
      final room = unb64u(roomText);
      final macPublic = unb64u(publicText);
      if (room.length != 16 || macPublic.length != 32) return null;
      return PairedMac(
        relay: relay,
        room: room,
        macPublic: macPublic,
        name: prefs.getString(_macNameKey) ?? 'Mac',
      );
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> saveMac(PairedMac mac) async {
    final prefs = await _prefs();
    await prefs.setString(_relayKey, mac.relay.toString());
    await prefs.setString(_roomKey, b64u(mac.room));
    await prefs.setString(_macPublicKey, b64u(mac.macPublic));
    await prefs.setString(_macNameKey, mac.name);
  }

  @override
  Future<void> clearMac() async {
    final prefs = await _prefs();
    await prefs.remove(_relayKey);
    await prefs.remove(_roomKey);
    await prefs.remove(_macPublicKey);
    await prefs.remove(_macNameKey);
  }
}

/// In-memory [DeviceStore] for tests.
class MemoryDeviceStore implements DeviceStore {
  MemoryDeviceStore({Uint8List? seed, PairedMac? mac})
    : _seed = seed == null ? null : Uint8List.fromList(seed),
      _mac = mac;

  Uint8List? _seed;
  PairedMac? _mac;

  @override
  Future<Uint8List?> loadSeed() async =>
      _seed == null ? null : Uint8List.fromList(_seed!);

  @override
  Future<void> saveSeed(Uint8List seed) async {
    if (seed.length != 32) {
      throw ArgumentError.value(seed.length, 'seed', 'must be 32 bytes');
    }
    _seed = Uint8List.fromList(seed);
  }

  @override
  Future<PairedMac?> loadMac() async => _mac;

  @override
  Future<void> saveMac(PairedMac mac) async {
    _mac = mac;
  }

  @override
  Future<void> clearMac() async {
    _mac = null;
  }
}
