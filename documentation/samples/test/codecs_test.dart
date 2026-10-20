import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/guides/codecs.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  late MkApp<NotesDeps> app;

  setUp(() {
    app = MkApp<NotesDeps>(
      routes: codecRoutes,
      dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk'), 'nte_2': Note('x' * 2000)})),
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      codecs: codecRegistry,
      interceptors: [compression],
    );
  });

  test('Accept chooses the format of the response, and the data stays the same', () async {
    final cbor = await app.send(MkRequest.get('/notes/nte_1').accept('application/cbor'));
    expect(cbor, allOf(hasHeader('content-type', ['application/cbor']), hasData({'text': 'Buy milk'})));
    final xml = await app.send(MkRequest.get('/notes/nte_1').accept('application/xml'));
    expect(utf8.decode(xml.bytes), contains('<text>Buy milk</text>'));
  });

  test('an HTML form is a body too, and a media type that the endpoint does not consume gets 415', () async {
    final form = MkRequest.post(
      '/notes',
    ).contentType('application/x-www-form-urlencoded').raw(utf8.encode('text=Buy+bread'));
    expect(await app.send(form), hasData({'text': 'Buy bread'}));
    final xml = MkRequest.post('/notes').contentType('application/xml').raw(utf8.encode('<data/>'));
    expect(await app.send(xml), hasProblem(status: 415));
  });

  test('a large response is compressed if the client accepts gzip', () async {
    final res = await app.send(MkRequest.get('/notes/nte_2').header('accept-encoding', 'gzip'));
    expect(res.response.body.contentEncoding, 'gzip');
    expect(res, hasHeader('vary', contains('Accept-Encoding')));
  });
}
// #enddocregion test
