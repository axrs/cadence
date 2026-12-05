import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

typedef Refund = ({String paymentId, int amount, int limit, String? trace, String? session});

Checked<({int amount, String? reason})> readBody(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  final reason = f.optional('reason', const TextRule(maxLength: 10));
  return f.build(() => (amount: amount.value, reason: reason.value));
}

/// The values that the contract made, in the sequence of the requests.
final List<Refund> parsed = [];

Checked<Refund> readRefund(RequestReader r) {
  final paymentId = r.path('paymentId', const TextRule(pattern: r'^pay_', patternName: 'payment_id'));
  final limit = r.queryOr('limit', const Integer(max: 50), 10);
  final trace = r.header('X-Trace', const TextRule());
  final session = r.cookie('session', const TextRule());
  final body = r.body(const ObjectRule(readBody));
  final result = r.build(
    () => (
      paymentId: paymentId.value,
      amount: body.value.amount,
      limit: limit.value,
      trace: trace.value,
      session: session.value,
    ),
  );
  if (result case Pass(:final value)) parsed.add(value);
  return result;
}

const createRefund = RequestContract<Refund>(name: 'IncomingCreateRefund', read: readRefund, body: .required);

final app = App.build<String, String>(
  routes: [
    Route.of(
      const Endpoint<Refund>(
        name: 'CreateRefund',
        method: HttpMethod.post,
        path: '/payments/:paymentId/refunds',
        incoming: createRefund,
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'test'),
        responses: {},
      ),
      (deps) => FakeHandler(deps),
    ),
  ],
  root: 'root',
  codecs: CodecRegistry(const [JsonCodec(), FormCodec()], fallback: const JsonCodec()),
).valueOrNull!;

RawRequest post(
  String uri,
  String body, {
  String contentType = 'application/json',
  Map<String, Object> headers = const {},
}) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse(uri),
  headers: Headers.of({'content-type': contentType, ...headers}),
  body: RequestBody.bytes(utf8.encode(body)),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

/// The issues of the problem as `pointer code` texts.
List<String> issuesOf(RawResponse response) => [
  for (final issue in (jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List)
    '${(issue as Map)['pointer']} ${issue['code']}',
];

void main() {
  setUp(parsed.clear);

  test('a correct request passes from_content with all its parts', () async {
    final handled = await app.handle(
      post(
        '/payments/pay_1/refunds?limit=20',
        '{"amount": 5}',
        headers: {'x-trace': 'abc', 'cookie': 'session=s1; other=x'},
      ),
    );
    expect(handled.response.status, 204);
    expect(handled.trace.terminalNode, Node.toContent);
    expect(parsed.single, (paymentId: 'pay_1', amount: 5, limit: 20, trace: 'abc', session: 's1'));
  });

  test('the issues of the path, the query and the body come back together in one 422', () async {
    final handled = await app.handle(
      post('/payments/ord_1/refunds?limit=99', '{"amount": 0, "reason": "far too long"}'),
    );
    expect(handled.response.status, 422);
    expect(issuesOf(handled.response), [
      '/path/paymentId cadence.invalid_format',
      '/query/limit cadence.too_large',
      '/body/amount cadence.too_small',
      '/body/reason cadence.too_large',
    ]);
    expect(handled.trace.terminalNode, Node.fromContent);
    expect(parsed, isEmpty);
  });

  test('a JSON body is strict, and a form body reads texts', () async {
    expect(issuesOf((await app.handle(post('/payments/pay_1/refunds', '{"amount": "5"}'))).response), [
      '/body/amount cadence.type_mismatch',
    ]);
    final form = await app.handle(
      post('/payments/pay_1/refunds', 'amount=7', contentType: 'application/x-www-form-urlencoded'),
    );
    expect(form.response.status, 204);
    expect(parsed.single.amount, 7);
  });

  test('a body that does not decode gives 400 Malformed', () async {
    final handled = await app.handle(post('/payments/pay_1/refunds', '{"amount":'));
    expect(handled.response.status, 400);
    expect(issuesOf(handled.response).single, endsWith('cadence.malformed'));
    expect(handled.trace.terminalNode, Node.fromContent);
  });

  test('the charset of Content-Type goes to the codec', () async {
    final latin = await app.handle(
      post('/payments/pay_1/refunds', '{"amount": 5}', contentType: 'application/json; charset=latin1'),
    );
    expect(issuesOf(latin.response).single, endsWith('cadence.malformed'));
    final utf = await app.handle(
      post('/payments/pay_1/refunds', '{"amount": 5}', contentType: 'application/json; charset=utf-8'),
    );
    expect(utf.response.status, 204);
  });

  test('a query escape that does not decode is a literal text for the contract', () async {
    final handled = await app.handle(post('/payments/pay_1/refunds?limit=%zz', '{"amount": 5}'));
    expect(issuesOf(handled.response), ['/query/limit cadence.type_mismatch']);
  });

  test('the path parameters are decoded before the contract reads them', () async {
    await app.handle(post('/payments/pay_%C3%A9/refunds', '{"amount": 5}'));
    expect(parsed.single.paymentId, 'pay_é');
  });
}
