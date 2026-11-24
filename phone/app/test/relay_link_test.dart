import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ambient_review/link/device_store.dart';
import 'package:ambient_review/link/relay_link.dart';
import 'package:ambient_review/link/review_link.dart';
import 'package:ambient_review/protocol/models.dart';
import 'package:ambient_review/protocol/phone_crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Fixtures {
  const _Fixtures._();

  static Uint8List bytes(int start, int length) {
    return Uint8List.fromList(
      List.generate(length, (index) => (start + index * 7) & 0xff),
    );
  }

  static Future<void> pump() async {
    for (var step = 0; step < 6; step++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  static Map<String, Object?> stateJson({
    String mac = 'Studio',
    String mood = 'waiting',
    List<Map<String, Object?>>? asks,
    List<Map<String, Object?>>? reviews,
  }) {
    return {
      'type': 'state',
      'id': 'state-1',
      'at': '2026-11-24T09:41:00Z',
      'mac': mac,
      'mood': mood,
      'sessions': [
        {
          'id': 'claude:1',
          'agent': 'claude',
          'project': 'ambient',
          'title': 'Run tests',
          'machine': mac,
          'state': 'waiting',
          'since': '2026-11-24T09:30:00Z',
        },
      ],
      'asks':
          asks ??
          [
            {
              'id': 'ask-1',
              'sessionId': 'claude:1',
              'agent': 'claude',
              'project': 'ambient',
              'machine': mac,
              'headline': 'Approve a command',
              'tool': 'Bash',
              'hint': 'dart test',
              'showsAll': true,
            },
          ],
      'reviews':
          reviews ??
          [
            {
              'id': 'rev-1',
              'sessionId': 'codex:2',
              'agent': 'codex',
              'project': 'ambient',
              'machine': mac,
              'title': 'Add relay link',
              'added': 42,
              'removed': 3,
              'files': [
                {'path': 'lib/link/relay_link.dart', 'added': 42, 'removed': 3},
              ],
              'checks': {'state': 'pass', 'passed': 12, 'failed': 0},
              'risks': const <String>[],
              'diff': '',
              'diffCut': false,
              'canSendBack': true,
            },
          ],
    };
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this.callback);

  final DateTime due;
  final void Function() callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => _active ? 0 : 1;

  @override
  void cancel() {
    _active = false;
  }

  void fire() {
    if (!_active) return;
    _active = false;
    callback();
  }
}

class _FakeClock {
  _FakeClock([DateTime? start])
    : current = start ?? DateTime.utc(2026, 11, 24, 10, 0);

  DateTime current;
  final List<_FakeTimer> _timers = [];
  final List<Duration> scheduledDurations = [];

  DateTime now() => current;

  Timer timer(Duration duration, void Function() callback) {
    scheduledDurations.add(duration);
    final timer = _FakeTimer(current.add(duration), callback);
    _timers.add(timer);
    return timer;
  }

  int get activeTimerCount => _timers.where((timer) => timer.isActive).length;

  Future<void> elapse(Duration duration) async {
    final target = current.add(duration);
    while (true) {
      _timers.removeWhere((timer) => !timer.isActive);
      final due = _timers.where((timer) => !timer.due.isAfter(target)).toList()
        ..sort((first, second) => first.due.compareTo(second.due));
      if (due.isEmpty) break;
      final next = due.first;
      current = next.due;
      next.fire();
      await _Fixtures.pump();
    }
    current = target;
    await _Fixtures.pump();
  }
}

class _FakeWebSocketSink implements WebSocketSink {
  _FakeWebSocketSink(this._onSend, this._onClose);

  final void Function(Object? data) _onSend;
  final void Function() _onClose;
  final Completer<void> _done = Completer<void>();
  bool closed = false;

  @override
  void add(Object? data) {
    if (closed) throw StateError('sink closed');
    _onSend(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<Object?> stream) async {
    await for (final item in stream) {
      add(item);
    }
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    if (closed) return;
    closed = true;
    _onClose();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;
}

class _FakeWebSocketChannel implements WebSocketChannel {
  _FakeWebSocketChannel(this.uri) {
    _sink = _FakeWebSocketSink(_handleOutgoing, _handleClientClose);
  }

  final Uri uri;
  final StreamController<Object?> _incoming = StreamController<Object?>();
  final List<String> sentFrames = [];
  late final _FakeWebSocketSink _sink;
  bool serverClosed = false;

  bool get clientClosed => _sink.closed;

  void _handleOutgoing(Object? data) {
    sentFrames.add(data as String);
  }

  void _handleClientClose() {
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }

  void deliverFromMac(String frame) {
    if (!_incoming.isClosed) _incoming.add(frame);
  }

  void closeFromServer() {
    serverClosed = true;
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }

  @override
  Stream<Object?> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMac {
  _FakeMac._(this.keyPair, this.macPublic, this.relay, this.name)
    : room = _Fixtures.bytes(40, 16),
      token = _Fixtures.bytes(90, 16);

  static Future<_FakeMac> create({
    String relay = 'wss://relay.example',
    String name = 'Studio',
  }) async {
    final keyPair = await PhoneCrypto.keyPairFromSeed(_Fixtures.bytes(1, 32));
    final macPublic = await PhoneCrypto.publicBytes(keyPair);
    return _FakeMac._(keyPair, macPublic, Uri.parse(relay), name);
  }

  final SimpleKeyPair keyPair;
  final Uint8List macPublic;
  final Uint8List room;
  final Uint8List token;
  final Uri relay;
  final String name;

  final List<_FakeWebSocketChannel> sockets = [];
  SecretKey? sessionKey;
  String? devicePublicB64;

  _FakeWebSocketChannel get latestSocket => sockets.last;

  String get pairingUri {
    final query = Uri(
      queryParameters: {
        'relay': relay.toString(),
        'room': b64u(room),
        'mac': b64u(macPublic),
        'token': b64u(token),
        'name': name,
      },
    ).query;
    return 'ambient-pair:v1?$query';
  }

  PairedMac get pairedMac => PairedMac(
    relay: relay,
    room: Uint8List.fromList(room),
    macPublic: Uint8List.fromList(macPublic),
    name: name,
  );

  WebSocketChannel connect(Uri uri) {
    final channel = _FakeWebSocketChannel(uri);
    sockets.add(channel);
    return channel;
  }

  Future<void> prepareSessionForSeed(Uint8List deviceSeed) async {
    final devicePair = await PhoneCrypto.keyPairFromSeed(deviceSeed);
    final devicePublic = await PhoneCrypto.publicBytes(devicePair);
    devicePublicB64 = b64u(devicePublic);
    sessionKey = await PhoneCrypto.sessionKey(
      own: keyPair,
      otherPublic: devicePublic,
      room: room,
      macPublic: macPublic,
      devicePublic: devicePublic,
    );
  }

  Future<Map<String, Object?>> verifyHello(String rawFrame) async {
    final envelope = jsonDecode(rawFrame) as Map<String, Object?>;
    expect(envelope['v'], 1);
    expect(envelope['kind'], 'hello');
    expect(envelope['to'], 'mac');
    final from = envelope['from'] as String;
    final devicePublic = unb64u(from);
    expect(devicePublic.length, 32);

    final expectedProof = await PhoneCrypto.pairingProof(
      token: token,
      devicePublic: devicePublic,
      room: room,
    );
    expect(envelope['proof'], b64u(expectedProof));
    expect(envelope['name'], isA<String>());

    devicePublicB64 = from;
    sessionKey = await PhoneCrypto.sessionKey(
      own: keyPair,
      otherPublic: devicePublic,
      room: room,
      macPublic: macPublic,
      devicePublic: devicePublic,
    );
    return envelope;
  }

  Future<String> sealEnvelope({
    required String kind,
    required Map<String, Object?> payload,
    String from = 'mac',
    String? to,
  }) async {
    final recipient = to ?? devicePublicB64!;
    final sealed = await PhoneCrypto.seal(
      utf8.encode(jsonEncode(payload)),
      key: sessionKey!,
      from: from,
      to: recipient,
      kind: kind,
    );
    return jsonEncode({
      'v': 1,
      'kind': kind,
      'from': from,
      'to': recipient,
      'n': b64u(sealed.nonce),
      'c': b64u(sealed.sealed),
    });
  }

  Future<void> sendState(
    Map<String, Object?> statePayload, {
    _FakeWebSocketChannel? socket,
  }) async {
    final frame = await sealEnvelope(kind: 'state', payload: statePayload);
    (socket ?? latestSocket).deliverFromMac(frame);
  }

  Future<void> sendResult({
    required String re,
    required bool ok,
    String? message,
    _FakeWebSocketChannel? socket,
  }) async {
    final frame = await sealEnvelope(
      kind: 'msg',
      payload: {
        'type': 'result',
        'id': 'res-$re',
        're': re,
        'ok': ok,
        if (message != null) 'message': message,
      },
    );
    (socket ?? latestSocket).deliverFromMac(frame);
  }

  Future<Map<String, Object?>> openDeviceMessage(String rawFrame) async {
    final envelope = jsonDecode(rawFrame) as Map<String, Object?>;
    expect(envelope['v'], 1);
    expect(envelope['kind'], 'msg');
    expect(envelope['from'], devicePublicB64);
    expect(envelope['to'], 'mac');
    final clear = await PhoneCrypto.open(
      unb64u(envelope['c'] as String),
      nonce: unb64u(envelope['n'] as String),
      key: sessionKey!,
      from: devicePublicB64!,
      to: 'mac',
      kind: 'msg',
    );
    return jsonDecode(utf8.decode(clear)) as Map<String, Object?>;
  }
}

void main() {
  test('start with no Mac stays unpaired', () async {
    final mac = await _FakeMac.create();
    final store = MemoryDeviceStore();
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);

    await link.start();
    expect(link.status, LinkStatus.unpaired);
    expect(link.macName, isNull);
    expect(link.lastSeen, isNull);
    expect(mac.sockets, isEmpty);
  });

  test('start with saved Mac connects and goes online on state', () async {
    final mac = await _FakeMac.create();
    final seed = _Fixtures.bytes(55, 32);
    await mac.prepareSessionForSeed(seed);
    final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
    final clock = _FakeClock();

    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);

    await link.start();
    expect(link.status, LinkStatus.connecting);
    expect(link.macName, 'Studio');
    expect(mac.sockets, hasLength(1));
    expect(mac.latestSocket.uri, mac.pairedMac.socketFor(mac.devicePublicB64!));

    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();
    expect(link.status, LinkStatus.online);
    expect(link.lastSeen, clock.current);
    expect(link.state.asks, hasLength(1));
    expect(link.state.reviews, hasLength(1));
  });

  test(
    'pairing succeeds when fake Mac verifies hello proof and sends state',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final mac = await _FakeMac.create();
      final store = MemoryDeviceStore();
      final clock = _FakeClock();
      final link = RelayLink(
        store: store,
        connect: mac.connect,
        clock: clock.now,
        timer: clock.timer,
      );
      addTearDown(link.dispose);
      await link.start();

      final pairFuture = link.pair(mac.pairingUri);
      await _Fixtures.pump();

      expect(mac.sockets, hasLength(1));
      expect(mac.latestSocket.sentFrames, hasLength(1));

      final hello = await mac.verifyHello(mac.latestSocket.sentFrames.single);
      expect(hello['name'], 'Phone');
      expect(
        mac.latestSocket.uri,
        mac.pairedMac.socketFor(mac.devicePublicB64!),
      );

      await mac.sendState(_Fixtures.stateJson(mac: 'Studio'));
      final error = await pairFuture;

      expect(error, isNull);
      expect(link.status, LinkStatus.online);
      expect(link.macName, 'Studio');
      expect(link.lastSeen, clock.current);
      expect(link.state.asks.single.id, 'ask-1');

      final savedSeed = await store.loadSeed();
      final savedMac = await store.loadMac();
      expect(savedSeed, isNotNull);
      expect(savedSeed!.length, 32);
      expect(savedMac, isNotNull);
      expect(savedMac!.name, 'Studio');
      expect(savedMac.roomId, b64u(mac.room));
    },
  );

  test('pairing rejects bad pairing text', () async {
    final mac = await _FakeMac.create();
    final store = MemoryDeviceStore();
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);

    final error = await link.pair('not a pairing link');
    expect(error, "That isn't an Ambient pairing code.");
    expect(mac.sockets, isEmpty);
    expect(link.status, LinkStatus.unpaired);
    expect(await store.loadMac(), isNull);
  });

  test('pairing times out after 20 s and keeps nothing', () async {
    final mac = await _FakeMac.create();
    final store = MemoryDeviceStore();
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);
    await link.start();

    final pairFuture = link.pair(mac.pairingUri);
    await _Fixtures.pump();
    expect(mac.sockets, hasLength(1));

    await clock.elapse(const Duration(seconds: 19));
    expect(mac.latestSocket.clientClosed, isFalse);

    await clock.elapse(const Duration(seconds: 1));
    final error = await pairFuture;
    expect(
      error,
      "Your Mac didn't answer. Check that Ambient is open and the code is fresh.",
    );
    expect(mac.latestSocket.clientClosed, isTrue);
    expect(link.status, LinkStatus.unpaired);
    expect(await store.loadMac(), isNull);
    expect(await store.loadSeed(), isNull);
  });

  test(
    'receiving a state updates state, status, lastSeen and notifies',
    () async {
      final mac = await _FakeMac.create();
      final seed = _Fixtures.bytes(61, 32);
      await mac.prepareSessionForSeed(seed);
      final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
      final clock = _FakeClock();
      final link = RelayLink(
        store: store,
        connect: mac.connect,
        clock: clock.now,
        timer: clock.timer,
      );
      addTearDown(link.dispose);
      await link.start();

      var notifications = 0;
      link.addListener(() => notifications++);

      clock.current = clock.current.add(const Duration(seconds: 5));
      await mac.sendState(_Fixtures.stateJson(mood: 'done', asks: const []));
      await _Fixtures.pump();

      expect(notifications, 1);
      expect(link.status, LinkStatus.online);
      expect(link.lastSeen, clock.current);
      expect(link.state.mood, Mood.done);
      expect(link.state.asks, isEmpty);
      expect(link.state.reviews, hasLength(1));
    },
  );

  test(
    'requests settle on Mac result and optimistically hide until next state',
    () async {
      final mac = await _FakeMac.create();
      final seed = _Fixtures.bytes(71, 32);
      await mac.prepareSessionForSeed(seed);
      final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
      final clock = _FakeClock();
      final link = RelayLink(
        store: store,
        connect: mac.connect,
        clock: clock.now,
        timer: clock.timer,
      );
      addTearDown(link.dispose);
      await link.start();

      await mac.sendState(_Fixtures.stateJson());
      await _Fixtures.pump();

      final ask = link.state.asks.single;
      final review = link.state.reviews.single;

      final answerOutcome = link.answer(ask, allow: true);
      expect(answerOutcome.value.isPending, isTrue);
      expect(link.state.asks, isEmpty);
      await _Fixtures.pump();

      final answerMsg = await mac.openDeviceMessage(
        mac.latestSocket.sentFrames.last,
      );
      expect(answerMsg['type'], 'answer');
      expect(answerMsg['ask'], 'ask-1');
      expect(answerMsg['answer'], 'allow');

      await mac.sendResult(
        re: answerMsg['id'] as String,
        ok: true,
        message: 'Allowed',
      );
      await _Fixtures.pump();
      expect(answerOutcome.value.ok, isTrue);
      expect(answerOutcome.value.message, 'Allowed');

      final reviewOutcome = link.markReviewed(review);
      expect(link.state.reviews, isEmpty);
      await _Fixtures.pump();

      final reviewMsg = await mac.openDeviceMessage(
        mac.latestSocket.sentFrames.last,
      );
      expect(reviewMsg['type'], 'reviewed');
      expect(reviewMsg['review'], 'rev-1');

      await mac.sendResult(
        re: reviewMsg['id'] as String,
        ok: false,
        message: 'Already reviewed',
      );
      await _Fixtures.pump();
      expect(reviewOutcome.value.ok, isFalse);
      expect(reviewOutcome.value.message, 'Already reviewed');

      await mac.sendState(_Fixtures.stateJson(asks: const []));
      await _Fixtures.pump();
      expect(link.state.reviews, hasLength(1));

      final sendBackOutcome = link.sendBack(
        link.state.reviews.single,
        'Fix tests',
      );
      expect(link.state.reviews, isEmpty);
      await _Fixtures.pump();
      final sendBackMsg = await mac.openDeviceMessage(
        mac.latestSocket.sentFrames.last,
      );
      expect(sendBackMsg['type'], 'sendBack');
      expect(sendBackMsg['review'], 'rev-1');
      expect(sendBackMsg['text'], 'Fix tests');
      await mac.sendResult(re: sendBackMsg['id'] as String, ok: true);
      await _Fixtures.pump();
      expect(sendBackOutcome.value.ok, isTrue);

      link.refresh();
      await _Fixtures.pump();
      final refreshMsg = await mac.openDeviceMessage(
        mac.latestSocket.sentFrames.last,
      );
      expect(refreshMsg['type'], 'refresh');
    },
  );

  test('request times out after 15 s', () async {
    final mac = await _FakeMac.create();
    final seed = _Fixtures.bytes(81, 32);
    await mac.prepareSessionForSeed(seed);
    final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);
    await link.start();
    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();

    final outcome = link.answer(link.state.asks.single, allow: false);
    await _Fixtures.pump();
    expect(outcome.value.isPending, isTrue);

    await clock.elapse(const Duration(seconds: 14));
    expect(outcome.value.isPending, isTrue);

    await clock.elapse(const Duration(seconds: 1));
    expect(outcome.value.ok, isFalse);
    expect(outcome.value.message, "Your Mac didn't answer.");
  });

  test('tampered and malformed envelopes are ignored', () async {
    final mac = await _FakeMac.create();
    final seed = _Fixtures.bytes(91, 32);
    await mac.prepareSessionForSeed(seed);
    final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);
    await link.start();

    await mac.sendState(_Fixtures.stateJson(mac: 'Studio', mood: 'waiting'));
    await _Fixtures.pump();
    expect(link.state.mood, Mood.waiting);

    final validFrame = await mac.sealEnvelope(
      kind: 'state',
      payload: _Fixtures.stateJson(mac: 'Evil', mood: 'error'),
    );
    final tampered = jsonDecode(validFrame) as Map<String, Object?>;
    final cipher = unb64u(tampered['c'] as String);
    cipher[0] ^= 0xff;
    tampered['c'] = b64u(cipher);
    mac.latestSocket.deliverFromMac(jsonEncode(tampered));

    final msgSealed = await mac.sealEnvelope(
      kind: 'msg',
      payload: _Fixtures.stateJson(mac: 'WrongKind', mood: 'error'),
    );
    final wrongKind = jsonDecode(msgSealed) as Map<String, Object?>;
    wrongKind['kind'] = 'state';
    mac.latestSocket.deliverFromMac(jsonEncode(wrongKind));

    mac.latestSocket.deliverFromMac('not json');
    mac.latestSocket.deliverFromMac(jsonEncode({'v': 2, 'kind': 'state'}));
    await _Fixtures.pump();

    expect(link.state.mac, 'Studio');
    expect(link.state.mood, Mood.waiting);
    expect(link.status, LinkStatus.online);

    await mac.sendState(_Fixtures.stateJson(mac: 'Studio', mood: 'done'));
    await _Fixtures.pump();
    expect(link.state.mood, Mood.done);
  });

  test('goes offline after 90 s of silence with fake clock', () async {
    final mac = await _FakeMac.create();
    final seed = _Fixtures.bytes(101, 32);
    await mac.prepareSessionForSeed(seed);
    final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);
    await link.start();

    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();
    expect(link.status, LinkStatus.online);

    await clock.elapse(const Duration(seconds: 89));
    expect(link.status, LinkStatus.online);

    var notified = false;
    link.addListener(() => notified = true);
    await clock.elapse(const Duration(seconds: 1));
    expect(link.status, LinkStatus.offline);
    expect(notified, isTrue);

    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();
    expect(link.status, LinkStatus.online);
    expect(link.lastSeen, clock.current);
  });

  test('reconnect backoff is 1, 2, 4, 8, 16, 30, 30 s, sends refresh and resets on state', () async {
    final mac = await _FakeMac.create();
    final seed = _Fixtures.bytes(111, 32);
    await mac.prepareSessionForSeed(seed);
    final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    addTearDown(link.dispose);
    await link.start();

    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();
    expect(link.status, LinkStatus.online);

    const expectedBackoff = [1, 2, 4, 8, 16, 30, 30];
    for (final delaySeconds in expectedBackoff) {
      final countBefore = mac.sockets.length;
      mac.latestSocket.closeFromServer();
      await _Fixtures.pump();
      expect(link.status, LinkStatus.offline);

      if (delaySeconds > 1) {
        await clock.elapse(Duration(seconds: delaySeconds - 1));
        expect(mac.sockets.length, countBefore);
      }

      await clock.elapse(const Duration(seconds: 1));
      expect(mac.sockets.length, countBefore + 1);

      expect(mac.latestSocket.sentFrames, hasLength(1));
      final msg = await mac.openDeviceMessage(
        mac.latestSocket.sentFrames.single,
      );
      expect(msg['type'], 'refresh');
    }

    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();
    expect(link.status, LinkStatus.online);

    final countBeforeReset = mac.sockets.length;
    mac.latestSocket.closeFromServer();
    await _Fixtures.pump();
    await clock.elapse(const Duration(seconds: 1));
    expect(mac.sockets.length, countBeforeReset + 1);
  });

  test(
    'unpair closes socket, clears Mac while keeping seed, and sets unpaired',
    () async {
      final mac = await _FakeMac.create();
      final seed = _Fixtures.bytes(121, 32);
      await mac.prepareSessionForSeed(seed);
      final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
      final clock = _FakeClock();
      final link = RelayLink(
        store: store,
        connect: mac.connect,
        clock: clock.now,
        timer: clock.timer,
      );
      addTearDown(link.dispose);
      await link.start();

      await mac.sendState(_Fixtures.stateJson());
      await _Fixtures.pump();
      final socket = mac.latestSocket;
      expect(link.status, LinkStatus.online);

      await link.unpair();
      expect(socket.clientClosed, isTrue);
      expect(link.status, LinkStatus.unpaired);
      expect(link.macName, isNull);
      expect(link.lastSeen, isNull);
      expect(link.state.asks, isEmpty);
      expect(await store.loadMac(), isNull);
      expect(await store.loadSeed(), seed);
      expect(clock.activeTimerCount, 0);
    },
  );

  test('dispose closes socket and cancels timers', () async {
    final mac = await _FakeMac.create();
    final seed = _Fixtures.bytes(131, 32);
    await mac.prepareSessionForSeed(seed);
    final store = MemoryDeviceStore(seed: seed, mac: mac.pairedMac);
    final clock = _FakeClock();
    final link = RelayLink(
      store: store,
      connect: mac.connect,
      clock: clock.now,
      timer: clock.timer,
    );
    await link.start();
    await mac.sendState(_Fixtures.stateJson());
    await _Fixtures.pump();

    link.answer(link.state.asks.single, allow: true);
    await _Fixtures.pump();
    final socket = mac.latestSocket;
    expect(clock.activeTimerCount, greaterThan(0));

    link.dispose();
    expect(socket.clientClosed, isTrue);
    expect(clock.activeTimerCount, 0);
  });

  test(
    'SharedPreferencesDeviceStore saves, loads, and clears Mac keeping seed',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SharedPreferencesDeviceStore();
      final seed = _Fixtures.bytes(141, 32);
      final mac = PairedMac(
        relay: Uri.parse('wss://relay.example/base'),
        room: _Fixtures.bytes(10, 16),
        macPublic: _Fixtures.bytes(20, 32),
        name: 'Studio',
      );

      expect(await store.loadSeed(), isNull);
      expect(await store.loadMac(), isNull);

      await store.saveSeed(seed);
      await store.saveMac(mac);

      expect(await store.loadSeed(), seed);
      final loaded = await store.loadMac();
      expect(loaded, isNotNull);
      expect(loaded!.relay, mac.relay);
      expect(loaded.room, mac.room);
      expect(loaded.macPublic, mac.macPublic);
      expect(loaded.name, 'Studio');

      await store.clearMac();
      expect(await store.loadMac(), isNull);
      expect(await store.loadSeed(), seed);
    },
  );
}
