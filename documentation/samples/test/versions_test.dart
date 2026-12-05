import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/concepts/versions.dart';
import 'package:test/test.dart';

/// A `GET` of [target] with the [headers].
RawRequest get(String target, [Map<String, String> headers = const {}]) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(target),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

/// The app at the time [now].
SimpleApp<NotesDeps> appAt(DateTime now) => buildVersionedNotesApp((
  notes: NoteStore({'nte_1': const Note('Buy milk')}),
), clock: FixedClock(now)).valueOrNull!;

/// The decoded body of [response].
Object? bodyOf(RawResponse response) => jsonDecode(utf8.decode(response.body.bytes!));

void main() {
  final app = appAt(DateTime.utc(2026, 12, 9));

  test('version 1 gives the old shape, with Deprecation, Sunset and the Link to the migration guide', () async {
    final response = (await app.handle(get('/v1/notes/nte_1'))).response;
    expect(response.status, 200);
    expect(bodyOf(response), {'text': 'Buy milk'});
    expect(response.headers.first('api-version'), '1');
    expect(response.headers.first('deprecation'), '@${DateTime.utc(2026, 10).millisecondsSinceEpoch ~/ 1000}');
    expect(response.headers.first('sunset'), 'Thu, 01 Apr 2027 00:00:00 GMT');
    expect(response.headers.first('link'), '<https://example.com/notes/v2>; rel="deprecation"');
  });

  test('version 2 comes from the path or the header, and a request with no version gets version 1', () async {
    for (final request in [
      get('/v2/notes/nte_1'),
      get('/notes/nte_1', {'api-version': '2'}),
    ]) {
      final response = (await app.handle(request)).response;
      expect(bodyOf(response), {'id': 'nte_1', 'text': 'Buy milk', 'tags': <Object?>[]});
      expect(response.headers.first('deprecation'), isNull);
    }
    expect((await app.handle(get('/notes/nte_1'))).response.headers.first('api-version'), '1');
  });

  test('a version that the app does not know gives 400 at its source', () async {
    final response = (await app.handle(get('/v3/notes/nte_1'))).response;
    expect(response.status, 400);
    final issue = ((bodyOf(response)! as Map)['issues'] as List).single as Map;
    expect((issue['code'], issue['pointer']), ('cadence.unsupported_version', '/path'));
  });

  test('after the sunset, version 1 gives 410 with the Link, and version 2 continues', () async {
    final later = appAt(DateTime.utc(2027, 5));
    final gone = (await later.handle(get('/v1/notes/nte_1'))).response;
    expect(gone.status, 410);
    expect(gone.headers.first('link'), '<https://example.com/notes/v2>; rel="deprecation"');
    expect((await later.handle(get('/v2/notes/nte_1'))).response.status, 200);
  });
}
