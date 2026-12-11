import 'dart:io';

import 'package:shelf/shelf.dart';

/// Serves the Ambient Review web app (a `flutter build web`) from [root], next to the relay, so the phone opens the
/// app from the same address it pairs with. Every file is sent with an ETag and `no-cache`, so a phone checks for a
/// newer copy each time but downloads only what changed, and gzipped when it asks: the tailnet path between two
/// devices can be slow.
class WebApp {
  WebApp(this.root);

  /// The folder holding index.html.
  final String root;

  final Map<String, _Cached> _cache = <String, _Cached>{};

  static const Map<String, String> _types = <String, String>{
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json',
    'css': 'text/css; charset=utf-8',
    'wasm': 'application/wasm',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'svg': 'image/svg+xml',
    'ico': 'image/x-icon',
    'ttf': 'font/ttf',
    'otf': 'font/otf',
    'woff2': 'font/woff2',
    'bin': 'application/octet-stream',
    'frag': 'application/octet-stream',
    'txt': 'text/plain; charset=utf-8',
  };

  /// Kinds of file worth compressing; images and fonts already are.
  static const Set<String> _compressible = <String>{
    'html',
    'js',
    'mjs',
    'json',
    'css',
    'wasm',
    'svg',
    'ttf',
    'otf',
    'bin',
    'frag',
    'txt',
  };

  /// A response for the file the request names, or null when it names none (the caller answers 404).
  Response? serve(Request request) {
    if (request.method != 'GET' && request.method != 'HEAD') {
      return null;
    }
    var segments = request.url.pathSegments.where((s) => s.isNotEmpty).toList();
    // The relay's mount on the tailnet (`/ambient`), if the proxy passed it on.
    if (segments.isNotEmpty && segments.first == 'ambient') {
      segments = segments.sublist(1);
    }
    if (segments.any(
      (s) =>
          s == '..' ||
          s == '.' ||
          s.contains('/') ||
          s.contains(r'\') ||
          s.startsWith('.'),
    )) {
      return null;
    }
    if (segments.isEmpty) {
      segments = <String>['index.html'];
    }
    final file = File('$root/${segments.join('/')}');
    final FileStat stat;
    try {
      stat = file.statSync();
    } on FileSystemException {
      return null;
    }
    if (stat.type != FileSystemEntityType.file) {
      return null;
    }

    final name = segments.last;
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    final etag =
        '"${stat.size.toRadixString(16)}-${stat.modified.millisecondsSinceEpoch.toRadixString(16)}"';
    final headers = <String, String>{
      'content-type': _types[extension] ?? 'application/octet-stream',
      'cache-control': 'no-cache',
      'etag': etag,
      'x-content-type-options': 'nosniff',
    };
    if (request.headers['if-none-match'] == etag) {
      return Response.notModified(headers: headers);
    }

    final gzipOK =
        _compressible.contains(extension) &&
        (request.headers['accept-encoding'] ?? '').contains('gzip');
    final cached = _read(file.path, etag, gzip: gzipOK);
    if (cached == null) {
      return null;
    }
    if (gzipOK) {
      headers['content-encoding'] = 'gzip';
      headers['vary'] = 'accept-encoding';
    }
    headers['content-length'] = '${cached.length}';
    return Response.ok(
      request.method == 'HEAD' ? null : cached,
      headers: headers,
    );
  }

  /// The file's bytes, gzipped if asked, kept in memory while the file is unchanged.
  List<int>? _read(String path, String etag, {required bool gzip}) {
    final key = gzip ? '$path.gz' : path;
    final hit = _cache[key];
    if (hit != null && hit.etag == etag) {
      return hit.bytes;
    }
    final List<int> bytes;
    try {
      final raw = File(path).readAsBytesSync();
      bytes = gzip ? GZipCodec(level: 9).encode(raw) : raw;
    } on FileSystemException {
      return null;
    }
    _cache[key] = _Cached(etag, bytes);
    return bytes;
  }
}

class _Cached {
  _Cached(this.etag, this.bytes);

  final String etag;
  final List<int> bytes;
}
