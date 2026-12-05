part of 'adapter_conformance.dart';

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
