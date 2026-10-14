import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

typedef Incoming = ({String orderId, String plan});

Checked<Incoming> readOrder(RequestReader r) {
  final orderId = r.path('orderId', const TextRule());
  final plan = r.queryOr('plan', const TextRule(), 'pro');
  return r.build(() => (orderId: orderId(), plan: plan()));
}

/// The dependencies of a request: the members of each order, and the orders with a payment.
typedef Shop = ({Map<String, Set<String>> members, Set<String> paid});

/// The gates, in short: a caller who is not a member gets `404`, and an unpaid order gets `402`.
final class RefundHandler extends ActionHandler<Incoming> {
  RefundHandler(this.shop);

  final Shop shop;

  /// The calls of the gates, in sequence.
  static final List<String> calls = [];

  @override
  Checked<void> ensureAuthorized(Incoming incoming, RequestContext ctx) {
    calls.add('ensureAuthorized ${incoming.orderId} ${ctx.identity?.subject}');
    final members = shop.members[incoming.orderId] ?? const {};
    if (members.contains(ctx.identity?.subject)) return Checked.ok;
    ctx.note('refund.denied', incoming.orderId);
    return Fail(Issues.single(NotFound('order', incoming.orderId)));
  }

  @override
  Future<Checked<void>> ensurePaid(Incoming incoming, RequestContext ctx) async {
    calls.add('ensurePaid ${incoming.orderId}');
    return shop.paid.contains(incoming.orderId)
        ? Checked.ok
        : Fail(Issues.single(PaymentRequired(feature: 'refunds', plan: incoming.plan)));
  }

  @override
  Future<Reply> handle(Incoming incoming, RequestContext ctx) async => const Reply.noContent();
}

/// Gives each request the identity in the header `x-user`.
final class HeaderAuthenticator implements Authenticator<Shop> {
  const HeaderAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Shop dependencies) async => switch (request.header('x-user')) {
    final subject? => Authenticated(Identity(subject: subject, issuer: 'test', kind: CredentialKind.user)),
    null => const Anonymous(),
  };
}

final Shop shop = (
  members: {
    'ord_1': {'usr_1'},
    'ord_2': {'usr_1', 'usr_2'},
  },
  paid: {'ord_2'},
);

final app = App.build<Shop, Shop>(
  routes: [
    const Route.of(
      Endpoint<Incoming>(
        name: 'CreateRefund',
        method: HttpMethod.post,
        path: '/orders/:orderId/refunds',
        incoming: RequestContract<Incoming>(name: 'IncomingCreateRefund', read: readOrder),
        authentication: Authentication.required,
        idempotency: Idempotency.notApplicable(reason: 'test'),
        responses: {},
        issues: {NotFound.info},
      ),
      RefundHandler.new,
    ),
  ],
  root: shop,
  authenticator: const HeaderAuthenticator(),
).valueOrNull!;

RawRequest post(String path, {String? user}) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse(path),
  headers: user == null ? const Headers.empty() : Headers.of({'x-user': user}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: 'req_1', source: 'test'),
);

List<Object?> codesOf(RawResponse response) => [
  for (final issue in (jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List) (issue as Map)['code'],
];

void main() {
  setUp(RefundHandler.calls.clear);

  test('a member of a paid order passes both gates, in sequence', () async {
    final handled = await app.handle(post('/orders/ord_2/refunds', user: 'usr_2'));
    expect(handled.response.status, 204);
    expect(RefundHandler.calls, ['ensureAuthorized ord_2 usr_2', 'ensurePaid ord_2']);
    expect(handled.trace.terminalNode, Node.toContent);
  });

  test('a caller who is not a member gets 404, and ensurePaid does not run', () async {
    final handled = await app.handle(post('/orders/ord_1/refunds', user: 'usr_2'));
    expect(handled.response.status, 404);
    expect(codesOf(handled.response), ['cadence.not_found']);
    expect(RefundHandler.calls, ['ensureAuthorized ord_1 usr_2']);
    expect(handled.trace.terminalNode, Node.isForbidden);
  });

  test('a member of an unpaid order gets 402 with the plan', () async {
    final handled = await app.handle(post('/orders/ord_1/refunds?plan=team', user: 'usr_1'));
    expect(handled.response.status, 402);
    final issue = ((jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map)['issues'] as List).single as Map;
    expect(issue['params'], {'feature': 'refunds', 'plan': 'team'});
    expect(handled.trace.terminalNode, Node.isPaid);
  });

  test('a gate gets the parsed incoming value and the identity, and its note goes into the trace', () async {
    final handled = await app.handle(post('/orders/ord_9/refunds', user: 'usr_1'));
    expect(RefundHandler.calls.single, 'ensureAuthorized ord_9 usr_1');
    expect(
      handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
      [('auth.subject', 'usr_1'), ('refund.denied', 'ord_9')],
    );
  });

  test('the gates do not run when an earlier node stops the request', () async {
    expect((await app.handle(post('/orders/ord_2/refunds'))).response.status, 401);
    expect(RefundHandler.calls, isEmpty);
  });

  test('a gate that throws gives a 500 at the safety net', () async {
    final broken = App.build<Shop, Shop>(
      routes: [Route.of(app.routes.single.endpoint, (shop) => ThrowingHandler())],
      root: shop,
      authenticator: const HeaderAuthenticator(),
    ).valueOrNull!;
    final handled = await broken.handle(post('/orders/ord_2/refunds', user: 'usr_2'));
    expect((handled.response.status, handled.trace.terminalNode), (500, Node.safetyNet));
  });
}

final class ThrowingHandler extends ActionHandler<Object?> {
  @override
  Checked<void> ensureAuthorized(Object? incoming, RequestContext ctx) => throw StateError('broken gate');

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}
