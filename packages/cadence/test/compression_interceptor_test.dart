import 'dart:convert' hide JsonCodec;
import 'dart:io' show gzip;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Answers with a text of 2000 characters. The id `small` gives 10 characters, and `png` gives image bytes.
final class TextHandler extends ActionHandler<String> {
  const TextHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'same') return Reply.status(304, Payload.empty, headers: Headers.of({'etag': '"v1"'}));
    final length = incoming == 'small' ? 10 : 2000;
    final type = incoming == 'png' ? 'image/png' : 'text/plain; charset=utf-8';
    final encoding = incoming == 'zipped' ? 'gzip' : null;
    return Reply.ok(
      RawPayload(EncodedBody.bytes(utf8.encode('a' * length), contentType: type, contentEncoding: encoding)),
      headers: Headers.of({'etag': '"v1"'}),
    );
  }
}

/// A content coding for the test: it reverses the bytes.
List<int> reverse(List<int> bytes) => bytes.reversed.toList();

final compression = CompressionInterceptor<String>([
  const Compressor('br', reverse),
  Compressor('gzip', gzip.encode),
]);

Future<Handled> send(String id, {String? acceptEncoding, String? ifNoneMatch}) async {
  final app = App.build<String, String>(
    routes: [
      Route.of(
        const Endpoint<String>.get(
          '/texts/:id',
          name: 'GetText',
          incoming: RequestContract<String>(name: 'IncomingGetText', read: readId),
          authentication: .none,
          responses: {
            200: ResponseSpec.empty(headers: {'etag', 'vary'}),
            304: ResponseSpec.empty(headers: {'etag', 'vary'}),
          },
        ),
        (_) => const TextHandler(),
      ),
    ],
    root: 'root',
    work: const UnitOfWork.none(reason: 'no store'),
    interceptors: [compression],
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;
  return app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse('/texts/$id'),
      headers: Headers.of({'accept-encoding': ?acceptEncoding, 'if-none-match': ?ifNoneMatch}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
    ),
  );
}

void main() {
  group('a large text body with Accept-Encoding: gzip', () {
    test('is compressed with gzip', () async {
      final response = (await send('big', acceptEncoding: 'gzip')).response;

      expect(response.body.contentEncoding, 'gzip');
      expect(response.body.contentType, 'text/plain; charset=utf-8');
      expect(utf8.decode(gzip.decode(response.body.bytes!)), 'a' * 2000);
    });

    test('gets the coding in the ETag, and Vary: Accept-Encoding', () async {
      final response = (await send('big', acceptEncoding: 'gzip')).response;
      expect(response.headers.first('etag'), '"v1-gzip"');
      expect(response.headers.values('vary'), contains('Accept-Encoding'));
    });

    test('notes the coding in the trace', () async {
      final handled = await send('big', acceptEncoding: 'gzip');
      expect(
        handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
        contains(('compression', 'gzip')),
      );
    });
  });

  group('a 304 sends the ETag with the coding that the cache keeps from the 200', () {
    test('for a compressed 200', () async {
      final coded = await send('same', acceptEncoding: 'gzip', ifNoneMatch: '"v1-gzip"');
      expect((coded.response.status, coded.response.headers.first('etag')), (304, '"v1-gzip"'));
    });

    test('for a 200 that was not compressed', () async {
      final plain = await send('same', acceptEncoding: 'gzip', ifNoneMatch: '"v1"');
      expect(plain.response.headers.first('etag'), '"v1"');
    });

    test('for a request with no Accept-Encoding', () async {
      final identity = await send('same', ifNoneMatch: '"v1-gzip"');
      expect(identity.response.headers.first('etag'), '"v1"');
    });
  });

  for (final (accept, coding) in [
    ('gzip, br', 'br'),
    ('gzip, br;q=0.5', 'gzip'),
    ('*', 'br'),
    ('*, br;q=0', 'gzip'),
  ]) {
    test('the highest quality, then the order of the compressors, choose $coding for "$accept"', () async {
      expect((await send('big', acceptEncoding: accept)).response.body.contentEncoding, coding);
    });
  }

  for (final header in [null, 'identity', 'deflate', 'gzip;q=0']) {
    test('Accept-Encoding: $header sends the body as it is', () async {
      final response = (await send('big', acceptEncoding: header)).response;

      expect(response.body.contentEncoding, isNull);
      expect(response.headers.first('etag'), '"v1"');
      expect(response.headers.values('vary'), contains('Accept-Encoding'));
    });
  }

  for (final (name, id) in [('a small body', 'small'), ('an image', 'png')]) {
    test('$name is not compressed', () async {
      expect((await send(id, acceptEncoding: 'gzip')).response.body.contentEncoding, isNull);
    });
  }

  test('a body that is already encoded is not compressed again', () async {
    final zipped = (await send('zipped', acceptEncoding: 'br')).response;
    expect((zipped.body.contentEncoding, zipped.body.bytes!.length), ('gzip', 2000));
  });

  test('the trace has the node has_accept_encoding', () async {
    NodeVisited visit(Handled handled) =>
        handled.trace.steps.whereType<NodeVisited>().singleWhere((step) => step.node == .hasAcceptEncoding);
    expect(visit(await send('big', acceptEncoding: 'gzip')).answer, Answer.yes);
    expect(visit(await send('big')).answer, Answer.no);
  });

  test('textual accepts text, JSON, XML and CBOR', () {
    expect(
      [
        'text/html',
        'application/json',
        'application/problem+json',
        'application/xml',
        'application/cbor',
        'image/png',
        'application/octet-stream',
        null,
      ].map(CompressionInterceptor.textual),
      [true, true, true, true, true, false, false, false],
    );
  });
}
