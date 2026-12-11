import 'dart:convert';
import 'dart:io';

import 'package:ambient_relay/relay.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late WebApp web;

  setUp(() {
    root = Directory.systemTemp.createTempSync('web_app_test');
    File('${root.path}/index.html').writeAsStringSync('<html>hi</html>');
    Directory('${root.path}/assets').createSync();
    File('${root.path}/assets/app.js').writeAsStringSync('x' * 5000);
    File('${root.path}/.secret').writeAsStringSync('no');
    web = WebApp(root.path);
  });

  tearDown(() => root.deleteSync(recursive: true));

  Request get(String path, [Map<String, String>? headers]) =>
      Request('GET', Uri.parse('http://localhost$path'), headers: headers);

  test(
    'serves index.html at the root, with or without the /ambient mount',
    () async {
      for (final path in [
        '/',
        '/ambient',
        '/ambient/',
        '/index.html',
        '/ambient/index.html',
      ]) {
        final response = web.serve(get(path));
        expect(response?.statusCode, 200, reason: path);
        expect(await response!.readAsString(), '<html>hi</html>');
        expect(response.headers['content-type'], startsWith('text/html'));
        expect(response.headers['cache-control'], 'no-cache');
      }
    },
  );

  test('gzips text when asked, and says when nothing changed', () async {
    final response = web.serve(
      get('/ambient/assets/app.js', {'accept-encoding': 'gzip, br'}),
    )!;
    expect(response.headers['content-encoding'], 'gzip');
    final body = await response.read().expand((chunk) => chunk).toList();
    expect(utf8.decode(gzip.decode(body)), 'x' * 5000);
    expect(body.length, lessThan(5000));

    final etag = response.headers['etag']!;
    expect(
      web.serve(get('/assets/app.js', {'if-none-match': etag}))!.statusCode,
      304,
    );
    expect(
      web.serve(get('/assets/app.js'))!.headers['content-encoding'],
      isNull,
    );
  });

  test(
    'answers nothing outside the folder, hidden files, or other methods',
    () {
      expect(web.serve(get('/missing.js')), isNull);
      expect(web.serve(get('/assets')), isNull, reason: 'a folder');
      expect(web.serve(get('/.secret')), isNull);
      expect(web.serve(get('/assets/%2E%2E/%2E%2E/%2E%2E/etc/hosts')), isNull);
      expect(
        web.serve(Request('POST', Uri.parse('http://localhost/index.html'))),
        isNull,
      );
    },
  );
}
