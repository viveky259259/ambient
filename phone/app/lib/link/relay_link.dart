// ReviewLink over the Ambient WebSocket relay: pairing, encryption, requests, liveness and reconnects.
import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../protocol/models.dart';
import '../protocol/pairing.dart';
import '../protocol/phone_crypto.dart';
import 'device_store.dart';
import 'review_link.dart';

typedef SocketFactory = WebSocketChannel Function(Uri uri);
typedef Clock = DateTime Function();
typedef TimerFactory = Timer Function(
  Duration duration,
  void Function() callback,
);

const _badCodeMessage = "That isn't an Ambient pairing code.";
const _pairTimeoutMessage =
    "Your Mac didn't answer. Check that Ambient is open and the code is fresh.";
const _requestTimeoutMessage = "Your Mac didn't answer.";

const _pairTimeout = Duration(seconds: 20);
const _requestTimeout = Duration(seconds: 15);

/// Typing into a chat brings it to the front in its app first, which can take a while.
const _deliveryTimeout = Duration(seconds: 30);
const _livenessTimeout = Duration(seconds: 90);
const _backoffSeconds = [1, 2, 4, 8, 16, 30];

class _DeviceIdentity {
  const _DeviceIdentity({
    required this.keyPair,
    required this.publicBytes,
    required this.publicB64,
    this.unsavedSeed,
  });

  final SimpleKeyPair keyPair;
  final Uint8List publicBytes;
  final String publicB64;
  final Uint8List? unsavedSeed;
}

class _PendingRequest {
  const _PendingRequest(this.outcome, this.timer);

  final ValueNotifier<Outcome> outcome;
  final Timer timer;
}

class _EnvelopeHeader {
  const _EnvelopeHeader({
    required this.kind,
    required this.nonce,
    required this.sealed,
  });

  final String kind;
  final Uint8List nonce;
  final Uint8List sealed;
}

class _OpenedEnvelope {
  const _OpenedEnvelope(this.kind, this.payload);

  final String kind;
  final Map<String, Object?> payload;
}

class _PairingTarget {
  const _PairingTarget({
    required this.link,
    required this.identity,
    required this.sessionKey,
    required this.proof,
    required this.epoch,
  });

  final PairingLink link;
  final _DeviceIdentity identity;
  final SecretKey sessionKey;
  final Uint8List proof;
  final int epoch;
}

class _PairingAccepted {
  const _PairingAccepted({
    required this.target,
    required this.channel,
    required this.subscription,
    required this.initialState,
  });

  final _PairingTarget target;
  final WebSocketChannel channel;
  final StreamSubscription<Object?> subscription;
  final MacState initialState;
}

class _PairingRunState {
  final Completer<String?> completer = Completer<String?>();
  bool accepted = false;
  StreamSubscription<Object?>? subscription;
  Timer? timer;
}

/// Connects the phone or web app to a paired Mac through the encrypted relay.
class RelayLink extends ReviewLink {
  RelayLink({
    DeviceStore? store,
    SocketFactory? connect,
    Clock? clock,
    TimerFactory? timer,
  }) : _store = store ?? SharedPreferencesDeviceStore(),
       _connect = connect ?? WebSocketChannel.connect,
       _clock = clock ?? DateTime.now,
       _createTimer = timer ?? Timer.new {
    unawaited(start());
  }

  final DeviceStore _store;
  final SocketFactory _connect;
  final Clock _clock;
  final TimerFactory _createTimer;

  Future<void>? _startFuture;
  bool _disposed = false;
  int _epoch = 0;

  LinkStatus _status = LinkStatus.unpaired;
  MacState _rawState = MacState.empty;
  MacState _visibleState = MacState.empty;
  DateTime? _lastSeen;

  _DeviceIdentity? _identity;
  PairedMac? _mac;
  SecretKey? _sessionKey;

  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _subscription;
  Future<void> _frameQueue = Future<void>.value();

  Timer? _livenessTimer;
  Timer? _reconnectTimer;
  int _backoffIndex = 0;

  void Function()? _cancelActivePairing;

  final Map<String, _PendingRequest> _pending = {};
  final Set<String> _hiddenAskIds = {};
  final Set<String> _hiddenReviewIds = {};

  static String _deviceName() {
    if (kIsWeb) return 'Browser';
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return 'Phone';
    }
    return 'Desktop';
  }

  @override
  LinkStatus get status {
    if (_status == LinkStatus.online &&
        _lastSeen != null &&
        _clock().difference(_lastSeen!) >= _livenessTimeout) {
      return LinkStatus.offline;
    }
    return _status;
  }

  @override
  MacState get state => _visibleState;

  @override
  DateTime? get lastSeen => _lastSeen;

  @override
  String? get macName {
    final mac = _mac;
    if (mac == null) return null;
    return _rawState.mac.isNotEmpty ? _rawState.mac : mac.name;
  }

  /// Loads persisted pairing info and connects if a Mac is saved.
  Future<void> start() {
    return _startFuture ??= _start();
  }

  Future<void> _start() async {
    final epoch = _epoch;
    final seed = await _store.loadSeed();
    if (_disposed || _epoch != epoch) return;

    if (seed != null) {
      _identity = await _identityFromSeed(seed);
      if (_disposed || _epoch != epoch) return;
    }

    final mac = await _store.loadMac();
    if (_disposed || _epoch != epoch) return;

    if (mac == null || _identity == null) {
      _setStatus(LinkStatus.unpaired);
      return;
    }

    final identity = _identity!;
    final key = await PhoneCrypto.sessionKey(
      own: identity.keyPair,
      otherPublic: mac.macPublic,
      room: mac.room,
      macPublic: mac.macPublic,
      devicePublic: identity.publicBytes,
    );
    if (_disposed || _epoch != epoch) return;

    _mac = mac;
    _sessionKey = key;
    _setStatus(LinkStatus.connecting);
    _openSocket(sendRefresh: false);
  }

  @override
  Future<String?> pair(String link) async {
    final parsed = PairingLink.parse(link);
    if (parsed == null) return _badCodeMessage;

    await start();
    if (_disposed) return _pairTimeoutMessage;

    _cancelActivePairing?.call();
    final pairEpoch = _epoch;
    final identity = await _identityForPairing();
    if (_disposed || _epoch != pairEpoch) return _pairTimeoutMessage;

    final sessionKey = await PhoneCrypto.sessionKey(
      own: identity.keyPair,
      otherPublic: parsed.macPublic,
      room: parsed.room,
      macPublic: parsed.macPublic,
      devicePublic: identity.publicBytes,
    );
    final proof = await PhoneCrypto.pairingProof(
      token: parsed.token,
      devicePublic: identity.publicBytes,
      room: parsed.room,
    );
    if (_disposed || _epoch != pairEpoch) return _pairTimeoutMessage;

    return _runPairingHandshake(
      _PairingTarget(
        link: parsed,
        identity: identity,
        sessionKey: sessionKey,
        proof: proof,
        epoch: pairEpoch,
      ),
    );
  }

  Future<_DeviceIdentity> _identityFromSeed(Uint8List seed) async {
    final keyPair = await PhoneCrypto.keyPairFromSeed(seed);
    final publicBytes = await PhoneCrypto.publicBytes(keyPair);
    return _DeviceIdentity(
      keyPair: keyPair,
      publicBytes: publicBytes,
      publicB64: b64u(publicBytes),
    );
  }

  Future<_DeviceIdentity> _identityForPairing() async {
    final existing = _identity;
    if (existing != null) return existing;

    final savedSeed = await _store.loadSeed();
    if (savedSeed != null) return _identityFromSeed(savedSeed);

    final keyPair = await PhoneCrypto.newKeyPair();
    final seed = Uint8List.fromList(await keyPair.extractPrivateKeyBytes());
    final publicBytes = await PhoneCrypto.publicBytes(keyPair);
    return _DeviceIdentity(
      keyPair: keyPair,
      publicBytes: publicBytes,
      publicB64: b64u(publicBytes),
      unsavedSeed: seed,
    );
  }

  Future<String?> _runPairingHandshake(_PairingTarget target) async {
    final channel = _tryConnect(
      target.link.socketFor(target.identity.publicB64),
    );
    if (channel == null) return _pairTimeoutMessage;

    final state = _PairingRunState();

    void abortPairing() {
      if (state.accepted || state.completer.isCompleted) return;
      state.timer?.cancel();
      if (_cancelActivePairing == abortPairing) _cancelActivePairing = null;
      _closeChannel(state.subscription, channel);
      state.completer.complete(_pairTimeoutMessage);
    }

    _cancelActivePairing = abortPairing;
    state.timer = _createTimer(_pairTimeout, abortPairing);
    state.subscription = _listenForPairingState(
      target,
      channel,
      state,
      abortPairing,
    );

    _watchChannelReady(channel, abortPairing);
    if (!_sendHello(channel, target)) {
      abortPairing();
    }
    return state.completer.future;
  }

  StreamSubscription<Object?> _listenForPairingState(
    _PairingTarget target,
    WebSocketChannel channel,
    _PairingRunState state,
    void Function() abortPairing,
  ) {
    var queue = Future<void>.value();
    return channel.stream.listen(
      (raw) {
        queue = queue.then((_) async {
          if (state.accepted || state.completer.isCompleted || _disposed) {
            return;
          }
          final macState = await _tryOpenState(
            raw,
            target.sessionKey,
            target.identity.publicB64,
          );
          if (macState == null ||
              state.accepted ||
              state.completer.isCompleted) {
            return;
          }
          state.accepted = true;
          state.timer?.cancel();
          if (_cancelActivePairing == abortPairing) _cancelActivePairing = null;
          state.subscription?.pause();
          final adopted = await _adoptPairedMac(
            _PairingAccepted(
              target: target,
              channel: channel,
              subscription: state.subscription!,
              initialState: macState,
            ),
          );
          if (!state.completer.isCompleted) {
            state.completer.complete(adopted ? null : _pairTimeoutMessage);
          }
        });
      },
      onError: (Object error) {
        _log('pairing stream error');
        abortPairing();
      },
      onDone: abortPairing,
      cancelOnError: true,
    );
  }

  bool _sendHello(WebSocketChannel channel, _PairingTarget target) {
    try {
      channel.sink.add(
        jsonEncode({
          'v': 1,
          'kind': 'hello',
          'from': target.identity.publicB64,
          'to': 'mac',
          'proof': b64u(target.proof),
          'name': _deviceName(),
        }),
      );
      return true;
    } on Object {
      _log('failed to send hello');
      return false;
    }
  }

  Future<bool> _adoptPairedMac(_PairingAccepted accepted) async {
    final target = accepted.target;
    final unsavedSeed = target.identity.unsavedSeed;
    if (unsavedSeed != null) {
      await _store.saveSeed(unsavedSeed);
    }
    if (_disposed || _epoch != target.epoch) {
      _closeChannel(accepted.subscription, accepted.channel);
      return false;
    }

    final pairedMac = PairedMac.fromPairing(target.link);
    await _store.saveMac(pairedMac);
    if (_disposed || _epoch != target.epoch) {
      _closeChannel(accepted.subscription, accepted.channel);
      return false;
    }

    _closeActiveSocket();
    _cancelTimer(_reconnectTimer);
    _reconnectTimer = null;
    _failPendingRequests();

    _epoch++;
    final activeEpoch = _epoch;
    _identity = _DeviceIdentity(
      keyPair: target.identity.keyPair,
      publicBytes: target.identity.publicBytes,
      publicB64: target.identity.publicB64,
    );
    _mac = pairedMac;
    _sessionKey = target.sessionKey;
    _channel = accepted.channel;
    _subscription = accepted.subscription;
    _frameQueue = Future<void>.value();

    _bindActiveStream(accepted.subscription, accepted.channel, activeEpoch);
    _applyState(accepted.initialState);
    accepted.subscription.resume();
    return true;
  }

  void _bindActiveStream(
    StreamSubscription<Object?> subscription,
    WebSocketChannel channel,
    int epoch,
  ) {
    subscription
      ..onData((raw) => _onFrame(channel, epoch, raw))
      ..onError((Object error) {
        _log('socket stream error (${error.runtimeType})');
        _onSocketClosed(channel, epoch);
      })
      ..onDone(() => _onSocketClosed(channel, epoch));
  }

  @override
  Future<void> unpair() async {
    _epoch++;
    _cancelActivePairing?.call();
    _cancelActivePairing = null;
    _cancelTimer(_reconnectTimer);
    _reconnectTimer = null;
    _cancelTimer(_livenessTimer);
    _livenessTimer = null;
    _failPendingRequests();
    _closeActiveSocket();

    _mac = null;
    _sessionKey = null;
    _rawState = MacState.empty;
    _visibleState = MacState.empty;
    _hiddenAskIds.clear();
    _hiddenReviewIds.clear();
    _lastSeen = null;
    _backoffIndex = 0;

    await _store.clearMac();
    if (_disposed) return;

    _status = LinkStatus.unpaired;
    notifyListeners();
  }

  @override
  ValueListenable<Outcome> answer(Ask ask, {required bool allow}) {
    if (_mac != null && _sessionKey != null) {
      _hiddenAskIds.add(ask.id);
      _rebuildVisibleState();
      if (!_disposed) notifyListeners();
    }
    return _sendRequest(Requests.answer(ask.id, allow));
  }

  @override
  ValueListenable<Outcome> markReviewed(Review review) {
    if (_mac != null && _sessionKey != null) {
      _hiddenReviewIds.add(review.id);
      _rebuildVisibleState();
      if (!_disposed) notifyListeners();
    }
    return _sendRequest(Requests.reviewed(review.id));
  }

  @override
  ValueListenable<Outcome> sendBack(Review review, String text) {
    if (_mac != null && _sessionKey != null) {
      _hiddenReviewIds.add(review.id);
      _rebuildVisibleState();
      if (!_disposed) notifyListeners();
    }
    return _sendRequest(
      Requests.sendBack(review.id, text),
      timeout: _deliveryTimeout,
    );
  }

  @override
  ValueListenable<Outcome> message(AgentSession session, String text) =>
      _sendRequest(
        Requests.message(session.id, text),
        timeout: _deliveryTimeout,
      );

  @override
  ValueListenable<Outcome> screenshot(AgentSession session) =>
      _sendRequest(Requests.screenshot(session.id), timeout: _deliveryTimeout);

  @override
  ValueListenable<Outcome> chat(AgentSession session) =>
      _sendRequest(Requests.chat(session.id));

  @override
  void refresh() {
    if (_disposed ||
        _channel == null ||
        _sessionKey == null ||
        _identity == null) {
      return;
    }
    unawaited(_sealAndSend(Requests.refresh()));
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _cancelActivePairing?.call();
    _cancelActivePairing = null;
    _cancelTimer(_reconnectTimer);
    _reconnectTimer = null;
    _cancelTimer(_livenessTimer);
    _livenessTimer = null;
    for (final pending in _pending.values) {
      pending.timer.cancel();
    }
    _pending.clear();
    _closeActiveSocket();
    super.dispose();
  }

  ValueListenable<Outcome> _sendRequest(
    Map<String, Object?> payload, {
    Duration timeout = _requestTimeout,
  }) {
    final outcome = ValueNotifier<Outcome>(const Outcome.pending());
    if (_disposed ||
        _channel == null ||
        _sessionKey == null ||
        _identity == null) {
      outcome.value = const Outcome.failed(_requestTimeoutMessage);
      return outcome;
    }

    final requestId = payload['id'] as String;
    final timer = _createTimer(timeout, () {
      _failPendingById(requestId);
    });
    _pending[requestId] = _PendingRequest(outcome, timer);

    unawaited(
      _sealAndSend(payload, onError: () => _failPendingById(requestId)),
    );
    return outcome;
  }

  void _failPendingById(String requestId) {
    final pending = _pending.remove(requestId);
    if (pending == null) return;
    pending.timer.cancel();
    if (pending.outcome.value.isPending) {
      pending.outcome.value = const Outcome.failed(_requestTimeoutMessage);
    }
  }

  Future<void> _sealAndSend(
    Map<String, Object?> payload, {
    void Function()? onError,
  }) async {
    final channel = _channel;
    final key = _sessionKey;
    final identity = _identity;
    final epoch = _epoch;
    if (channel == null || key == null || identity == null) {
      onError?.call();
      return;
    }

    try {
      final sealed = await PhoneCrypto.seal(
        utf8.encode(jsonEncode(payload)),
        key: key,
        from: identity.publicB64,
        to: 'mac',
        kind: 'msg',
      );
      if (_disposed || _epoch != epoch || _channel != channel) {
        onError?.call();
        return;
      }
      channel.sink.add(
        jsonEncode({
          'v': 1,
          'kind': 'msg',
          'from': identity.publicB64,
          'to': 'mac',
          'n': b64u(sealed.nonce),
          'c': b64u(sealed.sealed),
        }),
      );
    } on Object {
      _log('failed to send request');
      onError?.call();
    }
  }

  WebSocketChannel? _tryConnect(Uri uri) {
    try {
      return _connect(uri);
    } on Object {
      _log('connect failed');
      return null;
    }
  }

  void _watchChannelReady(WebSocketChannel channel, void Function() onError) {
    unawaited(
      channel.ready.catchError((Object error) {
        _log('socket ready error (${error.runtimeType})');
        onError();
      }),
    );
  }

  void _openSocket({required bool sendRefresh}) {
    final mac = _mac;
    final identity = _identity;
    if (_disposed || mac == null || identity == null) return;

    _closeActiveSocket();
    final epoch = _epoch;
    final channel = _tryConnect(mac.socketFor(identity.publicB64));
    if (channel == null) {
      _handleDisconnected();
      return;
    }

    _channel = channel;
    _frameQueue = Future<void>.value();
    _subscription = channel.stream.listen(
      (raw) => _onFrame(channel, epoch, raw),
      onError: (Object error) {
        _log('socket stream error (${error.runtimeType})');
        _onSocketClosed(channel, epoch);
      },
      onDone: () => _onSocketClosed(channel, epoch),
      cancelOnError: true,
    );

    _watchChannelReady(channel, () => _onSocketClosed(channel, epoch));
    _resetLivenessTimer();
    if (sendRefresh) {
      refresh();
    }
  }

  void _onFrame(WebSocketChannel channel, int epoch, Object? raw) {
    _frameQueue = _frameQueue.then((_) => _processFrame(channel, epoch, raw));
  }

  Future<void> _processFrame(
    WebSocketChannel channel,
    int epoch,
    Object? raw,
  ) async {
    final key = _sessionKey;
    final identity = _identity;
    if (_disposed ||
        _epoch != epoch ||
        _channel != channel ||
        key == null ||
        identity == null) {
      return;
    }

    final opened = await _openEnvelope(raw, key, identity.publicB64, const {
      'state',
      'msg',
    });
    if (opened == null || _disposed || _epoch != epoch || _channel != channel) {
      return;
    }

    if (opened.kind == 'state') {
      final macState = _parseMacState(opened.payload);
      if (macState != null) _applyState(macState);
      return;
    }

    _applyMessage(opened.payload);
  }

  Future<MacState?> _tryOpenState(
    Object? raw,
    SecretKey key,
    String devicePublic,
  ) async {
    final opened = await _openEnvelope(raw, key, devicePublic, const {'state'});
    if (opened == null) return null;
    return _parseMacState(opened.payload);
  }

  _EnvelopeHeader? _parseEnvelopeHeader(
    Object? raw,
    String devicePublic,
    Set<String> allowedKinds,
  ) {
    if (raw is! String) {
      _log('ignored non-text frame');
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        _log('ignored non-object envelope');
        return null;
      }
      final kind = decoded['kind'];
      if (decoded['v'] != 1 ||
          kind is! String ||
          !allowedKinds.contains(kind) ||
          decoded['from'] != 'mac' ||
          decoded['to'] != devicePublic) {
        _log('ignored envelope with unexpected header');
        return null;
      }
      final nonceText = decoded['n'];
      final cipherText = decoded['c'];
      if (nonceText is! String || cipherText is! String) {
        _log('ignored envelope missing ciphertext');
        return null;
      }
      final nonce = unb64u(nonceText);
      final sealed = unb64u(cipherText);
      if (nonce.length != 12) {
        _log('ignored envelope with invalid nonce');
        return null;
      }
      return _EnvelopeHeader(kind: kind, nonce: nonce, sealed: sealed);
    } on FormatException {
      _log('ignored malformed envelope');
      return null;
    }
  }

  Future<_OpenedEnvelope?> _openEnvelope(
    Object? raw,
    SecretKey key,
    String devicePublic,
    Set<String> allowedKinds,
  ) async {
    final header = _parseEnvelopeHeader(raw, devicePublic, allowedKinds);
    if (header == null) return null;
    try {
      final clear = await PhoneCrypto.open(
        header.sealed,
        nonce: header.nonce,
        key: key,
        from: 'mac',
        to: devicePublic,
        kind: header.kind,
      );
      final payload = jsonDecode(utf8.decode(clear));
      if (payload is! Map<String, Object?>) {
        _log('ignored non-object payload');
        return null;
      }
      return _OpenedEnvelope(header.kind, payload);
    } on Object {
      _log('ignored unreadable envelope');
      return null;
    }
  }

  MacState? _parseMacState(Map<String, Object?> payload) {
    if (payload['type'] != 'state') {
      _log('ignored unexpected state payload type');
      return null;
    }
    try {
      return MacState.fromJson(payload);
    } on Object {
      _log('ignored malformed state');
      return null;
    }
  }

  void _applyState(MacState next) {
    if (_disposed) return;
    _hiddenAskIds.clear();
    _hiddenReviewIds.clear();
    _rawState = next;
    _visibleState = next;
    _lastSeen = _clock();
    _status = LinkStatus.online;
    _backoffIndex = 0;
    _cancelTimer(_reconnectTimer);
    _reconnectTimer = null;
    _resetLivenessTimer();
    notifyListeners();
  }

  void _applyMessage(Map<String, Object?> payload) {
    if (payload['type'] != 'result') {
      _log('ignored unexpected message payload type');
      return;
    }
    final RequestResult result;
    try {
      result = RequestResult.fromJson(payload);
    } on Object {
      _log('ignored malformed result');
      return;
    }
    final pending = _pending.remove(result.re);
    if (pending == null) return;
    pending.timer.cancel();
    if (pending.outcome.value.isPending) {
      pending.outcome.value = result.ok
          ? Outcome.done(
              result.message,
              result.image,
              result.text,
              result.lines,
            )
          : Outcome.failed(result.message);
    }
  }

  void _onSocketClosed(WebSocketChannel channel, int epoch) {
    if (_disposed || _epoch != epoch || _channel != channel) return;
    _closeActiveSocket();
    _handleDisconnected();
  }

  void _handleDisconnected() {
    if (_disposed || _mac == null) return;
    _cancelTimer(_livenessTimer);
    _livenessTimer = null;
    _setStatus(LinkStatus.offline);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _mac == null) return;
    _cancelTimer(_reconnectTimer);
    final seconds = _backoffSeconds[_backoffIndex];
    if (_backoffIndex < _backoffSeconds.length - 1) {
      _backoffIndex++;
    }
    _reconnectTimer = _createTimer(Duration(seconds: seconds), () {
      _reconnectTimer = null;
      _openSocket(sendRefresh: true);
    });
  }

  void _resetLivenessTimer() {
    _cancelTimer(_livenessTimer);
    _livenessTimer = _createTimer(_livenessTimeout, () {
      _livenessTimer = null;
      if (_disposed || _mac == null) return;
      _setStatus(LinkStatus.offline);
    });
  }

  void _rebuildVisibleState() {
    if (_hiddenAskIds.isEmpty && _hiddenReviewIds.isEmpty) {
      _visibleState = _rawState;
      return;
    }
    _visibleState = MacState(
      mac: _rawState.mac,
      mood: _rawState.mood,
      at: _rawState.at,
      sessions: _rawState.sessions,
      asks: _rawState.asks
          .where((ask) => !_hiddenAskIds.contains(ask.id))
          .toList(),
      reviews: _rawState.reviews
          .where((review) => !_hiddenReviewIds.contains(review.id))
          .toList(),
    );
  }

  void _setStatus(LinkStatus next) {
    if (_disposed || _status == next) return;
    _status = next;
    notifyListeners();
  }

  void _closeActiveSocket() {
    final subscription = _subscription;
    final channel = _channel;
    _subscription = null;
    _channel = null;
    _closeChannel(subscription, channel);
  }

  void _closeChannel(
    StreamSubscription<Object?>? subscription,
    WebSocketChannel? channel,
  ) {
    if (subscription != null) unawaited(subscription.cancel());
    if (channel != null) unawaited(channel.sink.close());
  }

  void _cancelTimer(Timer? timer) {
    timer?.cancel();
  }

  void _failPendingRequests() {
    for (final pending in _pending.values) {
      pending.timer.cancel();
      if (pending.outcome.value.isPending) {
        pending.outcome.value = const Outcome.failed(_requestTimeoutMessage);
      }
    }
    _pending.clear();
  }

  void _log(String reason) {
    debugPrint('RelayLink: $reason');
  }
}
