@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

/// One request that the fake endpoint got.
typedef _Sent = ({Uri url, Map<String, String> headers, String body});

final class _Deps {
  _Deps(this.webhooks);
  final OutgoingWebhooks<_Deps> webhooks;
  final store = InMemoryWebhookStore();
  final disabled = <WebhookDisabled>[];
}

const _changeProduct = Endpoint<void>(
  name: 'ChangeProduct',
  method: HttpMethod.post,
  path: '/products/prd_1',
  incoming: RequestContract<void>(name: 'IncomingChangeProduct', read: _readNothing),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test of the webhooks'),
  responses: {204: ResponseSpec.empty()},
);

Checked<void> _readNothing(RequestReader r) => r.build(() {});

final class _ChangeProduct extends ActionHandler<void> {
  const _ChangeProduct(this.webhooks);
  final OutgoingWebhooks<_Deps> webhooks;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    ctx.effects.webhook(webhooks, 'product.changed', {'id': 'prd_1', 'price': 1999});
    return const Reply.noContent();
  }
}

const _secret = 'whsec_c3Vic2NyaXB0aW9uIHNpZ25pbmcga2V5';

WebhookSubscription _subscription(String id, String host, {Set<String> types = const {'product.changed'}}) =>
    WebhookSubscription(
      id: SubscriptionId(id),
      url: Uri.parse('https://$host/hooks'),
      secrets: const [_secret],
      eventTypes: types,
    );

void main() {
  late MkClock clock;
  late List<_Sent> sent;
  late Map<String, int> statuses;
  late MkApp<_Deps> app;
  late _Deps deps;

  MkApp<_Deps> build({bool allowPrivate = false}) {
    final webhooks = OutgoingWebhooks<_Deps>(
      subscriptions: (d) => d.store,
      deliveries: (d) => d.store,
      post: (url, headers, body, {required timeout}) async {
        sent.add((url: url, headers: headers, body: utf8.decode(body)));
        return Pass(statuses[url.host] ?? 204);
      },
      resolve: (host) async => Pass([InternetAddress(host.startsWith('private') ? '10.0.0.7' : '203.0.113.9')]),
      allowPrivateAddresses: allowPrivate,
      onDisabled: (notice, d) async {
        d.disabled.add(notice);
        return const Pass(null);
      },
    );
    deps = _Deps(webhooks);
    return MkApp<_Deps>(
      routes: [Route.of(_changeProduct, (d) => _ChangeProduct(d.webhooks))],
      deps: deps,
      jobs: Jobs(registry: JobRegistry(webhookJobs(webhooks))),
      clock: clock,
    );
  }

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 13, 9));
    sent = [];
    statuses = {};
    app = build();
  });

  test('each enabled subscription of the type gets the payload, signed as Standard Webhooks', () async {
    await deps.store.save(_subscription('sub_1', 'a.example.com'));
    await deps.store.save(_subscription('sub_2', 'b.example.com', types: const {'*'}));
    await deps.store.save(_subscription('sub_3', 'c.example.com', types: const {'order.paid'}));
    expect(await app.send(MkRequest.post('/products/prd_1')), hasStatus(204));
    await app.jobs.runUntilSettled();

    expect([for (final s in sent) s.url.host]..sort(), ['a.example.com', 'b.example.com']);
    final first = sent.first;
    expect(jsonDecode(first.body), {
      'type': 'product.changed',
      'timestamp': '2026-12-13T09:00:00.000Z',
      'data': {'id': 'prd_1', 'price': 1999},
    });
    expect(sent.map((s) => s.headers['webhook-id']).toSet(), hasLength(1), reason: 'one message has one id');
    final receiver = StandardWebhookAuthenticator<List<String>>(provider: 'shop', secrets: (s) => s, clock: clock);
    final outcome = await receiver.authenticate(
      RawRequest(
        method: HttpMethod.post,
        uri: first.url,
        headers: Headers.of(first.headers),
        body: RequestBody.bytes(utf8.encode(first.body)),
        meta: const RequestMeta(requestId: RequestId('req_9'), source: 'test'),
      ),
      const [_secret],
    );
    expect(outcome, isA<Authenticated>());
    final log = (await deps.store.attempts(const SubscriptionId('sub_1'))).valueOrNull!;
    expect([for (final a in log) (a.outcome, a.status, a.attempt)], [(AttemptOutcome.delivered, 204, 1)]);
  });

  test('a failing endpoint gets the same message again, then is disabled after 5 days', () async {
    statuses['down.example.com'] = 500;
    await deps.store.save(_subscription('sub_1', 'down.example.com'));
    await app.send(MkRequest.post('/products/prd_1'));
    await app.jobs.runUntilSettled(maxRounds: 200);

    expect(sent.map((s) => (s.headers['webhook-id'], s.body)).toSet(), hasLength(1), reason: 'each retry is the same');
    expect(sent.length, greaterThan(5));
    final after = (await deps.store.find(const SubscriptionId('sub_1'))).valueOrNull!;
    expect(after.state, SubscriptionState.disabled);
    expect(after.disabledAt!.difference(after.failingSince!), greaterThanOrEqualTo(const Duration(days: 5)));
    expect([for (final notice in deps.disabled) notice.subscription.id], ['sub_1']);
    expect((await deps.store.attempts(const SubscriptionId('sub_1'), limit: 100)).valueOrNull, hasLength(sent.length));

    sent.clear();
    await app.send(MkRequest.post('/products/prd_1'));
    await app.jobs.runUntilSettled();
    expect(sent, isEmpty, reason: 'a disabled subscription gets nothing');
  });

  test('a private address gets no request, unless the app allows it', () async {
    await deps.store.save(_subscription('sub_1', 'private.example.com'));
    await app.send(MkRequest.post('/products/prd_1'));
    await app.jobs.runQueued();
    await app.jobs.runQueued();
    expect(sent, isEmpty);
    final log = (await deps.store.attempts(const SubscriptionId('sub_1'))).valueOrNull!;
    expect(log.single.error, contains('private address'));

    app = build(allowPrivate: true);
    await deps.store.save(_subscription('sub_1', 'private.example.com'));
    await app.send(MkRequest.post('/products/prd_1'));
    await app.jobs.runUntilSettled();
    expect(sent, hasLength(1));
  });

  test('a public address is not private, loopback, link-local, shared or unique local', () {
    final cases = {
      '8.8.8.8': true,
      '2606:4700::1111': true,
      '10.1.2.3': false,
      '172.20.0.1': false,
      '192.168.0.1': false,
      '100.64.0.1': false,
      '169.254.169.254': false,
      '127.0.0.1': false,
      '0.0.0.0': false,
      '::1': false,
      'fd00::1': false,
      'fe80::1': false,
      '::ffff:10.0.0.1': false,
    };
    for (final MapEntry(key: text, value: public) in cases.entries) {
      expect(isPublicAddress(InternetAddress(text)), public, reason: text);
    }
  });

  test('the HTTP client does not follow a redirect, and stops at the timeout', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    // The test server answers each request on its own. The stream does not wait for the answer.
    // ignore: avoid-passing-async-when-sync-expected
    server.listen((request) async {
      if (request.uri.path == '/slow') await Future<void>.delayed(const Duration(seconds: 2));
      request.response
        ..statusCode = request.uri.path == '/moved' ? 302 : 204
        ..headers.set('location', '/elsewhere');
      await request.response.close();
    });
    Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
    expect(
      (await httpWebhookPost(at('/moved'), const {}, const [], timeout: const Duration(seconds: 5))).valueOrNull,
      302,
    );
    final slow = await httpWebhookPost(at('/slow'), const {}, const [], timeout: const Duration(milliseconds: 200));
    expect(slow.issuesOrNull?.first.code, 'cadence.upstream_timeout');
  });
}
