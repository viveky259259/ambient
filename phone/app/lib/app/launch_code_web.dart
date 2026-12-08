// Reads the pairing code from the page address the Mac's QR code opens.
import 'package:web/web.dart' as web;

import '../protocol/pairing.dart';

/// The code after `#` in `…/review/#ambient-pair:v1?…`, or null. Takes it out of the address bar, so a reload or the
/// browser's history doesn't keep a used code.
String? takeLaunchPairCode() {
  final location = web.window.location;
  final hash = location.hash;
  final code = hash.startsWith('#') ? hash.substring(1) : hash;
  if (PairingLink.parse(code) == null) return null;
  final history = web.window.history;
  history.replaceState(
    history.state,
    '',
    '${location.pathname}${location.search}',
  );
  return code;
}
