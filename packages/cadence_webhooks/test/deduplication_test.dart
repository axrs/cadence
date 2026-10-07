import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

const secret = 'whsec_test';

Checked<IncomingStripeEvent> readWebhook(RequestReader r) {
  final body = r.body(IncomingStripeEvent.contract.schema);
  return r.build(() => body());
}

const stripeWebhook = Endpoint<IncomingStripeEvent>.post(
  '/webhooks/stripe',
  name: 'StripeWebhook',
  incoming: RequestContract(name: 'IncomingStripeWebhook', read: readWebhook, body: BodyRule.required),
  authentication: Authentication.required,
  access: Access(credentials: {CredentialKind.webhook}),
  idempotency: StripeWebhookAuthenticator.idempotency,
  responses: {202: ResponseSpec.empty()},
);

/// Counts each event that the handler gets.
final class CountingHandler extends ActionHandler<IncomingStripeEvent> {
  CountingHandler(this.seen);
  final List<String> seen;

  @override
  Future<Reply> handle(IncomingStripeEvent incoming, RequestContext ctx) async {
    seen.add('${incoming.type} ${incoming.id}');
    return Reply.accepted();
  }
}

void main() {
  late MkClock clock;
  late List<String> seen;
  late MkApp<String> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 8, 12));
    seen = [];
    app = MkApp<String>(
      routes: [
        Route.of(
          stripeWebhook,
          (_) => CountingHandler(seen),
          authenticator: WebhookAuthenticator<String>.stripe(secrets: (_) => [secret], clock: clock),
        ),
      ],
      dependencies: 'deps',
      clock: clock,
    );
  });

  MkRequest delivery(Map<String, Object?> event) {
    final body = jsonEncode(event);
    final t = clock.now().millisecondsSinceEpoch ~/ 1000;
    final v1 = Hmac(sha256, utf8.encode(secret)).convert(utf8.encode('$t.$body'));
    return MkRequest.post(
      '/webhooks/stripe',
    ).raw(utf8.encode(body)).contentType('application/json').header('stripe-signature', 't=$t,v1=$v1');
  }

  Map<String, Object?> event(String id, {String type = 'customer.created'}) => {
    'id': id,
    'object': 'event',
    'type': type,
    'created': 1796731200,
    'data': {
      'object': {'id': 'cus_1'},
    },
  };

  test('a delivery of the same event again gets the stored 202, and the handler runs one time', () async {
    final first = await app.send(delivery(event('evt_1')));
    expect(first, hasStatus(202));
    final again = await app.send(delivery(event('evt_1')));
    expect(again, allOf(hasStatus(202), hasHeader('idempotent-replayed', ['true'])));
    expect(seen, ['customer.created evt_1']);
  });

  test('a new event id runs the handler again', () async {
    await app.send(delivery(event('evt_1')));
    await app.send(delivery(event('evt_2')));
    expect(seen, ['customer.created evt_1', 'customer.created evt_2']);
  });

  test('the same event id with an other body is 422 at /body/id', () async {
    await app.send(delivery(event('evt_1')));
    final changed = await app.send(delivery(event('evt_1', type: 'customer.updated')));
    expect(changed, allOf(hasStatus(422), hasIssue(code: IdempotencyKeyReused.info.code, pointer: '/body/id')));
  });

  test('a delivery with no event id is 422 at /body/id', () async {
    final res = await app.send(delivery({...event('evt_1')}..remove('id')));
    expect(res, allOf(hasStatus(422), hasIssue(code: 'cadence.required', pointer: '/body/id')));
    expect(seen, isEmpty);
  });
}
