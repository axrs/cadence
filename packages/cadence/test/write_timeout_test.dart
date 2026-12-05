import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

Route<Object?, String> route(String name, {Timeouts timeouts = .none}) => .of(
  Endpoint(
    name: name,
    method: HttpMethod.post,
    path: '/${name.toLowerCase()}',
    incoming: const RequestContract<String>(name: 'IncomingNote', read: readNothing, body: .required),
    authentication: .none,
    idempotency: const Idempotency.notApplicable(reason: 'test'),
    timeouts: timeouts,
    responses: const {},
  ),
  (String deps) => const FakeHandler<String>(),
);

/// An app with the [limits], and an endpoint `Uploads` with a `write` time of 5 seconds.
App<String, String> build(RequestLimits limits) => App.build<String, String>(
  routes: [
    route('Notes'),
    route('Uploads', timeouts: const Timeouts(write: Duration(seconds: 5))),
  ],
  root: 'root',
  security: SecurityPolicy.strict(limits: limits),
  observability: const Observability(logs: LogPolicy(outputs: [])),
).valueOrNull!;

RawRequest post(String path) => .new(
  method: HttpMethod.post,
  uri: Uri.parse(path),
  headers: Headers.of({'content-type': 'application/json'}),
  body: RequestBody.bytes(utf8.encode('{}')),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  final app = build(const RequestLimits.standard(timeouts: Timeouts(write: Duration(seconds: 2))));

  test('the response has the write time of the app', () async {
    expect((await app.handle(post('/notes'))).writeTimeout, const Duration(seconds: 2));
  });

  test('the write time of an endpoint comes first', () async {
    expect((await app.handle(post('/uploads'))).writeTimeout, const Duration(seconds: 5));
  });

  test('a request that no route matched has the write time of the app', () async {
    final handled = await app.handle(post('/missing'));
    expect(handled.response.status, 404);
    expect(handled.writeTimeout, const Duration(seconds: 2));
  });

  test('with no write time in the app, the standard time applies', () async {
    final standard = build(const RequestLimits.standard(timeouts: .none));
    expect((await standard.handle(post('/notes'))).writeTimeout, const Duration(seconds: 30));
  });
}
