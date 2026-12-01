/// The conformance suite of the runtime adapters.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUpAll, tearDownAll;

import 'mk_request.dart';

/// An adapter in a conformance test: it puts a transport between the suite and an [App].
///
/// The suite calls [start] one time, then [send] for each request, then [stop].
abstract interface class AdapterUnderTest {
  /// The names of the response headers that the transport adds, for example `date`. The suite ignores them.
  ///
  /// The names are lowercase.
  Set<String> get transportHeaders;

  /// Starts the adapter in front of [app]. For example, a server adapter binds a port.
  Future<void> start(App<Object?, Object?> app);

  /// Sends [request] through the transport to the app, and gives the response that the transport gave back.
  ///
  /// Change the request into the form of the transport, for example a shelf `Request` or a Lambda event. Then
  /// change the response of the transport back into a `RawResponse`.
  Future<RawResponse> send(RawRequest request);

  /// Stops the adapter.
  Future<void> stop();
}

/// One request of the conformance suite.
final class ConformanceCase {
  /// Makes the case [name] with the [request].
  const ConformanceCase(this.name, this.request);

  /// What the case tests.
  final String name;

  /// The request that the suite sends directly and through the adapter.
  final MkRequest request;

  @override
  String toString() => 'ConformanceCase($name)';
}

/// The request headers that the echo app sends back, with the prefix `x-echo-`.
const _echoed = ['accept', 'content-type', 'cookie', 'x-repeat'];

/// The response headers that the suite always ignores. The adapter gives each request its own id.
const _alwaysIgnored = {'x-request-id'};

/// The cases of the suite.
///
/// The suite sends each request two times: directly to `App.handle`, and through the adapter. The two responses
/// must be identical, apart from the request id and the [AdapterUnderTest.transportHeaders].
final List<ConformanceCase> conformanceCases = [
  ConformanceCase('a GET with a query that repeats a key', MkRequest.get('/echo/plain?tag=a&tag=b&empty=')),
  ConformanceCase(
    'repeated request headers',
    MkRequest.get('/echo/plain').header('x-repeat', 'one').header('x-repeat', 'two'),
  ),
  ConformanceCase('a cookie', MkRequest.get('/echo/plain').header('cookie', 'a=1; b=2')),
  ConformanceCase('two Set-Cookie headers in the response', MkRequest.get('/echo/cookies')),
  ConformanceCase(
    'a binary CBOR body',
    MkRequest(HttpMethod.post, '/echo/binary').contentType('application/cbor').raw([for (var i = 0; i < 256; i++) i]),
  ),
  ConformanceCase(
    'a large body of 1 MiB',
    MkRequest(
      HttpMethod.post,
      '/echo/large',
    ).contentType('application/octet-stream').raw(Uint8List.fromList([for (var i = 0; i < 1 << 20; i++) i % 251])),
  ),
  ConformanceCase('an empty body', MkRequest(HttpMethod.post, '/echo/empty')),
  ConformanceCase('a HEAD', MkRequest(HttpMethod.head, '/echo/plain')),
  ConformanceCase('an OPTIONS', MkRequest(HttpMethod.options, '/echo/plain')),
  ConformanceCase('a unicode path and query', MkRequest.get('/echo/caf%C3%A9?q=%E2%9C%93')),
  ConformanceCase('a path with no route (404)', MkRequest.get('/missing')),
  ConformanceCase('a method that the path does not allow (405)', MkRequest(HttpMethod.delete, '/echo/plain')),
  ConformanceCase('an API version in the path', MkRequest.get('/v2/echo/plain')),
  ConformanceCase('an API version in a header', MkRequest.get('/echo/plain').header('api-version', '2')),
  ConformanceCase(
    'two API versions that do not agree (400)',
    MkRequest.get('/v2/echo/plain').header('api-version', '1'),
  ),
  ConformanceCase(
    'a CORS preflight',
    MkRequest(
      HttpMethod.options,
      '/echo/plain',
    ).header('origin', conformanceOrigin).header('access-control-request-method', 'POST'),
  ),
  ConformanceCase('a request from an allowed origin', MkRequest.get('/echo/plain').header('origin', conformanceOrigin)),
  ConformanceCase('a stream of NDJSON items', MkRequest.get('/stream/ok')),
  ConformanceCase('a stream of CSV rows', MkRequest.get('/stream/ok').header('accept', 'text/csv')),
  ConformanceCase('a stream that ends with a problem item', MkRequest.get('/stream/fail')),
  ConformanceCase('a static file', MkRequest.get('/files/notes/data.json')),
  ConformanceCase('a HEAD of a static file', MkRequest(HttpMethod.head, '/files/notes/data.json')),
  ConformanceCase(
    'a range of a static file (206)',
    MkRequest.get('/files/notes/data.json').header('range', 'bytes=2-5'),
  ),
  ConformanceCase(
    'a range out of a static file (416)',
    MkRequest.get('/files/notes/data.json').header('range', 'bytes=999-'),
  ),
  ConformanceCase(
    'a static file that did not change (304)',
    MkRequest.get('/files/notes/data.json').header('if-modified-since', 'Tue, 01 Dec 2026 08:30:00 GMT'),
  ),
  ConformanceCase('the index of the static files', MkRequest.get('/files')),
  ConformanceCase('a dot segment of a static file (404)', MkRequest.get('/files/.env')),
  ConformanceCase('a download with Accept-Ranges', MkRequest.get('/download/bytes')),
  ConformanceCase(
    'a range of a download of bytes (206)',
    MkRequest.get('/download/bytes').header('range', 'bytes=3-7'),
  ),
  ConformanceCase('a range of a download stream (206)', MkRequest.get('/download/stream').header('range', 'bytes=-5')),
  ConformanceCase('a range out of a download (416)', MkRequest.get('/download/bytes').header('range', 'bytes=64-')),
  ConformanceCase(
    'a range of a download with an old If-Range (200)',
    MkRequest.get('/download/stream').header('range', 'bytes=0-1').header('if-range', '"old"'),
  ),
  ConformanceCase(
    'two ranges of a download (206 multipart)',
    MkRequest.get('/download/stream').header('range', 'bytes=0-4,20-'),
  ),
  ConformanceCase(
    'two ranges of a static file (206 multipart)',
    MkRequest.get('/files/notes/data.json').header('range', 'bytes=0-1,-3'),
  ),
  ConformanceCase(
    'the gzip copy of a static file',
    MkRequest.get('/zipped/notes/data.json').header('accept-encoding', 'br, gzip'),
  ),
];

/// The origin that the CORS settings of the echo app allow.
const conformanceOrigin = 'https://app.example';

/// The API versions of the echo app: `1` and `2`, in the path and in the header `api-version`.
final _versions = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026)),
    VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026)),
  ],
);

/// The static files of the echo app. Each file has the time of change 1 December 2026, 08:30 UTC.
///
/// The file `notes/data.json.gz` is the gzip copy of `notes/data.json`. Its bytes start as gzip bytes, but they
/// are not correct gzip, so a client must not decode them.
final conformanceFiles = InMemoryFileSource({
  'index.html': utf8.encode('<!doctype html><h1>Files</h1>'),
  'notes/data.json': utf8.encode('{"notes": "the conformance suite"}'),
  'notes/data.json.gz': [0x1f, 0x8b, 0x08, 0x00, 0xff, 0x00, 0x80, 0x7f, 0x01, 0xfe, 0x0d, 0x0a],
}, modified: DateTime.utc(2026, 12, 1, 8, 30));

/// Makes the app that the suite tests each adapter with.
///
/// The app has the routes `GET /echo/:name` and `POST /echo/:name`. An interceptor answers each request on them.
/// The response has the method, the path, the query, the echoed request headers and the body of the request. The
/// path `/echo/cookies` also gives two `Set-Cookie` headers.
///
/// The route `GET /stream/:kind` gives a stream of 200 items. The path `/stream/fail` ends after 3 items with a
/// problem item for `NotFound`.
///
/// The app has the API versions `1` and `2`. A request gives the version in the path, for example `/v2/echo/plain`,
/// or in the header `api-version`. Each response gives the version in `api-version`, and has `Vary: api-version`.
///
/// The routes of `StaticFiles` serve [conformanceFiles] under `/files`. Under `/zipped`, they also serve the `.br`
/// and `.gz` copies. A client of `dart:io` sends `Accept-Encoding: gzip`, so only `/zipped` has copies. The route `GET /download/:kind` gives
/// [conformanceDownload] with a strong `ETag`, as bytes for `bytes` and as a stream with a length for `stream`. Thus
/// the engine answers a `Range` of it.
///
/// The app allows CORS from [conformanceOrigin]. Thus each response has `Vary: Origin`.
App<Object?, Object?> conformanceApp() => App.build<Object?, Object?>(
  routes: [
    for (final method in [HttpMethod.get, HttpMethod.post]) _echoRoute(method),
    _streamRoute,
    _downloadRoute,
    ...StaticFiles('/files', source: conformanceFiles).routes<Object?>(),
    ...StaticFiles(
      '/zipped',
      source: conformanceFiles,
      precompressed: StaticFiles.brotliAndGzip,
      name: 'ZippedFiles',
    ).routes<Object?>(),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'the echo app of the conformance suite'),
  interceptors: const [_Echo()],
  versions: _versions,
  security: const SecurityPolicy.strict(cors: Cors.allow(origins: {conformanceOrigin})),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

/// Runs the conformance suite for the adapter [name]. Call it in the `main` function of a test file.
///
/// The [build] function makes the adapter. The suite starts it with [conformanceApp], and stops it at the end.
void runAdapterConformance(String name, AdapterUnderTest Function() build) {
  group('$name conformance', () {
    final app = conformanceApp();
    late AdapterUnderTest adapter;
    setUpAll(() async {
      adapter = build();
      await adapter.start(app);
    });
    tearDownAll(() => adapter.stop());

    final suite = _AdapterSuite(app, () => adapter);
    test('the version headers come through the adapter', () => suite.versionHeadersComeThrough());
    test('the CORS headers come through the adapter', () => suite.corsHeadersComeThrough());
    test('a forwarded header does not change the path that the app routes', () => suite.forwardedHeaderKeepsPath());
    test('a HEAD has no body, and a Content-Length is the length of the GET body', () => suite.headHasNoBody());
    test('the static files give their statuses through the adapter', () => suite.staticFileStatuses());
    for (final item in conformanceCases) {
      test(item.name, () => suite.sameResponse(item, name));
    }
  });
}

/// The steps and the tests of [runAdapterConformance]. Each test gets the adapter of the group.
final class _AdapterSuite {
  _AdapterSuite(this.app, this._adapter);

  /// The echo app.
  final App<Object?, Object?> app;

  final AdapterUnderTest Function() _adapter;

  /// The adapter in front of the [app].
  AdapterUnderTest get adapter => _adapter();

  /// Sends the [request] through the adapter.
  Future<RawResponse> send(MkRequest request) => adapter.send(_raw(request, 'req_adapter'));

  /// The test: the version headers come through the adapter.
  Future<void> versionHeadersComeThrough() async {
    final through = await send(MkRequest.get('/v2/echo/plain'));
    expect(through.headers.first('api-version'), '2');
    expect(through.headers.values('vary').join(', ').toLowerCase(), contains('api-version'));
  }

  /// The test: the CORS headers come through the adapter.
  Future<void> corsHeadersComeThrough() async {
    final preflight = await send(
      MkRequest(
        HttpMethod.options,
        '/echo/plain',
      ).header('origin', conformanceOrigin).header('access-control-request-method', 'POST'),
    );
    expect(preflight.headers.first('access-control-allow-origin'), conformanceOrigin);
    expect(preflight.headers.first('access-control-allow-methods'), contains('POST'));
    final simple = await send(MkRequest.get('/echo/plain').header('origin', conformanceOrigin));
    expect(simple.headers.first('access-control-allow-origin'), conformanceOrigin);
    expect(simple.headers.first('access-control-expose-headers'), contains('api-version'));
  }

  /// The test: a forwarded header does not change the path that the app routes.
  ///
  /// `dart:io` makes the URI from `X-Forwarded-Proto`, `X-Forwarded-Host` and the target. An adapter on `dart:io`
  /// refuses the request. A different adapter routes the path of the request line. The server of dart_frog gives
  /// 500 for a value that `dart:io` cannot parse, before the adapter gets the request.
  Future<void> forwardedHeaderKeepsPath() async {
    for (final (name, value) in [
      ('x-forwarded-host', 'x/echo/other?'),
      ('x-forwarded-proto', 'http://x/echo/other?'),
      ('x-forwarded-proto', '1x'),
    ]) {
      final through = await send(MkRequest.get('/echo/plain').header(name, value));
      final path = through.headers.first('x-echo-path');
      expect(path, anyOf(isNull, '/echo/plain'), reason: '$name: $value');
      if (path == null) expect(through.status, anyOf(400, 500), reason: '$name: $value');
      if (value.contains('/')) expect(through.status, anyOf(400, 200), reason: '$name: $value');
    }
  }

  /// The test: a HEAD has no body, and a Content-Length is the length of the GET body.
  Future<void> headHasNoBody() async {
    // A 404 has a problem body. Each adapter gives request ids of one length, so the length does not change.
    final get = await send(MkRequest.get('/missing'));
    final head = await send(MkRequest(HttpMethod.head, '/missing'));
    final getBytes = await _bytesOf(get.body);
    expect(getBytes, isNotEmpty);
    expect(await _bytesOf(head.body), isEmpty);
    // RFC 9110, section 8.6: a HEAD can omit Content-Length, but if it sends one, it is the length of the GET.
    final length = head.headers.first('content-length');
    if (length != null) expect(int.parse(length), getBytes.length);
  }

  /// Sends a `GET` of the [path], with the [range] if it is not `null`.
  Future<RawResponse> get(String path, {String? range}) {
    final request = MkRequest.get(path);
    return send(range == null ? request : request.header('range', range));
  }

  /// The test: the static files give their statuses through the adapter.
  Future<void> staticFileStatuses() async {
    for (final (path, range, status) in _fileStatuses) {
      expect((await get(path, range: range)).status, status, reason: '$path ${range ?? 'with no range'}');
    }
    await encodedDotSegments();
  }

  /// Expects that a dot segment in `%2F..` or `%5C..` stays under the prefix of the files.
  ///
  /// If the path keeps `%2F..` and `%5C..`, the engine refuses the dot segment with 400. A platform can
  /// decode the path before the adapter, for example API Gateway REST APIs. Then the URI removes the dot segments.
  Future<void> encodedDotSegments() async {
    for (final path in ['/files/notes%2F..%2Findex.html', '/files/notes%5C..%5Cindex.html']) {
      final through = await get(path);
      if (through.status == 400 || through.status == 404) continue;
      expect(through.status, 200, reason: path);
      expect(utf8.decode(await _bytesOf(through.body)), contains('<h1>Files</h1>'), reason: path);
    }
  }

  /// The test of the [item]: the response through the adapter [name] is the response of the app.
  Future<void> sameResponse(ConformanceCase item, String name) async {
    final ignored = {..._alwaysIgnored, ...adapter.transportHeaders};
    final direct = await app.handle(_raw(item.request, 'req_direct'));
    final through = await adapter.send(_raw(item.request, 'req_adapter'));
    expect(
      await comparableResponse(through, ignored: ignored),
      await comparableResponse(direct.response, ignored: ignored),
      reason: '${item.request} gave a different response through $name',
    );
  }
}

/// The path, the range and the status of each request of the static files and the downloads.
const _fileStatuses = [
  ('/files/notes/data.json', null, 200),
  ('/files/notes/data.json', 'bytes=2-5', 206),
  ('/files/notes/data.json', 'bytes=999-', 416),
  ('/download/bytes', 'bytes=3-7', 206),
  ('/download/stream', 'bytes=-5', 206),
  ('/download/stream', 'bytes=64-', 416),
  ('/download/bytes', 'bytes=0-4,20-', 206),
  ('/files/.env', null, 404),
  ('/files/notes/%2e%2e/%2e%2e/%2e%2e/secret.txt', null, 404),
];

/// Gives the bytes of [body], from its list or its stream.
Future<List<int>> _bytesOf(EncodedBody body) async => switch (body.stream) {
  final stream? => [for (final chunk in await stream.toList()) ...chunk],
  null => body.bytes ?? const [],
};

/// Gives the parts of [response] that the suite compares, as a map.
///
/// The map has the status, the headers grouped by lowercase name, the content type, the content encoding and the
/// bytes of the body. The [ignored] headers are not in the map. The values of one name keep their order.
///
/// A problem body contains the request id. Thus the text `{requestId}` replaces the `X-Request-Id` of the response
/// in the body.
Future<Map<String, Object?>> comparableResponse(RawResponse response, {Set<String> ignored = const {}}) async {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in response.headers.entries) {
    final name = key.toLowerCase();
    if (!ignored.contains(name)) (headers[name] ??= []).add(value);
  }
  final body = response.body;
  final bytes = switch (body.stream) {
    final stream? => [for (final chunk in await stream.toList()) ...chunk],
    null => body.bytes ?? const <int>[],
  };
  final requestId = response.headers.first('x-request-id');
  return {
    'status': response.status,
    'headers': {for (final name in headers.keys.toList()..sort()) name: headers[name]},
    'contentType': body.contentType,
    'contentEncoding': body.contentEncoding,
    'body': requestId == null ? bytes : _replace(utf8.encode(requestId), utf8.encode('{requestId}'), bytes),
  };
}

/// Gives [bytes] with each [pattern] replaced by [replacement].
List<int> _replace(List<int> pattern, List<int> replacement, List<int> bytes) {
  if (pattern.isEmpty) return bytes;
  final result = <int>[];
  var index = 0;
  while (index < bytes.length) {
    var found = index + pattern.length <= bytes.length;
    for (var offset = 0; found && offset < pattern.length; offset++) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      found = bytes[index + offset] == pattern[offset];
    }
    if (found) {
      result.addAll(replacement);
      index += pattern.length;
    } else {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      result.add(bytes[index++]);
    }
  }
  return result;
}

RawRequest _raw(MkRequest request, String requestId) => switch (request.toRaw(requestId: requestId)) {
  Pass(:final value) => value,
  Fail(:final issues) => fail('$request does not encode: ${issues.map((issue) => issue.code).toList()}'),
};

Route<Object?, Object?> _echoRoute(HttpMethod method) => .of(
  Endpoint(
    name: 'Echo${method.value}',
    method: method,
    path: '/echo/:name',
    incoming: RequestContract(name: 'IncomingEcho${method.value}', read: _readNothing),
    authentication: .none,
    idempotency: method == HttpMethod.post
        ? const Idempotency.notApplicable(reason: 'the echo app keeps nothing')
        : .none,
    responses: const {},
  ),
  (_) => throw StateError('The echo interceptor answers each request. The handler does not run.'),
);

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

final _streamRoute = Route<String, Object?>.of(
  const Endpoint.get(
    '/stream/:kind',
    name: 'StreamItems',
    incoming: RequestContract(name: 'IncomingStreamItems', read: _readKind),
    authentication: .none,
    responses: {200: ResponseSpec.stream(_item)},
  ),
  (_) => const _StreamHandler(),
);

/// The bytes of the route `GET /download/:kind`: 26 letters.
final conformanceDownload = utf8.encode('abcdefghijklmnopqrstuvwxyz');

final _downloadRoute = Route<String, Object?>.of(
  const Endpoint.get(
    '/download/:kind',
    name: 'GetDownload',
    incoming: RequestContract(name: 'IncomingGetDownload', read: _readKind),
    authentication: .none,
    responses: {200: ResponseSpec.empty(), 206: ResponseSpec.empty(), 416: ResponseSpec.empty()},
  ),
  (_) => const _DownloadHandler(),
);

/// Gives [conformanceDownload] with a strong `ETag`: as bytes for the kind `bytes`, else as a stream of chunks of
/// 10 bytes with a length.
final class _DownloadHandler extends ActionHandler<String> {
  const _DownloadHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    const type = 'text/plain; charset=utf-8';
    final bytes = conformanceDownload;
    final body = incoming == 'bytes'
        ? EncodedBody.bytes(bytes, contentType: type)
        : EncodedBody.stream(
            Stream.fromIterable([
              for (var i = 0; i < bytes.length; i += 10) bytes.sublist(i, min(i + 10, bytes.length)),
            ]),
            contentType: type,
            length: bytes.length,
          );
    return Reply.ok(RawPayload(body), headers: Headers.of({'etag': '"letters-1"'}));
  }
}

Checked<String> _readKind(RequestReader r) {
  final kind = r.path('kind', const TextRule());
  return r.build(() => kind.value);
}

/// The contract of an item of the stream: an object with the number `n` and a text.
const _item = Contract<int>(name: 'OutgoingStreamItem', schema: ObjectRule(_readItem), toData: _itemData);

Checked<int> _readItem(ObjectReader r) {
  final n = r.required('n', const Integer(min: 0));
  r.required('text', const TextRule());
  return r.build(() => n.value);
}

Object? _itemData(int n) => {'n': n, 'text': 'item, "$n"'};

/// Gives the items of the route `GET /stream/:kind`.
final class _StreamHandler extends ActionHandler<String> {
  const _StreamHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.ok(StreamedPayload(_item, _items(incoming)));

  static Stream<Checked<int>> _items(String kind) async* {
    for (var n = 0; n < 200; n++) {
      if (kind == 'fail' && n == 3) {
        yield Fail(Issues.single(NotFound('item', id: '$n')));
        return;
      }
      yield Pass(n);
    }
  }
}

/// Answers each request on `/echo` with what the app got. A request on `/stream`, `/download` or `/files` goes to its
/// route.
final class _Echo implements Interceptor<Object?> {
  const _Echo();

  @override
  Future<RawResponse> intercept(Exchange<Object?> exchange, Next<Object?> next) async {
    final request = exchange.request;
    final path = request.uri.path;
    final routed =
        path.contains('/stream/') ||
        path.contains('/download/') ||
        path.startsWith('/files') ||
        path.startsWith('/zipped');
    if (routed) return next(exchange);
    final bytes = (await request.body.bytes(limit: 1 << 24)).valueOrNull ?? Uint8List(0);
    final type = request.header('content-type') ?? 'application/octet-stream';
    return RawResponse(
      status: 200,
      headers: _echoHeaders(request, bytes.length),
      body: EncodedBody.bytes(bytes, contentType: type),
    );
  }

  /// Gives the headers of the echo of the [request] with a body of [length] bytes.
  ///
  /// The path `/echo/cookies` also gives two `Set-Cookie` headers.
  static Headers _echoHeaders(RawRequest request, int length) {
    var headers = const Headers.empty()
        .add('x-echo-method', request.method.value)
        .add('x-echo-path', request.uri.path)
        .add('x-echo-query', request.uri.query)
        .add('x-echo-length', length);
    for (final name in _echoed) {
      for (final value in request.headers.values(name)) {
        headers = headers.add('x-echo-$name', value);
      }
    }
    if (request.uri.path != '/echo/cookies') return headers;
    return headers.add('set-cookie', 'a=1; Path=/').add('set-cookie', 'b=2; Path=/');
  }
}
