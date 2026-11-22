import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _text = '0123456789';
final _modified = DateTime.utc(2026, 12, 1, 8, 30);

/// The ranges that the reader of the `read` download got.
final _read = <ByteRange>[];

/// Gives a download of [_text] in different forms, by the id:
///
/// - `bytes`: a list of bytes with a strong tag.
/// - `stream`: a stream of three chunks with a length.
/// - `read`: a stream with a length and a reader of a range.
/// - `failed`: a stream with a reader that fails.
/// - `unknown`: a stream with no length.
/// - `weak`: a list of bytes with a weak tag.
/// - `off`: a list of bytes with `ranges: false`.
/// - `none`: a list of bytes with `Accept-Ranges: none`.
/// - `long`: 2000 bytes of text, for the compression.
final class DownloadHandler extends ActionHandler<String> {
  const DownloadHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final bytes = utf8.encode(incoming == 'long' ? 'a' * 2000 : _text);
    final body = EncodedBody.bytes(bytes, contentType: 'text/plain; charset=utf-8');
    final stream = EncodedBody.stream(
      Stream.fromIterable([bytes.sublist(0, 3), bytes.sublist(3, 7), bytes.sublist(7)]),
      contentType: 'text/plain; charset=utf-8',
      length: bytes.length,
    );
    final payload = switch (incoming) {
      'stream' => RawPayload(stream),
      'read' => RawPayload(
        EncodedBody.stream(Stream.error(StateError('the engine read the whole body')), length: bytes.length),
        readRange: (range) async {
          _read.add(range);
          return Pass(Stream.value(bytes.sublist(range.start, range.end + 1)));
        },
      ),
      'failed' => RawPayload(stream, readRange: (_) async => Fail(Issues.single(const Unavailable()))),
      'unknown' => RawPayload(EncodedBody.stream(Stream.value(bytes))),
      'off' => RawPayload(body, ranges: false),
      _ => RawPayload(body),
    };
    var headers = Headers.of({
      'etag': incoming == 'weak' ? 'W/"t1"' : '"t1"',
      'last-modified': formatHttpDate(_modified),
    });
    if (incoming == 'none') headers = headers.set('accept-ranges', 'none');
    return Reply.ok(payload, headers: headers);
  }
}

/// A file with a strong tag. Its handler gives `304` and `412` before a range.
final class GetFileHandler extends ResourceHandler<String, String> {
  const GetFileHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => Lookup.found(incoming);

  @override
  String? etag(String resource) => '"f1"';

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async =>
      Reply.ok(RawPayload(EncodedBody.bytes(utf8.encode(_text), contentType: 'text/plain')));

  @override
  Future<Reply> handleMissing(String incoming, RequestContext ctx) async => Reply.fail(NotFound('file', incoming));
}

const _responses = {
  200: ResponseSpec.empty(),
  206: ResponseSpec.empty(),
  304: ResponseSpec.empty(),
  416: ResponseSpec.empty(),
};

MkApp<String> _app({List<Interceptor<String>> interceptors = const []}) => MkApp<String>(
  routes: [
    Route.of(
      const Endpoint<String>.get(
        '/downloads/:id',
        name: 'GetDownload',
        incoming: RequestContract<String>(name: 'IncomingGetDownload', read: readId),
        authentication: .none,
        issues: {Unavailable.info},
        responses: _responses,
      ),
      (_) => const DownloadHandler(),
    ),
    Route.of(
      const Endpoint<String>.get(
        '/files/:id',
        name: 'GetFile',
        incoming: RequestContract<String>(name: 'IncomingGetFile', read: readId),
        authentication: .none,
        issues: {NotFound.info, PreconditionFailed.info},
        responses: _responses,
      ),
      (_) => const GetFileHandler(),
    ),
  ],
  dependencies: 'deps',
  work: const UnitOfWork.none(reason: 'a test of the ranges'),
  interceptors: interceptors,
);

void main() {
  final app = _app();

  Future<MkResponse> get(String id, {String? range, String? ifRange, HttpMethod method = HttpMethod.get}) {
    var request = MkRequest(method, '/downloads/$id');
    if (range != null) request = request.header('range', range);
    if (ifRange != null) request = request.header('if-range', ifRange);
    return app.send(request);
  }

  setUp(_read.clear);

  test('a download of bytes gives one range with 206 and Content-Range', () async {
    final whole = await get('bytes');
    expect((whole.status, utf8.decode(whole.bytes)), (200, _text));
    expect(whole.headers['accept-ranges'], 'bytes');
    final cases = {
      'bytes=2-4': ('234', 'bytes 2-4/10'),
      'bytes=7-': ('789', 'bytes 7-9/10'),
      'bytes=-2': ('89', 'bytes 8-9/10'),
      'bytes=8-99': ('89', 'bytes 8-9/10'),
      'BYTES = 0 - 0': ('0', 'bytes 0-0/10'),
      'bytes=0-99999999999999999999': (_text, 'bytes 0-9/10'),
    };
    for (final MapEntry(key: value, value: (body, contentRange)) in cases.entries) {
      final response = await get('bytes', range: value);
      expect(response.status, 206, reason: value);
      expect(utf8.decode(response.bytes), body, reason: value);
      expect(response.headers['content-range'], contentRange, reason: value);
      expect(response.headers['accept-ranges'], 'bytes', reason: value);
      expect(response.contentType.toString(), startsWith('text/plain'), reason: value);
      expect(response.response.body.length, body.length, reason: value);
      expect(
        [
          for (final note in response.trace.steps.whereType<NoteRecorded>())
            if (note.key == 'range') note.value,
        ],
        [contentRange],
        reason: value,
      );
    }
  });

  test('a stream with a length gives the bytes of the range across its chunks', () async {
    for (final (value, body) in [('bytes=2-4', '234'), ('bytes=0-2', '012'), ('bytes=6-', '6789'), ('bytes=-1', '9')]) {
      final response = await get('stream', range: value);
      expect((response.status, utf8.decode(response.bytes)), (206, body), reason: value);
      expect(response.response.body.length, body.length, reason: value);
    }
  });

  test('a reader gives only the bytes of the range, and the engine does not read the body', () async {
    final response = await get('read', range: 'bytes=3-5');
    expect((response.status, utf8.decode(response.bytes)), (206, '345'));
    expect(_read, [const ByteRange(3, 5)]);
  });

  test('a failure of the reader gives its issues', () async {
    expect((await get('failed', range: 'bytes=0-1')).status, 503);
  });

  test('a range out of the body gives 416 with the size, and a list or a wrong range gives the whole body', () async {
    for (final value in ['bytes=10-', 'bytes=-0']) {
      final response = await get('bytes', range: value);
      expect(response.status, 416, reason: value);
      expect(response.headers['content-range'], 'bytes */10', reason: value);
      expect(response.bytes, isEmpty, reason: value);
    }
    for (final value in ['bytes=0-1,4-5', 'bytes=5-2', 'items=0-1', 'bytes=x-', 'bytes=-']) {
      final response = await get('bytes', range: value);
      expect((response.status, utf8.decode(response.bytes)), (200, _text), reason: value);
    }
  });

  test('If-Range applies the range only for the same strong tag or the same date', () async {
    expect((await get('bytes', range: 'bytes=0-0', ifRange: '"t1"')).status, 206);
    expect((await get('bytes', range: 'bytes=0-0', ifRange: '"old"')).status, 200);
    expect((await get('bytes', range: 'bytes=0-0', ifRange: 'W/"t1"')).status, 200);
    expect((await get('bytes', range: 'bytes=0-0', ifRange: 'Tue, 01 Dec 2026 08:30:00 GMT')).status, 206);
    expect((await get('bytes', range: 'bytes=0-0', ifRange: 'Tue, 01 Dec 2026 08:31:00 GMT')).status, 200);
    expect((await get('bytes', range: 'bytes=0-0', ifRange: 'not a date')).status, 200);
  });

  test('a weak tag, no length, ranges false or Accept-Ranges none give the whole body', () async {
    for (final id in ['weak', 'unknown', 'off']) {
      final response = await get(id, range: 'bytes=0-1');
      expect((response.status, utf8.decode(response.bytes)), (200, _text), reason: id);
      expect(response.headers['accept-ranges'], isNull, reason: id);
    }
    final none = await get('none', range: 'bytes=0-1');
    expect((none.status, none.headers['accept-ranges']), (200, 'none'));
  });

  test('HEAD gets Accept-Ranges and the length, and no range', () async {
    final response = await get('bytes', range: 'bytes=0-1', method: HttpMethod.head);
    expect(response.status, 200);
    expect(response.bytes, isEmpty);
    expect(response.response.body.length, 10);
    expect(response.headers['accept-ranges'], 'bytes');
    expect(response.headers['content-range'], isNull);
  });

  test('the conditional requests of a resource come before the range', () async {
    MkRequest file() => MkRequest.get('/files/f').header('range', 'bytes=0-1');
    expect((await app.send(file())).status, 206);
    final notModified = await app.send(file().header('if-none-match', '"f1"'));
    expect((notModified.status, notModified.headers['content-range']), (304, null));
    expect((await app.send(file().header('if-match', '"other"'))).status, 412);
  });

  test('the compression does not change a range, and a compressed body has no Accept-Ranges', () async {
    final compressed = _app(
      interceptors: [
        CompressionInterceptor<String>([Compressor('rev', (b) => b.reversed.toList())]),
      ],
    );
    Future<MkResponse> long({String? range}) {
      var request = MkRequest.get('/downloads/long').header('accept-encoding', 'rev');
      if (range != null) request = request.header('range', range);
      return compressed.send(request);
    }

    final whole = await long();
    expect((whole.response.body.contentEncoding, whole.headers['accept-ranges']), ('rev', null));
    final part = await long(range: 'bytes=0-1499');
    expect((part.status, part.response.body.contentEncoding, part.bytes.length), (206, null, 1500));
  });
}
