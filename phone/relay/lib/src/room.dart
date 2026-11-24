import 'dart:async';
import 'dart:collection';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'envelope.dart';

/// How long the latest `state` envelope per recipient is retained.
const Duration stateCacheTtl = Duration(hours: 24);

/// How long offline `msg` and `hello` envelopes for `mac` are retained.
const Duration offlineQueueTtl = Duration(minutes: 10);

/// Maximum number of queued offline envelopes per room for `mac`.
const int maxOfflineQueueLength = 100;

/// Maximum incoming frames allowed per socket within [rateLimitWindow].
const int maxFramesPerSecond = 20;

/// Sliding window for per-socket rate limiting.
const Duration rateLimitWindow = Duration(seconds: 1);

/// WebSocket close code for malformed or unauthorized envelopes.
const int closeInvalidEnvelope = 4400;

/// WebSocket close code for frames exceeding [maxFrameBytes].
const int closeFrameTooLarge = 4413;

/// WebSocket close code for sockets exceeding [maxFramesPerSecond].
const int closeRateLimited = 4429;

/// A cached or queued raw frame with an expiration timestamp.
class CachedFrame {
  /// Creates a cached frame that expires at [expiresAt].
  const CachedFrame({required this.raw, required this.expiresAt});

  /// The raw JSON envelope text.
  final String raw;

  /// Timestamp at which this entry expires.
  final DateTime expiresAt;

  /// Returns `true` when [now] is at or past [expiresAt].
  bool isExpired(DateTime now) => !now.isBefore(expiresAt);
}

/// An active WebSocket connection bound to a room and role.
class ClientSocket {
  /// Creates a client socket wrapper.
  ClientSocket({
    required this.roomId,
    required this.role,
    required this.channel,
  });

  /// The room ID this socket joined.
  final String roomId;

  /// The role (`mac` or device public key) of this socket.
  final String role;

  /// The underlying WebSocket channel.
  final WebSocketChannel channel;

  final Queue<DateTime> _frameTimes = Queue<DateTime>();

  /// The active incoming stream subscription, if attached.
  StreamSubscription<Object?>? subscription;

  /// Whether this socket has begun closing and should ignore further frames.
  bool closed = false;

  /// Records a frame arrival at [now]; returns `false` if rate-limited.
  bool recordFrame(DateTime now) {
    final cutoff = now.subtract(rateLimitWindow);
    while (_frameTimes.isNotEmpty && !_frameTimes.first.isAfter(cutoff)) {
      _frameTimes.removeFirst();
    }
    if (_frameTimes.length >= maxFramesPerSecond) {
      return false;
    }
    _frameTimes.addLast(now);
    return true;
  }

  /// Sends [raw] to the client if the socket is still open.
  void send(String raw) {
    if (closed) {
      return;
    }
    try {
      channel.sink.add(raw);
    } on StateError {
      closed = true;
    }
  }

  /// Closes the WebSocket connection with optional [code] and [reason].
  void close({int? code, String? reason, bool cancelSubscription = false}) {
    if (closed) {
      return;
    }
    closed = true;
    if (cancelSubscription) {
      final sub = subscription;
      if (sub != null) {
        unawaited(sub.cancel());
      }
    }
    unawaited(channel.sink.close(code, reason));
  }
}

/// Routing state, `state` cache, and offline `mac` queue for a single room.
class Room {
  final Set<ClientSocket> _clients = <ClientSocket>{};
  final Map<String, CachedFrame> _stateCache = <String, CachedFrame>{};
  final Queue<CachedFrame> _macQueue = Queue<CachedFrame>();

  /// Returns `true` when the room holds no sockets, cache entries, or queue.
  bool get isEmpty =>
      _clients.isEmpty && _stateCache.isEmpty && _macQueue.isEmpty;

  /// Number of currently open sockets in this room.
  int get clientCount => _clients.length;

  /// Registers [client] in the room and delivers any cached/queued envelopes.
  void addClient(ClientSocket client, DateTime now) {
    _clients.add(client);
    _deliverCachedState(client, now);
    if (client.role == macRole) {
      _flushMacQueue(client, now);
    }
  }

  /// Removes [client] from the room, returning `true` if it was present.
  bool removeClient(ClientSocket client) => _clients.remove(client);

  /// Routes a validated [envelope] at time [now].
  void route(Envelope envelope, DateTime now) {
    final target = envelope.recipient;
    if (envelope.kind == EnvelopeKind.state) {
      _stateCache[target] = CachedFrame(
        raw: envelope.raw,
        expiresAt: now.add(stateCacheTtl),
      );
    }

    var delivered = false;
    for (final client in _clients.toList()) {
      if (!client.closed && client.role == target) {
        client.send(envelope.raw);
        delivered = true;
      }
    }

    if (!delivered &&
        target == macRole &&
        (envelope.kind == EnvelopeKind.msg ||
            envelope.kind == EnvelopeKind.hello)) {
      _enqueueForMac(envelope.raw, now);
    }
  }

  /// Evicts expired `state` cache entries and expired offline queue entries.
  void sweep(DateTime now) {
    _stateCache.removeWhere((_, entry) => entry.isExpired(now));
    _pruneMacQueue(now);
  }

  /// Closes all open sockets in this room.
  void closeAll() {
    for (final client in _clients.toList()) {
      client.close(cancelSubscription: true);
    }
    _clients.clear();
  }

  void _deliverCachedState(ClientSocket client, DateTime now) {
    final cached = _stateCache[client.role];
    if (cached == null) {
      return;
    }
    if (cached.isExpired(now)) {
      _stateCache.remove(client.role);
      return;
    }
    client.send(cached.raw);
  }

  void _flushMacQueue(ClientSocket client, DateTime now) {
    _pruneMacQueue(now);
    while (_macQueue.isNotEmpty) {
      final entry = _macQueue.removeFirst();
      client.send(entry.raw);
    }
  }

  void _enqueueForMac(String raw, DateTime now) {
    _pruneMacQueue(now);
    while (_macQueue.length >= maxOfflineQueueLength) {
      _macQueue.removeFirst();
    }
    _macQueue.addLast(
      CachedFrame(raw: raw, expiresAt: now.add(offlineQueueTtl)),
    );
  }

  void _pruneMacQueue(DateTime now) {
    while (_macQueue.isNotEmpty && _macQueue.first.isExpired(now)) {
      _macQueue.removeFirst();
    }
  }
}
