import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _key = '8e03978e-40d5-43e8-bc93-6894a57f9324';

Checked<int> _readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  return r.build(() => body.value);
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount.value);
}

const _endpoint = Endpoint<int>(
  name: 'Refund',
  method: HttpMethod.post,
  path: '/refunds',
  incoming: RequestContract<int>(name: 'IncomingAmount', read: _readAmount, body: .required),
  authentication: .required,
  idempotency: Idempotency.required(),
  responses: {201: ResponseSpec.empty()},
);

/// A handler that counts its calls.
final class _Counting extends ActionHandler<int> {
  _Counting(this.calls);

  final List<int> calls;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    calls.add(incoming);
    return Reply.created(Payload.empty, location: Uri.parse('/refunds/1'));
  }
}

/// Builds an app with only the dev routes, which explain a request to the [app].
App<Object?, Object?> explainApp(App<Object?, Object?> app) => App.build<Object?, Object?>(
  routes: devToolRoutes<Object?>(const [], traces: RingBufferTraceStore(), explain: app.explain),
  root: null,
  work: const UnitOfWork.none(reason: 'no store'),
  security: const SecurityPolicy.strict(environment: .local),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

/// A request to the explain route for a refund of 5 with the key of the test.
final explainRequest = RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse('/_cadence/api/explain'),
  headers: Headers.of({'content-type': 'application/json'}),
  body: RequestBody.bytes(
    utf8.encode(
      jsonEncode({
        'method': 'post',
        'target': '/refunds',
        'headers': [
          {'name': 'content-type', 'value': 'application/json'},
          {'name': 'idempotency-key', 'value': _key},
        ],
        'body': '{"amount": 5}',
      }),
    ),
  ),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  late FakeIdempotencyStore store;
  late FakeUnitOfWork<String> work;
  late List<int> calls;
  late App<String, String> app;

  setUp(() {
    store = FakeIdempotencyStore(clock: MkClock(DateTime.utc(2026, 12, 8)));
    work = FakeUnitOfWork<String>();
    calls = [];
    app = App.build<String, String>(
      routes: [Route<int, String>.of(_endpoint, (_) => _Counting(calls))],
      root: 'root',
      work: work,
      authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
      idempotency: IdempotencyKeys(store: (_) => store),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
  });

  RawRequest request({int amount = 5}) =>
      MkRequest.post('/refunds', data: {'amount': amount}).idempotencyKey(_key).toRaw(codecs: app.codecs).valueOrNull!;

  test('a dry run stops at handle, before the handler, with the note explain', () async {
    final handled = await app.explain(request());
    expect(handled.response.status, 204);
    expect((handled.trace.terminalNode, handled.trace.status), (Node.handle, 204));
    expect(handled.trace, hasNote('explain', true));
    expect(handled.trace, visited([.isAuthorized, .fromContent, .checkIdempotency, .handle]));
  });

  test('a dry run calls nothing, claims no key, rolls the work back and has no work after the response', () async {
    final handled = await app.explain(request());
    expect(calls, isEmpty);
    expect(store.log, isEmpty);
    expect(work.log, ['begin#1', 'rollback#1']);
    expect(handled.afterResponse, isNull);
  });

  test('a dry run gives the same issues as a request', () async {
    final explained = await app.explain(request(amount: 0));
    final handled = await app.handle(request(amount: 0));
    expect(explained.response.status, handled.response.status);
    expect(explained.trace.terminalNode, Node.fromContent);
    expect(calls, isEmpty);
    expect(work.log, ['begin#1', 'rollback#1', 'begin#2', 'rollback#2']);
  });

  test('handle is not a dry run', () async {
    expect((await app.handle(request())).response.status, 201);
    expect(calls, [5]);
  });

  test('the explain route gives the status and the trace of a dry run', () async {
    final response = await explainApp(app).call(explainRequest);
    expect(response.status, 200);
    final data = jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;
    final trace = data['trace']! as Map<String, Object?>;
    expect((data['status'], trace['terminalNode'], trace['requestId']), (204, 'handle', 'explain_req_1'));
    expect(calls, isEmpty);
  });
}
