import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final _modified = DateTime.utc(2026, 12, 1, 8, 30);

/// A source that counts the calls, so that a test can show that a path never reached it.
final class _Counted implements FileSource {
  _Counted(this.inner);
  final FileSource inner;
  final paths = <String>[];

  @override
  Future<Checked<FileInfo?>> stat(String path) {
    paths.add(path);
    return inner.stat(path);
  }

  @override
  Future<Checked<Stream<List<int>>>> read(String path, {ByteRange? range}) => inner.read(path, range: range);
}

MkApp<String> _app(StaticFiles files, {List<Route<Object?, String>> more = const []}) => MkApp<String>(
  routes: [...more, ...files.routes<String>()],
  dependencies: 'deps',
  work: const UnitOfWork.none(reason: 'a test of the static files'),
);

void main() {
  late _Counted source;
  late MkApp<String> app;

  setUp(() {
    source = _Counted(
      InMemoryFileSource.text({
        'index.html': '<h1>Notes</h1>',
        'app.3f9a1c2b.js': 'console.log(1);',
        'docs/index.html': '<h1>Docs</h1>',
        'data/numbers.txt': '0123456789',
        'logo.unknown': 'x',
      }, modified: _modified),
    );
    app = _app(StaticFiles('/app', source: source, csp: "script-src 'self'"));
  });

  test('a file gives 200 with its type, its validators and its cache rule', () async {
    final response = await app.send(MkRequest.get('/app/app.3f9a1c2b.js'));
    expect(response.status, 200);
    expect(utf8.decode(response.bytes), 'console.log(1);');
    expect(response.contentType.toString(), startsWith('text/javascript'));
    expect(response.headers['etag'], startsWith('"'));
    expect(response.headers['last-modified'], 'Tue, 01 Dec 2026 08:30:00 GMT');
    expect(response.headers['cache-control'], StaticFiles.immutable);
    expect(response.headers['accept-ranges'], 'bytes');
    expect((await app.send(MkRequest.get('/app/logo.unknown'))).contentType.toString(), 'application/octet-stream');
  });

  test('the prefix and a folder serve the index, and HTML gets no-cache and the CSP of the group', () async {
    final root = await app.send(MkRequest.get('/app'));
    expect(utf8.decode(root.bytes), '<h1>Notes</h1>');
    expect(root.headers['cache-control'], 'no-cache');
    expect(root.headers['content-security-policy'], contains("script-src 'self'"));
    expect(root.headers['content-security-policy'], contains("frame-ancestors 'none'"));
    expect(utf8.decode((await app.send(MkRequest.get('/app/docs'))).bytes), '<h1>Docs</h1>');
  });

  test('HEAD gives the headers and the length, and no body', () async {
    final response = await app.send(MkRequest(HttpMethod.head, '/app/data/numbers.txt'));
    expect(response.status, 200);
    expect(response.bytes, isEmpty);
    expect(response.response.body.length, 10);
    expect(response.headers['etag'], isNotNull);
  });

  group('conditional requests', () {
    test('If-None-Match with the tag gives 304 with the validators and the cache rule', () async {
      final etag = (await app.send(MkRequest.get('/app/index.html'))).headers['etag']!;
      final response = await app.send(MkRequest.get('/app/index.html').header('if-none-match', 'W/$etag, "x"'));
      expect(response.status, 304);
      expect(response.bytes, isEmpty);
      expect((response.headers['etag'], response.headers['cache-control']), (etag, 'no-cache'));
      final other = await app.send(MkRequest.get('/app/index.html').header('if-none-match', '"other"'));
      expect(other.status, 200);
    });

    test('If-Modified-Since gives 304 if the file did not change after the date', () async {
      Future<int> since(String date) async =>
          (await app.send(MkRequest.get('/app/index.html').header('if-modified-since', date))).status;
      expect(await since('Tue, 01 Dec 2026 08:30:00 GMT'), 304);
      expect(await since('Tue, 01 Dec 2026 08:29:59 GMT'), 200);
      expect(await since('not a date'), 200);
    });
  });

  group('ranges', () {
    Future<MkResponse> range(String value, {String? ifRange}) {
      var request = MkRequest.get('/app/data/numbers.txt').header('range', value);
      if (ifRange != null) request = request.header('if-range', ifRange);
      return app.send(request);
    }

    test('one range gives 206 with Content-Range', () async {
      final cases = {
        'bytes=2-4': ('234', 'bytes 2-4/10'),
        'bytes=7-': ('789', 'bytes 7-9/10'),
        'bytes=-2': ('89', 'bytes 8-9/10'),
        'bytes=8-99': ('89', 'bytes 8-9/10'),
      };
      for (final MapEntry(key: value, value: (body, contentRange)) in cases.entries) {
        final response = await range(value);
        expect(response.status, 206, reason: value);
        expect(utf8.decode(response.bytes), body, reason: value);
        expect(response.headers['content-range'], contentRange, reason: value);
      }
    });

    test('a range out of the file gives 416, a list gives parts, and a wrong range gives the whole file', () async {
      for (final value in ['bytes=10-', 'bytes=-0']) {
        final response = await range(value);
        expect(response.status, 416, reason: value);
        expect(response.headers['content-range'], 'bytes */10');
      }
      final parts = await range('bytes=0-1,4-5');
      expect(parts.status, 206);
      expect(parts.response.body.contentType, startsWith('multipart/byteranges; boundary='));
      expect(utf8.decode(parts.bytes), allOf(contains('Content-Range: bytes 0-1/10\r\n\r\n01'), contains('45')));
      for (final value in ['bytes=5-2', 'items=0-1', 'bytes=x-']) {
        final response = await range(value);
        expect((response.status, utf8.decode(response.bytes)), (200, '0123456789'), reason: value);
      }
    });

    test('If-Range applies the range only if the tag or the date is the same', () async {
      final etag = (await app.send(MkRequest.get('/app/data/numbers.txt'))).headers['etag']!;
      expect((await range('bytes=0-0', ifRange: etag)).status, 206);
      expect((await range('bytes=0-0', ifRange: '"old"')).status, 200);
      expect((await range('bytes=0-0', ifRange: 'W/$etag')).status, 200);
      expect((await range('bytes=0-0', ifRange: 'Tue, 01 Dec 2026 08:30:00 GMT')).status, 206);
      expect((await range('bytes=0-0', ifRange: 'Tue, 01 Dec 2026 08:31:00 GMT')).status, 200);
    });
  });

  group('paths', () {
    test('a dot segment, a separator or a control character gives 404, and the source never sees it', () async {
      for (final path in [
        '/app/%2e%2e/index.html',
        '/app/%2E%2E/index.html',
        '/app/docs/.../index.html',
        '/app/.env',
        '/app/docs%2F..%2Findex.html',
        '/app/docs%5C..%5Cindex.html',
        '/app/index.html%00.txt',
      ]) {
        source.paths.clear();
        final response = await app.send(MkRequest.get(path));
        expect(response.status, 404, reason: path);
        expect(source.paths, isEmpty, reason: path);
      }
    });

    test('the URI removes a plain dot segment before the route, so the path stays inside the root', () async {
      for (final path in ['/app/../app/index.html', '/app/./index.html', '/app/docs/../index.html']) {
        final response = await app.send(MkRequest.get(path));
        expect((response.status, utf8.decode(response.bytes)), (200, '<h1>Notes</h1>'), reason: path);
      }
      expect((await app.send(MkRequest.get('/app/../../secret.txt'))).status, 404);
    });

    test('a missing file gives 404, a fallback serves the index of a single-page app', () async {
      expect((await app.send(MkRequest.get('/app/missing.js'))).status, 404);
      expect((await app.send(MkRequest.get('/app/notes/nte_1'))).status, 404);
      final spa = _app(StaticFiles('/', source: source, fallback: 'index.html', name: 'Spa'));
      expect(utf8.decode((await spa.send(MkRequest.get('/notes/nte_1'))).bytes), '<h1>Notes</h1>');
      expect((await spa.send(MkRequest.get('/notes/missing.js'))).status, 404);
      expect(utf8.decode((await spa.send(MkRequest.get('/'))).bytes), '<h1>Notes</h1>');
    });

    test('a path deeper than maxDepth gives 404', () async {
      final shallow = _app(StaticFiles('/app', source: source, maxDepth: 1));
      expect((await shallow.send(MkRequest.get('/app/index.html'))).status, 200);
      expect((await shallow.send(MkRequest.get('/app/data/numbers.txt'))).status, 404);
    });
  });

  test('the types of the app replace the built-in types, and the rule gives each Cache-Control', () async {
    final custom = _app(
      StaticFiles('/app', source: source, types: {'unknown': 'image/x-test'}, cache: (path) => null),
    );
    final response = await custom.send(MkRequest.get('/app/logo.unknown'));
    expect(response.contentType.toString(), 'image/x-test');
    expect(response.headers['cache-control'], isNull);
    expect(StaticFiles.cacheOf('assets/app-1a2b3c4d5e.css'), StaticFiles.immutable);
    expect(StaticFiles.cacheOf('assets/app.css'), 'public, max-age=3600');
  });

  test('a failure of the source gives its issues', () async {
    final broken = _app(StaticFiles('/app', source: _Broken()));
    expect((await broken.send(MkRequest.get('/app/index.html'))).status, 503);
  });

  test('a prefix that is not a path template fails App.build with each issue', () {
    final built = App.build<String, String>(
      routes: StaticFiles('app', source: source).routes<String>(),
      root: 'deps',
      work: const UnitOfWork.none(reason: 'a test'),
    );
    expect(built, isA<Fail<Object?>>());
  });
}

/// A source that is not available.
final class _Broken implements FileSource {
  @override
  Future<Checked<FileInfo?>> stat(String path) async => Fail(Issues.single(const Unavailable()));

  @override
  Future<Checked<Stream<List<int>>>> read(String path, {ByteRange? range}) async =>
      Fail(Issues.single(const Unavailable()));
}
