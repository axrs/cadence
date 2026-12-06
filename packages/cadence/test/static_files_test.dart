import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/with_headers.dart';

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
  deps: 'deps',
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

    expect((response.status, utf8.decode(response.bytes)), (200, 'console.log(1);'));
    expect('${response.contentType}', startsWith('text/javascript'));
    expect(response.headers['etag'], startsWith('"'));
    expect(response.headers['last-modified'], 'Tue, 01 Dec 2026 08:30:00 GMT');
    expect((response.headers['cache-control'], response.headers['accept-ranges']), (StaticFiles.immutable, 'bytes'));
  });

  test('a file of an unknown type gives application/octet-stream', () async {
    expect('${(await app.send(MkRequest.get('/app/logo.unknown'))).contentType}', 'application/octet-stream');
  });

  test('the prefix serves the index, and HTML gets no-cache and the CSP of the group', () async {
    final root = await app.send(MkRequest.get('/app'));

    expect(utf8.decode(root.bytes), '<h1>Notes</h1>');
    expect(root.headers['cache-control'], 'no-cache');
    expect(root.headers['content-security-policy'], contains("script-src 'self'"));
    expect(root.headers['content-security-policy'], contains("frame-ancestors 'none'"));
  });

  test('a folder serves its index', () async {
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
    });

    test('If-None-Match with another tag gives 200', () async {
      final other = await app.send(MkRequest.get('/app/index.html').header('if-none-match', '"other"'));
      expect(other.status, 200);
    });

    for (final (date, status) in [
      ('Tue, 01 Dec 2026 08:30:00 GMT', 304),
      ('Tue, 01 Dec 2026 08:29:59 GMT', 200),
      ('not a date', 200),
    ]) {
      test('If-Modified-Since: $date gives $status', () async {
        final response = await app.send(MkRequest.get('/app/index.html').header('if-modified-since', date));
        expect(response.status, status);
      });
    }
  });

  group('ranges', () {
    Future<MkResponse> range(String value, {String? ifRange}) =>
        app.send(withHeaders(MkRequest.get('/app/data/numbers.txt'), {'range': value, 'if-range': ifRange}));

    for (final (value, body, contentRange) in [
      ('bytes=2-4', '234', 'bytes 2-4/10'),
      ('bytes=7-', '789', 'bytes 7-9/10'),
      ('bytes=-2', '89', 'bytes 8-9/10'),
      ('bytes=8-99', '89', 'bytes 8-9/10'),
    ]) {
      test('the range $value gives 206 with $contentRange', () async {
        final response = await range(value);
        expect((response.status, utf8.decode(response.bytes)), (206, body));
        expect(response.headers['content-range'], contentRange);
      });
    }

    for (final value in ['bytes=10-', 'bytes=-0']) {
      test('the range $value, out of the file, gives 416', () async {
        final response = await range(value);
        expect((response.status, response.headers['content-range']), (416, 'bytes */10'));
      });
    }

    test('a list of ranges gives the parts', () async {
      final parts = await range('bytes=0-1,4-5');

      expect(parts.status, 206);
      expect(parts.response.body.contentType, startsWith('multipart/byteranges; boundary='));
      expect(utf8.decode(parts.bytes), allOf(contains('Content-Range: bytes 0-1/10\r\n\r\n01'), contains('45')));
    });

    for (final value in ['bytes=5-2', 'items=0-1', 'bytes=x-']) {
      test('the wrong range $value gives the whole file', () async {
        final response = await range(value);
        expect((response.status, utf8.decode(response.bytes)), (200, '0123456789'));
      });
    }

    group('If-Range', () {
      late String etag;
      setUp(() async => etag = (await app.send(MkRequest.get('/app/data/numbers.txt'))).headers['etag']!);

      test('with the same tag applies the range', () async {
        expect((await range('bytes=0-0', ifRange: etag)).status, 206);
      });

      test('with another tag gives the whole file', () async {
        expect((await range('bytes=0-0', ifRange: '"old"')).status, 200);
      });

      test('with a weak tag gives the whole file', () async {
        expect((await range('bytes=0-0', ifRange: 'W/$etag')).status, 200);
      });

      for (final (date, status) in [('Tue, 01 Dec 2026 08:30:00 GMT', 206), ('Tue, 01 Dec 2026 08:31:00 GMT', 200)]) {
        test('with the date $date gives $status', () async {
          expect((await range('bytes=0-0', ifRange: date)).status, status);
        });
      }
    });
  });

  group('paths', () {
    // The engine refuses a dot segment with 400 before the route. The URI removes `%2e%2e`, so the path of the
    // result is not a route, and gives 404.
    for (final (path, status) in [
      ('/app/%2e%2e/index.html', 404),
      ('/app/%2E%2E/index.html', 404),
      ('/app/docs/.../index.html', 400),
      ('/app/.env', 404),
      ('/app/docs%2F..%2Findex.html', 400),
      ('/app/docs%5C..%5Cindex.html', 400),
      ('/app/index.html%00.txt', 404),
    ]) {
      test('$path gives $status, and the source never sees it', () async {
        source.paths.clear();
        final response = await app.send(MkRequest.get(path));
        expect(response.status, status);
        expect(source.paths, isEmpty);
      });
    }

    for (final path in ['/app/../app/index.html', '/app/./index.html', '/app/docs/../index.html']) {
      test('the URI removes the plain dot segment of $path before the route', () async {
        final response = await app.send(MkRequest.get(path));
        expect((response.status, utf8.decode(response.bytes)), (200, '<h1>Notes</h1>'));
      });
    }

    test('a dot segment cannot go out of the root', () async {
      expect((await app.send(MkRequest.get('/app/../../secret.txt'))).status, 404);
    });

    for (final path in ['/app/missing.js', '/app/notes/nte_1']) {
      test('a missing file at $path gives 404', () async {
        expect((await app.send(MkRequest.get(path))).status, 404);
      });
    }

    group('a fallback', () {
      MkApp<String> spa() => _app(StaticFiles('/', source: source, fallback: 'index.html', name: 'Spa'));

      for (final path in ['/notes/nte_1', '/']) {
        test('serves the index of a single-page app at $path', () async {
          expect(utf8.decode((await spa().send(MkRequest.get(path))).bytes), '<h1>Notes</h1>');
        });
      }

      test('does not serve a missing file with an extension', () async {
        expect((await spa().send(MkRequest.get('/notes/missing.js'))).status, 404);
      });
    });

    test('a path within maxDepth gives 200', () async {
      final shallow = _app(StaticFiles('/app', source: source, maxDepth: 1));
      expect((await shallow.send(MkRequest.get('/app/index.html'))).status, 200);
    });

    test('a path deeper than maxDepth gives 404', () async {
      final shallow = _app(StaticFiles('/app', source: source, maxDepth: 1));
      expect((await shallow.send(MkRequest.get('/app/data/numbers.txt'))).status, 404);
    });
  });

  test('the types of the app replace the built-in types, and the rule gives each Cache-Control', () async {
    final custom = _app(
      StaticFiles('/app', source: source, types: {'unknown': 'image/x-test'}, cache: (path) => null),
    );
    final response = await custom.send(MkRequest.get('/app/logo.unknown'));
    expect('${response.contentType}', 'image/x-test');
    expect(response.headers['cache-control'], isNull);
  });

  for (final (path, rule) in [
    ('assets/app-1a2b3c4d5e.css', StaticFiles.immutable),
    ('assets/app.css', 'public, max-age=3600'),
  ]) {
    test('cacheOf gives $rule for $path', () {
      expect(StaticFiles.cacheOf(path), rule);
    });
  }

  test('a failure of the source gives its issues', () async {
    final broken = _app(StaticFiles('/app', source: _Broken()));
    expect((await broken.send(MkRequest.get('/app/index.html'))).status, 503);
  });

  group('precompressed copies', () {
    late MkApp<String> compressed;
    final copies = InMemoryFileSource.text({
      'app.js': 'console.log(1);',
      'app.js.br': 'brotli bytes',
      'app.js.gz': 'gzip bytes of app',
      'style.css': 'p {}',
      'style.css.gz': 'gzip of css',
    }, modified: _modified);

    setUp(() => compressed = _app(StaticFiles('/app', source: copies, precompressed: StaticFiles.brotliAndGzip)));

    Future<MkResponse> get(String path, {String? accept, String? range, String? ifNoneMatch}) => compressed.send(
      withHeaders(MkRequest.get(path), {'accept-encoding': accept, 'range': range, 'if-none-match': ifNoneMatch}),
    );

    String vary(MkResponse response) => response.headers.values('vary').join(', ').toLowerCase();

    for (final (accept, coding, body) in [
      ('gzip, deflate, br, zstd', 'br', 'brotli bytes'),
      ('*', 'br', 'brotli bytes'),
      ('gzip', 'gzip', 'gzip bytes of app'),
      ('x-gzip', 'gzip', 'gzip bytes of app'),
      ('br;q=0.5, gzip', 'gzip', 'gzip bytes of app'),
      ('gzip;q=0.5, identity;q=0', 'gzip', 'gzip bytes of app'),
      ('*;q=0, gzip', 'gzip', 'gzip bytes of app'),
      ('gzip;q=0.5', null, 'console.log(1);'),
      ('br;q=0, gzip;q=0', null, 'console.log(1);'),
      ('identity', null, 'console.log(1);'),
      (null, null, 'console.log(1);'),
    ]) {
      test('Accept-Encoding: $accept chooses the copy ${coding ?? 'with no coding'}', () async {
        final response = await get('/app/app.js', accept: accept);

        expect((response.status, response.response.body.contentEncoding), (200, coding));
        expect(utf8.decode(response.bytes), body);
        expect('${response.contentType}', startsWith('text/javascript'));
        expect(vary(response), contains('accept-encoding'));
      });
    }

    test('a file with no copy of the coding gives the file', () async {
      final plain = await get('/app/style.css', accept: 'br');
      expect((plain.response.body.contentEncoding, utf8.decode(plain.bytes)), (null, 'p {}'));
    });

    test('a file with no copy of the coding gives the other copy if the client accepts it', () async {
      final gzip = await get('/app/style.css', accept: 'br, gzip');
      expect((gzip.response.body.contentEncoding, utf8.decode(gzip.bytes)), ('gzip', 'gzip of css'));
    });

    test('each copy has its own tag', () async {
      final plain = await get('/app/app.js');
      final br = await get('/app/app.js', accept: 'br');
      final gzip = await get('/app/app.js', accept: 'gzip');

      expect({plain.headers['etag'], br.headers['etag'], gzip.headers['etag']}, hasLength(3));
      expect(br.headers['etag'], endsWith('-br"'));
    });

    test('the tag of a copy gives 304 for the same copy', () async {
      final br = await get('/app/app.js', accept: 'br');
      final again = await get('/app/app.js', accept: 'br', ifNoneMatch: br.headers['etag']);
      expect((again.status, again.headers['etag']), (304, br.headers['etag']));
      expect(vary(again), contains('accept-encoding'));
    });

    for (final accept in [null, 'gzip']) {
      test('the tag of the br copy gives 200 for the copy ${accept ?? 'with no coding'}', () async {
        final br = await get('/app/app.js', accept: 'br');
        expect((await get('/app/app.js', accept: accept, ifNoneMatch: br.headers['etag'])).status, 200);
      });
    }

    test('a range applies to the bytes of the copy', () async {
      final part = await get('/app/app.js', accept: 'gzip', range: 'bytes=0-3');
      expect(part.status, 206);
      expect((part.response.body.contentEncoding, utf8.decode(part.bytes)), ('gzip', 'gzip'));
      expect(part.headers['content-range'], 'bytes 0-3/17');
    });

    test('a list of ranges gives the whole copy', () async {
      final list = await get('/app/app.js', accept: 'gzip', range: 'bytes=0-1,4-5');
      expect((list.status, utf8.decode(list.bytes)), (200, 'gzip bytes of app'));
    });

    test('HEAD gives the length and the coding of the copy', () async {
      final response = await compressed.send(MkRequest(HttpMethod.head, '/app/app.js').header('accept-encoding', 'br'));
      expect((response.status, response.response.body.length, response.response.body.contentEncoding), (200, 12, 'br'));
      expect(response.bytes, isEmpty);
    });

    test('a copy is also a file by its own name, with no coding', () async {
      final response = await get('/app/app.js.gz', accept: 'gzip');
      expect((response.status, response.response.body.contentEncoding), (200, null));
      expect('${response.contentType}', 'application/octet-stream');
    });

    test('with no precompressed codings, the routes send the file and do not vary', () async {
      final off = _app(StaticFiles('/app', source: copies));
      final response = await off.send(MkRequest.get('/app/app.js').header('accept-encoding', 'br'));
      expect((response.response.body.contentEncoding, utf8.decode(response.bytes)), (null, 'console.log(1);'));
      expect(vary(response), isNot(contains('accept-encoding')));
    });

    test('the CompressionInterceptor does not compress a copy again', () async {
      final app = MkApp<String>(
        routes: StaticFiles('/app', source: copies, precompressed: StaticFiles.brotliAndGzip).routes<String>(),
        deps: 'deps',
        work: const UnitOfWork.none(reason: 'a test of the static files'),
        interceptors: [
          CompressionInterceptor<String>([Compressor('br', (b) => b.reversed.toList())], compressible: (_) => true),
        ],
      );
      final response = await app.send(MkRequest.get('/app/app.js').header('accept-encoding', 'br'));
      expect((response.response.body.contentEncoding, utf8.decode(response.bytes)), ('br', 'brotli bytes'));
    });

    test('a failure of the source for a copy gives its issues', () async {
      final failing = _app(
        StaticFiles('/app', source: _BrokenCopies(copies), precompressed: StaticFiles.brotliAndGzip),
      );
      expect((await failing.send(MkRequest.get('/app/app.js').header('accept-encoding', 'br'))).status, 503);
    });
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

/// A source that fails for each copy with the extension `.br`.
final class _BrokenCopies implements FileSource {
  _BrokenCopies(this.inner);
  final FileSource inner;

  @override
  Future<Checked<FileInfo?>> stat(String path) async =>
      path.endsWith('.br') ? Fail(Issues.single(const Unavailable())) : inner.stat(path);

  @override
  Future<Checked<Stream<List<int>>>> read(String path, {ByteRange? range}) => inner.read(path, range: range);
}
