import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ambient_relay/relay.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

const String _roomA = 'abcdefghijklmnopqrstuv'; // 22 base64url chars
const String _roomB = '0123456789_-abcdefghij'; // 22 base64url chars
const String _deviceA = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'; // 43
const String _deviceB = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'; // 43
const String _nonce = '0123456789abcdef'; // 16 base64url chars

class _Harness {
  _Harness._({
    required this.relay,
    required this.server,
    required this.now,
    required this.events,
  });

  final Relay relay;
  final HttpServer server;
  DateTime now;
  final List<String> events;
  final List<IOWebSocketChannel> _channels = <IOWebSocketChannel>[];

  static Future<_Harness> start({
    Duration sweepInterval = defaultSweepInterval,
    Duration pingInterval = defaultPingInterval,
  }) async {
    var current = DateTime.utc(2026, 11, 24, 12, 0, 0);
    final events = <String>[];
    late final _Harness harness;
    final relay = Relay(
      clock: () => harness.now,
      sweepInterval: sweepInterval,
      pingInterval: pingInterval,
      onConnect: (room, role) => events.add('connect:$room:$role'),
      onDisconnect: (room, role) => events.add('disconnect:$room:$role'),
    );
    final server = await shelf_io.serve(
      relay.handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    harness = _Harness._(
      relay: relay,
      server: server,
      now: current,
      events: events,
    );
    return harness;
  }

  Uri wsUri(String room, String role) => Uri(
    scheme: 'ws',
    host: server.address.host,
    port: server.port,
    path: '/v1/rooms/$room',
    queryParameters: <String, String>{'as': role},
  );

  Future<IOWebSocketChannel> connect(String room, String role) async {
    final channel = IOWebSocketChannel.connect(wsUri(room, role));
    _channels.add(channel);
    await channel.ready;
    return channel;
  }

  Future<HttpClientResponse> getRaw(
    String pathAndQuery, {
    bool wsHeaders = false,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse('http://${server.address.host}:${server.port}$pathAndQuery'),
      );
      if (wsHeaders) {
        request.headers.set('Connection', 'Upgrade');
        request.headers.set('Upgrade', 'websocket');
        request.headers.set('Sec-WebSocket-Version', '13');
        request.headers.set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==');
      }
      return await request.close();
    } finally {
      client.close(force: false);
    }
  }

  Future<void> dispose() async {
    for (final channel in _channels) {
      unawaited(channel.sink.close());
    }
    relay.close();
    await server.close(force: true);
  }
}

String _encodeMsg({
  required String from,
  required String to,
  String c = 'payload',
  String n = _nonce,
}) => jsonEncode(<String, Object?>{
  'v': 1,
  'kind': 'msg',
  'from': from,
  'to': to,
  'n': n,
  'c': c,
});

String _encodeState({
  required String from,
  required String to,
  String c = 'state-data',
  String n = _nonce,
}) => jsonEncode(<String, Object?>{
  'v': 1,
  'kind': 'state',
  'from': from,
  'to': to,
  'n': n,
  'c': c,
});

String _encodeHello({
  required String from,
  String to = macRole,
  String proof = 'proof-value',
  String? name,
}) => jsonEncode(<String, Object?>{
  'v': 1,
  'kind': 'hello',
  'from': from,
  'to': to,
  'proof': proof,
  if (name != null) 'name': name,
});

Future<int?> _expectCloseCode(IOWebSocketChannel channel) async {
  await channel.stream.drain<void>();
  return channel.closeCode;
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late _Harness harness;

  setUp(() async {
    harness = await _Harness.start();
  });

  tearDown(() async {
    await harness.dispose();
  });

  group('HTTP endpoints and handshake validation', () {
    test('GET /healthz returns 200 ok', () async {
      final response = await harness.getRaw('/healthz');
      final body = await utf8.decodeStream(response);
      expect(response.statusCode, HttpStatus.ok);
      expect(body, 'ok');
    });

    test('serves under a path prefix, as behind tailscale serve', () async {
      final health = await harness.getRaw('/ambient/healthz');
      expect(await utf8.decodeStream(health), 'ok');

      final upgrade = await harness.getRaw(
        '/ambient/v1/rooms/$_roomA?as=mac',
        wsHeaders: true,
      );
      await upgrade.drain<void>();
      expect(upgrade.statusCode, HttpStatus.switchingProtocols);

      final bad = await harness.getRaw('/ambient/v1/rooms/short?as=mac');
      await bad.drain<void>();
      expect(bad.statusCode, HttpStatus.badRequest);
    });

    test('unknown route returns 404', () async {
      final response = await harness.getRaw('/unknown');
      await response.drain<void>();
      expect(response.statusCode, HttpStatus.notFound);
    });

    test('rejects invalid room or role with 400 before upgrading', () async {
      final badPaths = <String>[
        '/v1/rooms/short?as=mac',
        '/v1/rooms/${_roomA}x?as=mac', // 23 chars
        '/v1/rooms/abcdefghijklmnopqrstu=?as=mac', // padding not allowed
        '/v1/rooms/$_roomA', // missing as
        '/v1/rooms/$_roomA?as=invalid',
        '/v1/rooms/$_roomA?as=${_deviceA.substring(0, 42)}', // 42 chars
        '/v1/rooms/$_roomA?as=${_deviceA}A', // 44 chars
        '/v1/rooms/$_roomA?as=mac&as=$_deviceA', // duplicate as
        '/v1/rooms/$_roomA/extra?as=mac',
      ];

      for (final path in badPaths) {
        final response = await harness.getRaw(path, wsHeaders: true);
        await response.drain<void>();
        expect(
          response.statusCode,
          HttpStatus.badRequest,
          reason: 'Expected 400 for $path',
        );
      }
      expect(harness.relay.roomCount, 0);
    });

    test('connect and disconnect callbacks fire once per socket', () async {
      final socket = await harness.connect(_roomA, macRole);
      expect(harness.events, contains('connect:$_roomA:$macRole'));

      await socket.sink.close();
      await _waitUntil(
        () => harness.events.contains('disconnect:$_roomA:$macRole'),
      );
      expect(
        harness.events.where((e) => e == 'disconnect:$_roomA:$macRole'),
        hasLength(1),
      );
    });
  });

  group('Envelope validation', () {
    test('closes with 4400 on malformed or invalid envelopes', () async {
      final invalidFrames = <Object>[
        'not json',
        '[]',
        '42',
        <int>[1, 2, 3], // binary frame
        jsonEncode(<String, Object?>{
          'v': 2,
          'kind': 'msg',
          'from': _deviceA,
          'to': macRole,
          'n': _nonce,
          'c': 'x',
        }),
        jsonEncode(<String, Object?>{
          'v': 1,
          'kind': 'unknown',
          'from': _deviceA,
          'to': macRole,
          'n': _nonce,
          'c': 'x',
        }),
        // Device spoofing mac
        _encodeMsg(from: macRole, to: _deviceB),
        // Device spoofing another device
        _encodeMsg(from: _deviceB, to: macRole),
        // Invalid `to`
        _encodeMsg(from: _deviceA, to: 'bad-role'),
        // hello missing proof
        jsonEncode(<String, Object?>{
          'v': 1,
          'kind': 'hello',
          'from': _deviceA,
          'to': macRole,
        }),
        // hello empty proof
        _encodeHello(from: _deviceA, proof: ''),
        // hello name > 64 chars
        _encodeHello(from: _deviceA, name: 'x' * 65),
        // hello non-string name
        jsonEncode(<String, Object?>{
          'v': 1,
          'kind': 'hello',
          'from': _deviceA,
          'to': macRole,
          'proof': 'ok',
          'name': 123,
        }),
        // msg bad nonce length
        _encodeMsg(from: _deviceA, to: macRole, n: 'short'),
        // msg bad nonce chars
        _encodeMsg(from: _deviceA, to: macRole, n: '0123456789abcde='),
        // msg empty ciphertext
        _encodeMsg(from: _deviceA, to: macRole, c: ''),
        // state missing c
        jsonEncode(<String, Object?>{
          'v': 1,
          'kind': 'state',
          'from': _deviceA,
          'to': macRole,
          'n': _nonce,
        }),
      ];

      for (final frame in invalidFrames) {
        final socket = await harness.connect(_roomA, _deviceA);
        socket.sink.add(frame);
        final code = await _expectCloseCode(socket);
        expect(
          code,
          closeInvalidEnvelope,
          reason: 'Expected 4400 for frame: $frame',
        );
      }
    });

    test('enforces envelope direction rules with 4400', () async {
      final forbiddenFromDevice = <String>[
        // device -> device msg
        _encodeMsg(from: _deviceA, to: _deviceB, c: 'peer-msg'),
        // device -> self msg
        _encodeMsg(from: _deviceA, to: _deviceA, c: 'self-msg'),
        // device -> device hello
        _encodeHello(from: _deviceA, to: _deviceB, name: 'Phone'),
        // device -> mac state
        _encodeState(from: _deviceA, to: macRole, c: 'fake-state'),
        // device -> device state (would poison another device's cache)
        _encodeState(from: _deviceA, to: _deviceB, c: 'poison-state'),
      ];

      for (final frame in forbiddenFromDevice) {
        final socket = await harness.connect(_roomA, _deviceA);
        socket.sink.add(frame);
        expect(
          await _expectCloseCode(socket),
          closeInvalidEnvelope,
          reason: 'Expected 4400 from device for frame: $frame',
        );
      }

      final forbiddenFromMac = <String>[
        // mac -> mac msg
        _encodeMsg(from: macRole, to: macRole, c: 'loopback'),
        // mac -> mac state
        _encodeState(from: macRole, to: macRole, c: 'loopback-state'),
        // mac -> device hello
        _encodeHello(from: macRole, to: _deviceA, name: 'Mac'),
        // mac -> mac hello
        _encodeHello(from: macRole, to: macRole, name: 'Mac'),
        // mac -> device state missing c
        jsonEncode(<String, Object?>{
          'v': 1,
          'kind': 'state',
          'from': macRole,
          'to': _deviceA,
          'n': _nonce,
        }),
      ];

      for (final frame in forbiddenFromMac) {
        final socket = await harness.connect(_roomA, macRole);
        socket.sink.add(frame);
        expect(
          await _expectCloseCode(socket),
          closeInvalidEnvelope,
          reason: 'Expected 4400 from mac for frame: $frame',
        );
      }
    });

    test('accepts hello with name up to 64 chars and without name', () async {
      final mac = await harness.connect(_roomA, macRole);
      final device = await harness.connect(_roomA, _deviceA);
      final received = <String>[];
      final completer = Completer<void>();

      mac.stream.listen((Object? data) {
        received.add(data! as String);
        if (received.length == 2 && !completer.isCompleted) {
          completer.complete();
        }
      });

      final h1 = _encodeHello(from: _deviceA);
      final h2 = _encodeHello(from: _deviceA, name: 'n' * 64);
      device.sink.add(h1);
      device.sink.add(h2);

      await completer.future.timeout(const Duration(seconds: 2));
      expect(received, <String>[h1, h2]);
    });
  });

  group('Routing', () {
    test('routes to matching role in same room and isolates rooms', () async {
      final macA = await harness.connect(_roomA, macRole);
      final devA1 = await harness.connect(_roomA, _deviceA);
      final devA2 = await harness.connect(_roomA, _deviceA); // second tab
      final devB = await harness.connect(_roomA, _deviceB);
      final otherRoomDevA = await harness.connect(_roomB, _deviceA);

      final devA1Received = <String>[];
      final devA2Received = <String>[];
      final devBReceived = <String>[];
      final otherRoomReceived = <String>[];
      final macReceived = <String>[];

      final bothTabs = Completer<void>();
      void checkTabs() {
        if (devA1Received.length == 1 &&
            devA2Received.length == 1 &&
            !bothTabs.isCompleted) {
          bothTabs.complete();
        }
      }

      devA1.stream.listen((Object? d) {
        devA1Received.add(d! as String);
        checkTabs();
      });
      devA2.stream.listen((Object? d) {
        devA2Received.add(d! as String);
        checkTabs();
      });
      devB.stream.listen((Object? d) => devBReceived.add(d! as String));
      otherRoomDevA.stream.listen(
        (Object? d) => otherRoomReceived.add(d! as String),
      );
      final macGotHello = Completer<void>();
      macA.stream.listen((Object? d) {
        macReceived.add(d! as String);
        if (!macGotHello.isCompleted) {
          macGotHello.complete();
        }
      });

      final msgToDevA = _encodeMsg(from: macRole, to: _deviceA, c: 'for-a');
      macA.sink.add(msgToDevA);
      await bothTabs.future.timeout(const Duration(seconds: 2));

      final hello = _encodeHello(from: _deviceA, to: macRole, name: 'Phone');
      devA1.sink.add(hello);
      await macGotHello.future.timeout(const Duration(seconds: 2));

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(devA1Received, <String>[msgToDevA]);
      expect(devA2Received, <String>[msgToDevA]);
      expect(devBReceived, isEmpty);
      expect(otherRoomReceived, isEmpty);
      expect(macReceived, <String>[hello]);
    });
  });

  group('State cache', () {
    test(
      'delivers latest cached state on connect and replaces older',
      () async {
        final mac = await harness.connect(_roomA, macRole);
        final first = _encodeState(from: macRole, to: _deviceA, c: 'state-1');
        final second = _encodeState(from: macRole, to: _deviceA, c: 'state-2');
        final forB = _encodeState(from: macRole, to: _deviceB, c: 'state-b');

        mac.sink.add(first);
        mac.sink.add(second);
        mac.sink.add(forB);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final devA = await harness.connect(_roomA, _deviceA);
        final firstFrame = await devA.stream.first.timeout(
          const Duration(seconds: 2),
        );
        expect(firstFrame, second);

        final devB = await harness.connect(_roomA, _deviceB);
        final bFrame = await devB.stream.first.timeout(
          const Duration(seconds: 2),
        );
        expect(bFrame, forB);
      },
    );

    test('state cache expires after 24 hours on fake clock', () async {
      final mac = await harness.connect(_roomA, macRole);
      mac.sink.add(_encodeState(from: macRole, to: _deviceA, c: 'stale'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      harness.now = harness.now.add(stateCacheTtl);

      final devA = await harness.connect(_roomA, _deviceA);
      final received = <Object?>[];
      devA.stream.listen(received.add);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(received, isEmpty);
    });
  });

  group('Offline Mac queue', () {
    test(
      'queues msg and hello in order while Mac is offline and flushes',
      () async {
        final dev = await harness.connect(_roomA, _deviceA);
        final h = _encodeHello(from: _deviceA, name: 'iPhone');
        final m1 = _encodeMsg(from: _deviceA, to: macRole, c: 'msg-1');
        final m2 = _encodeMsg(from: _deviceA, to: macRole, c: 'msg-2');

        dev.sink.add(h);
        dev.sink.add(m1);
        dev.sink.add(m2);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final mac = await harness.connect(_roomA, macRole);
        final received = await mac.stream
            .take(3)
            .toList()
            .timeout(const Duration(seconds: 2));
        expect(received, <String>[h, m1, m2]);

        // Queue is now empty; a second Mac reconnect gets nothing.
        await mac.sink.close();
        final mac2 = await harness.connect(_roomA, macRole);
        final later = <Object?>[];
        mac2.stream.listen(later.add);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(later, isEmpty);
      },
    );

    test('caps offline queue at 100 per room dropping oldest first', () async {
      final dev = await harness.connect(_roomA, _deviceA);
      final sent = <String>[];

      // Send 115 messages, advancing clock every 20 to stay within 20/s limit.
      for (var i = 0; i < 115; i++) {
        if (i > 0 && i % 20 == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          harness.now = harness.now.add(const Duration(seconds: 1));
        }
        final frame = _encodeMsg(from: _deviceA, to: macRole, c: 'm-$i');
        sent.add(frame);
        dev.sink.add(frame);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final mac = await harness.connect(_roomA, macRole);
      final received = await mac.stream
          .take(maxOfflineQueueLength)
          .toList()
          .timeout(const Duration(seconds: 2));
      expect(received, sent.sublist(15));
    });

    test('drops offline queued messages older than 10 minutes', () async {
      final dev = await harness.connect(_roomA, _deviceA);
      final oldMsg = _encodeMsg(from: _deviceA, to: macRole, c: 'old');
      dev.sink.add(oldMsg);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // Advance 6 minutes, send a fresh message.
      harness.now = harness.now.add(const Duration(minutes: 6));
      final freshMsg = _encodeMsg(from: _deviceA, to: macRole, c: 'fresh');
      dev.sink.add(freshMsg);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // Advance 4 more minutes: oldMsg is now 10 min old (expired), freshMsg is 4 min old.
      harness.now = harness.now.add(const Duration(minutes: 4));

      final mac = await harness.connect(_roomA, macRole);
      final received = <Object?>[];
      final gotFresh = Completer<void>();
      mac.stream.listen((Object? data) {
        received.add(data);
        if (!gotFresh.isCompleted) {
          gotFresh.complete();
        }
      });

      await gotFresh.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(received, <String>[freshMsg]);
    });
  });

  group('Limits', () {
    test(
      'closes with 4413 when frame exceeds 1 MiB and accepts <= 1 MiB',
      () async {
        final mac = await harness.connect(_roomA, macRole);
        final dev = await harness.connect(_roomA, _deviceA);

        // Build an exact 1 MiB valid frame.
        final template = _encodeMsg(from: _deviceA, to: macRole, c: '');
        final maxCipherLen = maxFrameBytes - template.length;
        final exactMaxFrame = _encodeMsg(
          from: _deviceA,
          to: macRole,
          c: 'a' * maxCipherLen,
        );
        expect(utf8.encode(exactMaxFrame).length, maxFrameBytes);

        final received = Completer<String>();
        mac.stream.listen((Object? data) {
          if (!received.isCompleted) {
            received.complete(data! as String);
          }
        });

        dev.sink.add(exactMaxFrame);
        expect(
          await received.future.timeout(const Duration(seconds: 2)),
          exactMaxFrame,
        );

        // 1 byte over 1 MiB -> close 4413.
        final oversizeFrame = _encodeMsg(
          from: _deviceA,
          to: macRole,
          c: 'a' * (maxCipherLen + 1),
        );
        expect(utf8.encode(oversizeFrame).length, maxFrameBytes + 1);
        dev.sink.add(oversizeFrame);
        expect(await _expectCloseCode(dev), closeFrameTooLarge);
      },
    );

    test('closes with 4429 when exceeding 20 frames per second', () async {
      final mac = await harness.connect(_roomA, macRole);
      final dev = await harness.connect(_roomA, _deviceA);
      final received = <String>[];
      final gotTwenty = Completer<void>();
      mac.stream.listen((Object? data) {
        received.add(data! as String);
        if (received.length == 20 && !gotTwenty.isCompleted) {
          gotTwenty.complete();
        }
      });

      // 20 frames in the same second are allowed.
      for (var i = 0; i < 20; i++) {
        dev.sink.add(_encodeMsg(from: _deviceA, to: macRole, c: 'ok-$i'));
      }
      await gotTwenty.future.timeout(const Duration(seconds: 2));

      // Advancing 1 second resets the sliding window.
      harness.now = harness.now.add(const Duration(seconds: 1));
      for (var i = 0; i < 20; i++) {
        dev.sink.add(_encodeMsg(from: _deviceA, to: macRole, c: 'next-$i'));
      }
      // 21st frame within the same second triggers 4429.
      dev.sink.add(_encodeMsg(from: _deviceA, to: macRole, c: 'flood'));
      expect(await _expectCloseCode(dev), closeRateLimited);
    });
  });

  group('Room cleanup and sweep', () {
    test('forgets empty room immediately on disconnect', () async {
      final dev = await harness.connect(_roomA, _deviceA);
      expect(harness.relay.roomCount, 1);

      await dev.sink.close();
      await _waitUntil(() => harness.relay.roomCount == 0);
      expect(harness.relay.roomCount, 0);
    });

    test(
      'sweep removes expired state cache and offline queue and forgets rooms',
      () async {
        final shortSweep = await _Harness.start(
          sweepInterval: const Duration(milliseconds: 25),
        );
        addTearDown(shortSweep.dispose);

        // Room A: cached state only.
        final mac = await shortSweep.connect(_roomA, macRole);
        mac.sink.add(_encodeState(from: macRole, to: _deviceA, c: 'cached'));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await mac.sink.close();

        // Room B: offline queued message only.
        final devB = await shortSweep.connect(_roomB, _deviceA);
        devB.sink.add(_encodeMsg(from: _deviceA, to: macRole, c: 'queued'));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await devB.sink.close();

        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(shortSweep.relay.roomCount, 2);

        // After 10 minutes, room B's queue expires and periodic sweep forgets room B.
        shortSweep.now = shortSweep.now.add(offlineQueueTtl);
        await _waitUntil(() => shortSweep.relay.roomCount == 1);
        expect(shortSweep.relay.roomCount, 1);

        // After 24 hours total, room A's state cache expires and periodic sweep forgets room A.
        shortSweep.now = shortSweep.now.add(stateCacheTtl);
        await _waitUntil(() => shortSweep.relay.roomCount == 0);
        expect(shortSweep.relay.roomCount, 0);
      },
    );

    test('manual sweep removes expired entries on fake clock', () async {
      final dev = await harness.connect(_roomA, _deviceA);
      dev.sink.add(_encodeMsg(from: _deviceA, to: macRole, c: 'queued'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await dev.sink.close();
      await _waitUntil(
        () => harness.events.contains('disconnect:$_roomA:$_deviceA'),
      );

      expect(harness.relay.roomCount, 1);
      harness.now = harness.now.add(offlineQueueTtl);
      harness.relay.sweep();
      expect(harness.relay.roomCount, 0);
    });
  });

  group('Server-side ping', () {
    test('defaults to 25 s ping and 60 s sweep intervals', () {
      expect(defaultPingInterval, const Duration(seconds: 25));
      expect(defaultSweepInterval, const Duration(seconds: 60));
    });

    test(
      'sends RFC 6455 ping control frames on the configured interval',
      () async {
        final pingHarness = await _Harness.start(
          pingInterval: const Duration(milliseconds: 50),
        );
        addTearDown(pingHarness.dispose);

        final socket = await Socket.connect(
          pingHarness.server.address,
          pingHarness.server.port,
        );
        addTearDown(socket.destroy);

        socket.write(
          'GET /v1/rooms/$_roomA?as=mac HTTP/1.1\r\n'
          'Host: localhost\r\n'
          'Upgrade: websocket\r\n'
          'Connection: Upgrade\r\n'
          'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n'
          'Sec-WebSocket-Version: 13\r\n\r\n',
        );
        await socket.flush();

        final buffer = <int>[];
        final pingReceived = Completer<void>();
        socket.listen((List<int> chunk) {
          buffer.addAll(chunk);
          final headerEnd = _indexOfHeaderEnd(buffer);
          if (headerEnd != -1) {
            final body = buffer.sublist(headerEnd + 4);
            // RFC 6455 FIN=1 + opcode 0x9 (ping) = 0x89.
            if (body.isNotEmpty &&
                body.first == 0x89 &&
                !pingReceived.isCompleted) {
              pingReceived.complete();
            }
          }
        });

        await pingReceived.future.timeout(const Duration(seconds: 2));
      },
    );
  });
}

int _indexOfHeaderEnd(List<int> bytes) {
  for (var i = 0; i <= bytes.length - 4; i++) {
    if (bytes[i] == 13 &&
        bytes[i + 1] == 10 &&
        bytes[i + 2] == 13 &&
        bytes[i + 3] == 10) {
      return i;
    }
  }
  return -1;
}
