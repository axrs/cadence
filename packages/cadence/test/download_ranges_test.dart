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
/// - `encoded`: a list of bytes with a `Content-Encoding`.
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
      'encoded' => RawPayload(EncodedBody.bytes(bytes, contentType: 'text/plain', contentEncoding: 'gzip')),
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

  test('a range out of the body gives 416 with the size, and a wrong range gives the whole body', () async {
    for (final value in ['bytes=10-', 'bytes=-0', 'bytes=20-,30-40,-0']) {
      final response = await get('bytes', range: value);
      expect(response.status, 416, reason: value);
      expect(response.headers['content-range'], 'bytes */10', reason: value);
      expect(response.bytes, isEmpty, reason: value);
    }
    for (final value in ['bytes=5-2', 'items=0-1', 'bytes=x-', 'bytes=-', 'bytes=0-1,x']) {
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

  group('a list of ranges', () {
    /// Gives the body of `multipart/byteranges` with the [boundary] for the [parts] of [_text].
    String multipart(String boundary, List<(int, int)> parts, {String? type = 'text/plain; charset=utf-8'}) {
      final text = StringBuffer();
      for (final (index, (start, end)) in parts.indexed) {
        text
          ..write(index == 0 ? '' : '\r\n')
          ..write('--$boundary\r\n')
          ..write(type == null ? '' : 'Content-Type: $type\r\n')
          ..write('Content-Range: bytes $start-$end/10\r\n\r\n')
          ..write(_text.substring(start, end + 1));
      }
      return '$text\r\n--$boundary--\r\n';
    }

    String boundaryOf(MkResponse response) {
      final type = response.response.body.contentType!;
      expect(type, startsWith('multipart/byteranges; boundary='));
      return type.split('boundary=').last;
    }

    test('gives 206 with multipart/byteranges and an exact length, from bytes, a stream and a reader', () async {
      for (final (id, type) in [
        ('bytes', 'text/plain; charset=utf-8'),
        ('stream', 'text/plain; charset=utf-8'),
        ('read', null),
      ]) {
        final response = await get(id, range: 'bytes=0-1, 4-5,8-');
        expect(response.status, 206, reason: id);
        expect(response.headers['content-range'], isNull, reason: id);
        final body = utf8.decode(response.bytes);
        expect(body, multipart(boundaryOf(response), [(0, 1), (4, 5), (8, 9)], type: type), reason: id);
        expect(response.response.body.length, response.bytes.length, reason: id);
        expect(
          [
            for (final note in response.trace.steps.whereType<NoteRecorded>())
              if (note.key == 'range') note.value,
          ],
          ['bytes 0-1,4-5,8-9/10'],
          reason: id,
        );
      }
      expect(_read, [const ByteRange(0, 1), const ByteRange(4, 5), const ByteRange(8, 9)]);
    });

    test('the same request gives the same boundary', () async {
      final first = await get('bytes', range: 'bytes=0-1,4-5');
      final again = await get('stream', range: 'bytes=0-1,4-5');
      expect(boundaryOf(first), boundaryOf(again));
      expect(boundaryOf(first), isNot(boundaryOf(await get('bytes', range: 'bytes=0-1,4-6'))));
    });

    test('merges the ranges that overlap or touch, sorts them, and ignores a range out of the body', () async {
      final merged = await get('bytes', range: 'bytes=0-2,2-4,8-');
      expect(utf8.decode(merged.bytes), multipart(boundaryOf(merged), [(0, 4), (8, 9)]));
      final sorted = await get('stream', range: 'bytes=6-7,0-1');
      expect(utf8.decode(sorted.bytes), multipart(boundaryOf(sorted), [(0, 1), (6, 7)]));
      for (final (value, contentRange, body) in [
        ('bytes=0-1,2-3', 'bytes 0-3/10', '0123'),
        ('bytes=0-0,20-', 'bytes 0-0/10', '0'),
        ('bytes=-3,8-9', 'bytes 7-9/10', '789'),
      ]) {
        final one = await get('bytes', range: value);
        expect((one.status, one.headers['content-range'], utf8.decode(one.bytes)), (206, contentRange, body));
      }
    });

    test('too many ranges, or too many that overlap or go back, give the whole body', () async {
      final many = 'bytes=${[for (var i = 0; i < 17; i++) '$i-$i'].join(',')}';
      for (final value in [many, 'bytes=0-5,1-6,2-7,3-8', 'bytes=8-8,6-6,4-4,2-2']) {
        final response = await get('bytes', range: value);
        expect((response.status, utf8.decode(response.bytes)), (200, _text), reason: value);
      }
      final sixteen = await get('bytes', range: 'bytes=${[for (var i = 0; i < 16; i += 2) '$i-$i'].join(',')}');
      expect(sixteen.status, 206);
    });

    test('a body with a Content-Encoding gets one range, and a list gives the whole body', () async {
      expect((await get('encoded', range: 'bytes=0-1')).status, 206);
      final list = await get('encoded', range: 'bytes=0-1,4-5');
      expect((list.status, list.bytes.length), (200, 10));
    });

    test('HEAD gives no range for a list', () async {
      final response = await get('bytes', range: 'bytes=0-1,4-5', method: HttpMethod.head);
      expect((response.status, response.response.body.length, response.bytes.length), (200, 10, 0));
    });

    test('a failure of the reader for one part gives its issues', () async {
      expect((await get('failed', range: 'bytes=0-1,4-5')).status, 503);
    });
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
    final all = _app(
      interceptors: [
        CompressionInterceptor<String>([Compressor('rev', (b) => b.reversed.toList())], compressible: (_) => true),
      ],
    );
    final parts = await all.send(
      MkRequest.get('/downloads/long').header('accept-encoding', 'rev').header('range', 'bytes=0-1499,1600-'),
    );
    expect((parts.status, parts.response.body.contentEncoding), (206, null));
  });
}
