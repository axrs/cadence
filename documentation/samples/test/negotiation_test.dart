import 'dart:convert' hide JsonCodec;
import 'dart:io' show gzip;

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/concepts/negotiation.dart';
import 'package:test/test.dart';

/// A `GET` of the note [id] with the [headers].
RawRequest get(String id, Map<String, String> headers) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/notes/$id'),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  final app = buildNegotiatedNotesApp((
    notes: NoteStore({'nte_1': const Note('Buy milk'), 'nte_2': Note('x' * 2000)}),
  )).valueOrNull!;

  test('JSON is the default, and a media type that the app does not have is a 406', () async {
    final json = (await app.handle(get('nte_1', {}))).response;
    expect((json.status, json.body.contentType), (200, 'application/json'));
    final csv = (await app.handle(get('nte_1', {'accept': 'text/csv'}))).response;
    expect((csv.status, csv.body.contentType), (406, 'application/problem+json'));
  });

  test('Accept-Language chooses the messages of the problem', () async {
    final response = (await app.handle(get('nte_9', {'accept-language': 'de'}))).response;
    expect(response.status, 404);
    expect(response.headers.first('content-language'), 'de');
    final problem = jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;
    expect(problem['title'], 'Die Ressource wurde nicht gefunden');
    expect(((problem['issues']! as List).single as Map)['message'], 'Die Notiz existiert nicht');
  });

  test('a large body is compressed for Accept-Encoding, and a small body is not', () async {
    final large = (await app.handle(get('nte_2', {'accept-encoding': 'gzip'}))).response;
    expect(large.body.contentEncoding, 'gzip');
    expect(jsonDecode(utf8.decode(gzip.decode(large.body.bytes!))), {'text': 'x' * 2000});
    final small = (await app.handle(get('nte_1', {'accept-encoding': 'gzip'}))).response;
    expect(small.body.contentEncoding, isNull);
  });

  test('a rendered payload runs the renderer of the accepted media type', () {
    final encoder = ReplyEncoder(app.codecs);
    String body(String accept) => utf8.decode(
      encoder
          .encode(noteAsText(const Note('Tea & cake')), accept: AcceptHeader.parse(accept), requestId: 'req_1')
          .response
          .body
          .bytes!,
    );
    expect(body('text/plain'), 'Tea & cake');
    expect(body('text/html'), '<p>Tea &amp; cake</p>');
  });
}
