import 'dart:async';
import 'dart:io';

import 'package:ambient_relay/relay.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

const int _defaultPort = 8787;
const int _roomPrefixLength = 6;

/// Serves the relay on `PORT` (default 8787; 0 picks a free port) and `HOST` (default every interface; Ambient runs
/// it on `127.0.0.1` and publishes it with `tailscale serve`). With `RELAY_EXIT_ON_EOF=1` it exits when its standard
/// input closes, so a relay Ambient started never outlives Ambient. With `WEB_ROOT` set to a `flutter build web`
/// folder it also serves that web app, at every path the relay itself doesn't answer.
Future<void> main() async {
  final env = Platform.environment;
  final port = int.tryParse(env['PORT'] ?? '') ?? _defaultPort;
  final host = env['HOST'] == null || env['HOST']!.isEmpty
      ? InternetAddress.anyIPv4
      : InternetAddress(env['HOST']!);

  final relay = Relay(
    onConnect: (roomId, role) => _logEvent('connect', roomId, role),
    onDisconnect: (roomId, role) => _logEvent('disconnect', roomId, role),
  );

  final webRoot = env['WEB_ROOT'] ?? '';
  Handler handler = relay.handler;
  if (webRoot.isNotEmpty && File('$webRoot/index.html').existsSync()) {
    final web = WebApp(webRoot);
    handler = Cascade()
        .add(relay.handler)
        .add((request) => web.serve(request) ?? Response.notFound('not found'))
        .handler;
  }

  final server = await shelf_io.serve(handler, host, port);
  stdout.writeln(
    'ambient_relay listening on ${server.address.address}:${server.port}',
  );

  Future<void> shutdown(ProcessSignal _) async {
    relay.close();
    await server.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  if (env['RELAY_EXIT_ON_EOF'] == '1') {
    stdin.listen((_) {}, onDone: () => shutdown(ProcessSignal.sigterm));
  }
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen(shutdown);
  }
}

void _logEvent(String event, String roomId, String role) {
  final shortRoom = roomId.length > _roomPrefixLength
      ? roomId.substring(0, _roomPrefixLength)
      : roomId;
  stdout.writeln('$event room=$shortRoom role=$role');
}
