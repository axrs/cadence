import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/testing/mock_server.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Sends the [request] to the [app].
Future<MkResponse> send(App<Object?, Object?> app, MkRequest request) async {
  final raw = request.toRaw(codecs: app.codecs, versions: app.versions, requestId: 'req_1').valueOrNull!;
  return MkResponse.read(await app.handle(raw), codecs: app.codecs, namespace: app.namespace);
}

void main() {
  // #docregion test
  final mock = mockApp(MockServer.build().valueOrNull!, seed: 1).valueOrNull!;

  test('the mock gives the first example, and Prefer chooses an other response', () async {
    expect(await send(mock, MkRequest.get('/notes/nte_9')), hasData({'id': 'nte_1', 'text': 'Buy milk'}));

    final long = MkRequest.get('/notes/nte_9').header('prefer', 'example=long');
    expect(await send(mock, long), hasData(containsPair('id', 'nte_2')));

    final missing = MkRequest.get('/notes/nte_9').header('prefer', 'code=404');
    expect(await send(mock, missing), hasProblem(status: 404));
  });
  // #enddocregion test
}
