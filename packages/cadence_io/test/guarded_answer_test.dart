import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

App<String, Object?> _app() =>
    (App.build(routes: const [], root: 'deps', work: FakeUnitOfWork<String>()) as Pass<App<String, Object?>>).value;

RawRequest _request(Stream<List<int>> body) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('http://localhost/missing'),
  headers: const Headers.empty(),
  body: RequestBody.stream(body),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Future<GuardedAnswer> _answer(
  Map<String, List<String>> headers, {
  Stream<List<int>> body = const Stream.empty(),
  RawRequest Function(Stream<List<int>> body) requestOf = _request,
  int unreadLimit = GuardedBody.defaultUnreadLimit,
}) => answerGuarded(
  _app(),
  AfterResponseQueue(),
  headers: headers,
  body: body,
  requestOf: requestOf,
  unreadLimit: unreadLimit,
);

void main() {
  test('gives the response of the app, and keeps the connection open', () async {
    final answer = await _answer(const {});
    expect(answer.response.status, 404);
    expect(answer.response.headers.first('connection'), isNull);
  });

  test('gives a 400 with Connection: close for a forwarded header that changes the path', () async {
    var asked = false;
    final answer = await _answer(
      const {
        'x-forwarded-host': ['x/_admin/ping?'],
      },
      requestOf: (body) {
        asked = true;
        return _request(body);
      },
    );
    expect(answer.response.status, 400);
    expect(answer.response.headers.first('connection'), 'close');
    expect(asked, isFalse);
  });

  test('gives a 500 with no body if the request does not build', () async {
    final answer = await _answer(const {}, requestOf: (_) => throw const FormatException('bad target'));
    expect(answer.response.status, 500);
    expect(answer.response.body.bytes, isEmpty);
  });

  test('gives Connection: close if more than the limit of the body remains', () async {
    final answer = await _answer(
      const {},
      body: Stream.value(List.filled(10, 0)),
      unreadLimit: 4,
    );
    expect(answer.response.status, 404);
    expect(answer.response.headers.first('connection'), 'close');
  });

  test('discards a rest of the body that is not larger than the limit', () async {
    final answer = await _answer(const {}, body: Stream.value(List.filled(4, 0)), unreadLimit: 4);
    expect(answer.response.headers.first('connection'), isNull);
  });
}
