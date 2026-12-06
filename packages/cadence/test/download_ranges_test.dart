import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/with_headers.dart';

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
  Future<Reply> handleMissing(String incoming, RequestContext ctx) async => Reply.fail(NotFound('file', id: incoming));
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
  deps: 'deps',
  work: const UnitOfWork.none(reason: 'a test of the ranges'),
  interceptors: interceptors,
);

/// The values of the `range` notes in the trace of [response].
List<Object?> rangeNotes(MkResponse response) => response.trace.steps
    .whereType<NoteRecorded>()
    .where((note) => note.key == 'range')
    .map((note) => note.value)
    .toList();

/// A compressor that gives the bytes in the reverse sequence, with the coding `rev`.
final reverse = Compressor('rev', (bytes) => bytes.reversed.toList());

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

/// The boundary of the `multipart/byteranges` body of [response].
String boundaryOf(MkResponse response) {
  final type = response.response.body.contentType!;
  expect(type, startsWith('multipart/byteranges; boundary='));
  return type.split('boundary=').last;
}

void main() {
  final app = _app();

  Future<MkResponse> get(String id, {String? range, String? ifRange, HttpMethod method = HttpMethod.get}) =>
      app.send(withHeaders(MkRequest(method, '/downloads/$id'), {'range': range, 'if-range': ifRange}));

  setUp(_read.clear);

  test('a download of bytes gives the whole body with Accept-Ranges', () async {
    final whole = await get('bytes');
    expect((whole.status, utf8.decode(whole.bytes)), (200, _text));
    expect(whole.headers['accept-ranges'], 'bytes');
  });

  for (final (value, body, contentRange) in [
    ('bytes=2-4', '234', 'bytes 2-4/10'),
    ('bytes=7-', '789', 'bytes 7-9/10'),
    ('bytes=-2', '89', 'bytes 8-9/10'),
    ('bytes=8-99', '89', 'bytes 8-9/10'),
    ('BYTES = 0 - 0', '0', 'bytes 0-0/10'),
    ('bytes=0-99999999999999999999', _text, 'bytes 0-9/10'),
  ]) {
    test('the range $value of bytes gives 206 with $contentRange', () async {
      final response = await get('bytes', range: value);

      expect((response.status, utf8.decode(response.bytes)), (206, body));
      expect((response.headers['content-range'], response.headers['accept-ranges']), (contentRange, 'bytes'));
      expect('${response.contentType}', startsWith('text/plain'));
      expect(response.response.body.length, body.length);
    });

    test('the range $value notes $contentRange in the trace', () async {
      expect(rangeNotes(await get('bytes', range: value)), [contentRange]);
    });
  }

  for (final (value, body) in [('bytes=2-4', '234'), ('bytes=0-2', '012'), ('bytes=6-', '6789'), ('bytes=-1', '9')]) {
    test('a stream with a length gives the bytes of the range $value across its chunks', () async {
      final response = await get('stream', range: value);
      expect((response.status, utf8.decode(response.bytes)), (206, body));
      expect(response.response.body.length, body.length);
    });
  }

  test('a reader gives only the bytes of the range, and the engine does not read the body', () async {
    final response = await get('read', range: 'bytes=3-5');
    expect((response.status, utf8.decode(response.bytes)), (206, '345'));
    expect(_read, [const ByteRange(3, 5)]);
  });

  test('a failure of the reader gives its issues', () async {
    expect((await get('failed', range: 'bytes=0-1')).status, 503);
  });

  for (final value in ['bytes=10-', 'bytes=-0', 'bytes=20-,30-40,-0']) {
    test('the range $value, out of the body, gives 416 with the size', () async {
      final response = await get('bytes', range: value);
      expect((response.status, response.headers['content-range']), (416, 'bytes */10'));
      expect(response.bytes, isEmpty);
    });
  }

  for (final value in ['bytes=5-2', 'items=0-1', 'bytes=x-', 'bytes=-', 'bytes=0-1,x']) {
    test('the wrong range $value gives the whole body', () async {
      final response = await get('bytes', range: value);
      expect((response.status, utf8.decode(response.bytes)), (200, _text));
    });
  }

  for (final (name, ifRange, status) in [
    ('the same strong tag', '"t1"', 206),
    ('another tag', '"old"', 200),
    ('a weak tag', 'W/"t1"', 200),
    ('the same date', 'Tue, 01 Dec 2026 08:30:00 GMT', 206),
    ('another date', 'Tue, 01 Dec 2026 08:31:00 GMT', 200),
    ('a text that is not a date', 'not a date', 200),
  ]) {
    test('If-Range with $name gives $status', () async {
      expect((await get('bytes', range: 'bytes=0-0', ifRange: ifRange)).status, status);
    });
  }

  for (final (name, id) in [('a weak tag', 'weak'), ('no length', 'unknown'), ('ranges false', 'off')]) {
    test('a download with $name gives the whole body with no Accept-Ranges', () async {
      final response = await get(id, range: 'bytes=0-1');
      expect((response.status, utf8.decode(response.bytes)), (200, _text));
      expect(response.headers['accept-ranges'], isNull);
    });
  }

  test('a download with Accept-Ranges none gives the whole body', () async {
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

  group('the conditional requests of a resource come before the range', () {
    MkRequest file() => MkRequest.get('/files/f').header('range', 'bytes=0-1');

    test('a range of a resource gives 206', () async {
      expect((await app.send(file())).status, 206);
    });

    test('a matched If-None-Match gives 304 with no range', () async {
      final notModified = await app.send(file().header('if-none-match', '"f1"'));
      expect((notModified.status, notModified.headers['content-range']), (304, null));
    });

    test('an If-Match that does not match gives 412', () async {
      expect((await app.send(file().header('if-match', '"other"'))).status, 412);
    });
  });

  group('a list of ranges', () {
    for (final (id, type) in [
      ('bytes', 'text/plain; charset=utf-8'),
      ('stream', 'text/plain; charset=utf-8'),
      ('read', null),
    ]) {
      test('gives 206 with multipart/byteranges and an exact length, from $id', () async {
        final response = await get(id, range: 'bytes=0-1, 4-5,8-');

        expect((response.status, response.headers['content-range']), (206, null));
        final body = utf8.decode(response.bytes);
        expect(body, multipart(boundaryOf(response), [(0, 1), (4, 5), (8, 9)], type: type));
        expect(response.response.body.length, response.bytes.length);
      });

      test('notes the ranges of $id in the trace', () async {
        expect(rangeNotes(await get(id, range: 'bytes=0-1, 4-5,8-')), ['bytes 0-1,4-5,8-9/10']);
      });
    }

    test('a reader reads each range', () async {
      await get('read', range: 'bytes=0-1, 4-5,8-');
      expect(_read, [const ByteRange(0, 1), const ByteRange(4, 5), const ByteRange(8, 9)]);
    });

    test('the same request gives the same boundary', () async {
      final first = await get('bytes', range: 'bytes=0-1,4-5');
      final again = await get('stream', range: 'bytes=0-1,4-5');
      expect(boundaryOf(first), boundaryOf(again));
    });

    test('another request gives another boundary', () async {
      final first = await get('bytes', range: 'bytes=0-1,4-5');
      expect(boundaryOf(first), isNot(boundaryOf(await get('bytes', range: 'bytes=0-1,4-6'))));
    });

    test('merges the ranges that overlap or touch', () async {
      final merged = await get('bytes', range: 'bytes=0-2,2-4,8-');
      expect(utf8.decode(merged.bytes), multipart(boundaryOf(merged), [(0, 4), (8, 9)]));
    });

    test('sorts the ranges', () async {
      final sorted = await get('stream', range: 'bytes=6-7,0-1');
      expect(utf8.decode(sorted.bytes), multipart(boundaryOf(sorted), [(0, 1), (6, 7)]));
    });

    for (final (value, contentRange, body) in [
      ('bytes=0-1,2-3', 'bytes 0-3/10', '0123'),
      ('bytes=0-0,20-', 'bytes 0-0/10', '0'),
      ('bytes=-3,8-9', 'bytes 7-9/10', '789'),
    ]) {
      test('the list $value, which merges or loses a range out of the body, gives one range', () async {
        final one = await get('bytes', range: value);
        expect((one.status, one.headers['content-range'], utf8.decode(one.bytes)), (206, contentRange, body));
      });
    }

    for (final (name, value) in [
      ('17 ranges', 'bytes=${[for (var i = 0; i < 17; i++) '$i-$i'].join(',')}'),
      ('too many ranges that overlap', 'bytes=0-5,1-6,2-7,3-8'),
      ('too many ranges that go back', 'bytes=8-8,6-6,4-4,2-2'),
    ]) {
      test('$name give the whole body', () async {
        final response = await get('bytes', range: value);
        expect((response.status, utf8.decode(response.bytes)), (200, _text));
      });
    }

    test('16 ranges give 206', () async {
      final sixteen = await get('bytes', range: 'bytes=${[for (var i = 0; i < 16; i += 2) '$i-$i'].join(',')}');
      expect(sixteen.status, 206);
    });

    test('a body with a Content-Encoding gets one range', () async {
      expect((await get('encoded', range: 'bytes=0-1')).status, 206);
    });

    test('a body with a Content-Encoding gets the whole body for a list', () async {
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

  group('the compression', () {
    final compressed = _app(
      interceptors: [
        CompressionInterceptor<String>([reverse]),
      ],
    );

    Future<MkResponse> long({String? range}) => compressed.send(
      withHeaders(MkRequest.get('/downloads/long'), {'accept-encoding': 'rev', 'range': range}),
    );

    test('gives a compressed body with no Accept-Ranges', () async {
      final whole = await long();
      expect((whole.response.body.contentEncoding, whole.headers['accept-ranges']), ('rev', null));
    });

    test('does not change a range', () async {
      final part = await long(range: 'bytes=0-1499');
      expect((part.status, part.response.body.contentEncoding, part.bytes.length), (206, null, 1500));
    });

    test('does not change a list of ranges, also when each body is compressible', () async {
      final all = _app(
        interceptors: [
          CompressionInterceptor<String>([reverse], compressible: (_) => true),
        ],
      );
      final parts = await all.send(
        MkRequest.get('/downloads/long').header('accept-encoding', 'rev').header('range', 'bytes=0-1499,1600-'),
      );
      expect((parts.status, parts.response.body.contentEncoding), (206, null));
    });
  });
}
