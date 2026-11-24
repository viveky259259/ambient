import 'dart:async';
import 'dart:io';

import 'package:ambient_relay/relay.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

const int _defaultPort = 8787;
const int _roomPrefixLength = 6;

Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? _defaultPort;

  final relay = Relay(
    onConnect: (roomId, role) => _logEvent('connect', roomId, role),
    onDisconnect: (roomId, role) => _logEvent('disconnect', roomId, role),
  );

  final server = await shelf_io.serve(
    relay.handler,
    InternetAddress.anyIPv4,
    port,
  );
  stdout.writeln(
    'ambient_relay listening on ${server.address.address}:${server.port}',
  );

  Future<void> shutdown(ProcessSignal _) async {
    relay.close();
    await server.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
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
