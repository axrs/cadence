part of 'adapter_conformance.dart';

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
