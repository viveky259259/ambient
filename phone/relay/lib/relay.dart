import 'dart:async';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'src/envelope.dart';
import 'src/room.dart';

export 'src/envelope.dart'
    show
        Envelope,
        EnvelopeKind,
        isValidNonce,
        isValidRole,
        isValidRoom,
        macRole,
        maxFrameBytes,
        maxHelloNameLength;
export 'src/room.dart'
    show
        closeFrameTooLarge,
        closeInvalidEnvelope,
        closeRateLimited,
        maxFramesPerSecond,
        maxOfflineQueueLength,
        offlineQueueTtl,
        stateCacheTtl;
export 'src/web_app.dart' show WebApp;

/// Supplies the current time; replaceable in tests.
typedef Clock = DateTime Function();

/// Listener invoked when a client connects to or disconnects from a room.
typedef RelayConnectionListener = void Function(String roomId, String role);

/// Default interval between expiration sweeps.
const Duration defaultSweepInterval = Duration(seconds: 60);

/// Default interval for server-side WebSocket ping frames.
const Duration defaultPingInterval = Duration(seconds: 25);

/// Routes Ambient's end-to-end encrypted envelopes between a Mac and its
/// devices without inspecting or decrypting payloads.
class Relay {
  /// Creates a relay instance.
  ///
  /// Supply a custom [clock] in tests to control expiry and rate-limit
  /// timestamps. Call [close] when shutting down to cancel the sweep timer.
  Relay({
    Clock? clock,
    Duration sweepInterval = defaultSweepInterval,
    Duration pingInterval = defaultPingInterval,
    RelayConnectionListener? onConnect,
    RelayConnectionListener? onDisconnect,
  }) : _clock = clock ?? DateTime.now,
       _pingInterval = pingInterval,
       _onConnect = onConnect,
       _onDisconnect = onDisconnect {
    _sweepTimer = Timer.periodic(sweepInterval, (_) => sweep());
  }

  final Clock _clock;
  final Duration _pingInterval;
  final RelayConnectionListener? _onConnect;
  final RelayConnectionListener? _onDisconnect;
  final Map<String, Room> _rooms = <String, Room>{};
  Timer? _sweepTimer;

  /// Shelf handler serving `/healthz` and `/v1/rooms/<room>?as=<role>`.
  Handler get handler => _handleRequest;

  /// Number of rooms currently tracked in memory.
  int get roomCount => _rooms.length;

  /// Removes expired cache and queue entries and forgets empty rooms.
  void sweep() {
    final now = _clock();
    _rooms.removeWhere((_, room) {
      room.sweep(now);
      return room.isEmpty;
    });
  }

  /// Stops the periodic sweep timer and closes all open sockets.
  void close() {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    for (final room in _rooms.values.toList()) {
      room.closeAll();
    }
    _rooms.clear();
  }

  FutureOr<Response> _handleRequest(Request request) {
    final segments = _withoutPrefix(request.url.pathSegments);
    if (request.method == 'GET' &&
        segments.length == 1 &&
        segments.first == 'healthz') {
      return Response.ok('ok');
    }

    if (segments.length >= 2 && segments[0] == 'v1' && segments[1] == 'rooms') {
      return _handleRoomRequest(request, segments);
    }

    return Response.notFound('not found');
  }

  /// The path from `healthz` or `v1` on. A proxy may mount the relay under a prefix (`tailscale serve --set-path
  /// /ambient`), and may or may not strip it before passing the request on.
  List<String> _withoutPrefix(List<String> segments) {
    final start = segments.indexWhere((s) => s == 'v1' || s == 'healthz');

    return start <= 0 ? segments : segments.sublist(start);
  }

  FutureOr<Response> _handleRoomRequest(
    Request request,
    List<String> segments,
  ) {
    if (request.method != 'GET' || segments.length != 3) {
      return Response(400, body: 'bad request');
    }

    final roomId = segments[2];
    final roleValues = request.url.queryParametersAll['as'];
    if (!isValidRoom(roomId) ||
        roleValues == null ||
        roleValues.length != 1 ||
        !isValidRole(roleValues.first)) {
      return Response(400, body: 'invalid room or role');
    }

    final role = roleValues.first;
    final wsHandler = webSocketHandler(
      (WebSocketChannel channel, String? _) =>
          _attachClient(roomId, role, channel),
      pingInterval: _pingInterval,
    );
    return wsHandler(request);
  }

  void _attachClient(String roomId, String role, WebSocketChannel channel) {
    final room = _rooms.putIfAbsent(roomId, Room.new);
    final client = ClientSocket(roomId: roomId, role: role, channel: channel);
    _onConnect?.call(roomId, role);
    room.addClient(client, _clock());

    client.subscription = channel.stream.listen(
      (Object? frame) => _handleFrame(room, client, frame),
      onError: (_) => _detachClient(room, client),
      onDone: () => _detachClient(room, client),
      cancelOnError: true,
    );
  }

  void _handleFrame(Room room, ClientSocket client, Object? frame) {
    if (client.closed) {
      return;
    }

    if (frameByteLength(frame) > maxFrameBytes) {
      _rejectClient(room, client, closeFrameTooLarge, 'frame too large');
      return;
    }

    final now = _clock();
    if (!client.recordFrame(now)) {
      _rejectClient(room, client, closeRateLimited, 'rate limit exceeded');
      return;
    }

    if (frame is! String) {
      _rejectClient(room, client, closeInvalidEnvelope, 'invalid envelope');
      return;
    }

    final envelope = parseEnvelope(frame, expectedFrom: client.role);
    if (envelope == null) {
      _rejectClient(room, client, closeInvalidEnvelope, 'invalid envelope');
      return;
    }

    room.route(envelope, now);
  }

  void _rejectClient(Room room, ClientSocket client, int code, String reason) {
    client.close(code: code, reason: reason);
    _detachClient(room, client);
  }

  void _detachClient(Room room, ClientSocket client) {
    if (!room.removeClient(client)) {
      return;
    }
    client.closed = true;
    if (room.isEmpty) {
      _rooms.remove(client.roomId);
    }
    _onDisconnect?.call(client.roomId, client.role);
  }
}
