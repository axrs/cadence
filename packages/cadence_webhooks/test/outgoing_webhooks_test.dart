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

const _sellProduct = Endpoint<void>(
  name: 'SellProduct',
  method: HttpMethod.post,
  path: '/sales',
  incoming: RequestContract<void>(name: 'IncomingSellProduct', read: _readNothing),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test of the webhooks'),
  responses: {204: ResponseSpec.empty()},
);

const _sellBadly = Endpoint<void>(
  name: 'SellBadly',
  method: HttpMethod.post,
  path: '/bad-sales',
  incoming: RequestContract<void>(name: 'IncomingSellBadly', read: _readNothing),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test of the webhooks'),
  responses: {204: ResponseSpec.empty()},
);

/// Records a webhook with a timestamp, bytes and a decimal, or with an infinite number that JSON cannot write.
final class _SellProduct extends ActionHandler<void> {
  const _SellProduct(this.webhooks, {this.writable = true});
  final OutgoingWebhooks<_Deps> webhooks;
  final bool writable;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    ctx.effects.webhook(webhooks, 'product.sold', {
      'soldAt': DataTimestamp(DateTime.utc(2026, 12, 13, 9, 30)),
      'receipt': DataBytes([1, 2, 3]),
      'price': DataDecimal(BigInt.from(1999), 2),
      if (!writable) 'ratio': double.infinity,
    });
    return const Reply.noContent();
  }
}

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

/// The request of the receiver for the [sent] message.
RawRequest _requestOf(_Sent sent) => RawRequest(
  method: HttpMethod.post,
  uri: sent.url,
  headers: Headers.of(sent.headers),
  body: RequestBody.bytes(utf8.encode(sent.body)),
  meta: const RequestMeta(requestId: RequestId('req_9'), source: 'test'),
);

/// Answers /moved with a redirect, and /slow after 2 seconds with 204.
Future<void> _answerMovedOrSlow(HttpRequest request) async {
  if (request.uri.path == '/slow') await Future<void>.delayed(const Duration(seconds: 2));
  request.response
    ..statusCode = request.uri.path == '/moved' ? 302 : 204
    ..headers.set('location', '/elsewhere');
  await request.response.close();
}

void main() {
  late MkClock clock;
  late List<_Sent> sent;
  late Map<String, int> statuses;
  late MkApp<_Deps> app;
  late _Deps deps;

  MkApp<_Deps> build({bool allowPrivate = false, bool strict = true}) {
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
      routes: [
        Route.of(_changeProduct, (d) => _ChangeProduct(d.webhooks)),
        Route.of(_sellProduct, (d) => _SellProduct(d.webhooks)),
        Route.of(_sellBadly, (d) => _SellProduct(d.webhooks, writable: false)),
      ],
      deps: deps,
      jobs: Jobs(registry: JobRegistry(webhookJobs(webhooks))),
      clock: clock,
      strict: strict,
    );
  }

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 13, 9));
    sent = [];
    statuses = {};
    app = build();
  });

  group('with three subscriptions, two of them for the type', () {
    setUp(() async {
      await deps.store.save(_subscription('sub_1', 'a.example.com'));
      await deps.store.save(_subscription('sub_2', 'b.example.com', types: const {'*'}));
      await deps.store.save(_subscription('sub_3', 'c.example.com', types: const {'order.paid'}));
      expect(await app.send(MkRequest.post('/products/prd_1')), hasStatus(204));
      await app.jobs.runUntilSettled();
    });

    test('each enabled subscription of the type gets the payload', () {
      expect(sent.map((s) => s.url.host).toList()..sort(), ['a.example.com', 'b.example.com']);
      expect(jsonDecode(sent.first.body), {
        'type': 'product.changed',
        'timestamp': '2026-12-13T09:00:00.000Z',
        'data': {'id': 'prd_1', 'price': 1999},
      });
    });

    test('one message has one id', () {
      expect(sent.map((s) => s.headers['webhook-id']).toSet(), hasLength(1));
    });

    test('the payload is signed as Standard Webhooks', () async {
      final receiver = StandardWebhookAuthenticator<List<String>>(provider: 'shop', secrets: (s) => s, clock: clock);
      expect(await receiver.authenticate(_requestOf(sent.first), const [_secret]), isA<Authenticated>());
    });

    test('the log of the subscription has the delivered attempt', () async {
      final log = (await deps.store.attempts(const SubscriptionId('sub_1'))).valueOrNull!;
      expect(log.map((a) => (a.outcome, a.status, a.attempt)), [(AttemptOutcome.delivered, 204, 1)]);
    });
  });

  group('the data of a message', () {
    setUp(() => deps.store.save(_subscription('sub_1', 'a.example.com', types: const {'*'})));

    test('is written with the JSON codec, so a timestamp, bytes and a decimal become text', () async {
      expect(await app.send(MkRequest.post('/sales')), hasStatus(204));
      await app.jobs.runUntilSettled();
      expect((jsonDecode(sent.single.body) as Map)['data'], {
        'soldAt': '2026-12-13T09:30:00.000Z',
        'receipt': 'AQID',
        'price': '19.99',
      });
    });

    test('that JSON cannot write fails the request, and sends nothing', () async {
      // The 500 is the response that the test checks, so strict mode is off.
      app = build(strict: false);
      await deps.store.save(_subscription('sub_1', 'a.example.com', types: const {'*'}));
      expect(await app.send(MkRequest.post('/bad-sales')), hasStatus(500));
      await app.jobs.runUntilSettled();
      expect(sent, isEmpty);
    });
  });

  group('a failing endpoint', () {
    setUp(() async {
      statuses['down.example.com'] = 500;
      await deps.store.save(_subscription('sub_1', 'down.example.com'));
      await app.send(MkRequest.post('/products/prd_1'));
      await app.jobs.runUntilSettled(maxRounds: 200);
    });

    test('gets the same message again, and each attempt is in the log', () async {
      expect(sent.map((s) => (s.headers['webhook-id'], s.body)).toSet(), hasLength(1));
      expect(sent.length, greaterThan(5));
      expect(
        (await deps.store.attempts(const SubscriptionId('sub_1'), limit: 100)).valueOrNull,
        hasLength(sent.length),
      );
    });

    test('is disabled after 5 days, with a notice', () async {
      final after = (await deps.store.find(const SubscriptionId('sub_1'))).valueOrNull!;
      expect(after.state, SubscriptionState.disabled);
      expect(after.disabledAt!.difference(after.failingSince!), greaterThanOrEqualTo(const Duration(days: 5)));
      expect(deps.disabled.map((notice) => notice.subscription.id), ['sub_1']);
    });

    test('gets nothing when it is disabled', () async {
      sent.clear();
      await app.send(MkRequest.post('/products/prd_1'));
      await app.jobs.runUntilSettled();
      expect(sent, isEmpty);
    });
  });

  test('a private address gets no request, and the log has the reason', () async {
    await deps.store.save(_subscription('sub_1', 'private.example.com'));
    await app.send(MkRequest.post('/products/prd_1'));
    await app.jobs.runQueued();
    await app.jobs.runQueued();
    expect(sent, isEmpty);
    final log = (await deps.store.attempts(const SubscriptionId('sub_1'))).valueOrNull!;
    expect(log.single.error, contains('private address'));
  });

  test('a private address gets the request if the app allows it', () async {
    app = build(allowPrivate: true);
    await deps.store.save(_subscription('sub_1', 'private.example.com'));
    await app.send(MkRequest.post('/products/prd_1'));
    await app.jobs.runUntilSettled();
    expect(sent, hasLength(1));
  });

  for (final (text, public) in [
    ('8.8.8.8', true),
    ('2606:4700::1111', true),
    ('10.1.2.3', false),
    ('172.20.0.1', false),
    ('192.168.0.1', false),
    ('100.64.0.1', false),
    ('169.254.169.254', false),
    ('127.0.0.1', false),
    ('0.0.0.0', false),
    ('::1', false),
    ('fd00::1', false),
    ('fe80::1', false),
    ('::ffff:10.0.0.1', false),
    ('::10.0.0.1', false),
    ('64:ff9b::a00:1', false),
    ('64:ff9b::808:808', true),
    ('2002:a00:1::1', false),
    ('2002:808:808::1', true),
    ('198.18.0.1', false),
    ('198.19.255.1', false),
    ('192.0.0.8', false),
    ('240.0.0.1', false),
    ('255.255.255.255', false),
    ('198.20.0.1', true),
  ]) {
    test('$text is ${public ? '' : 'not '}a public address', () {
      expect(isPublicAddress(InternetAddress(text)), public);
    });
  }

  group('the HTTP client', () {
    late HttpServer server;
    Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      // The test server answers each request on its own. The stream does not wait for the answer.
      // ignore: avoid-passing-async-when-sync-expected
      server.listen(_answerMovedOrSlow);
    });
    tearDown(() => server.close(force: true));

    test('does not follow a redirect', () async {
      final moved = await httpWebhookPost(at('/moved'), const {}, const [], timeout: const Duration(seconds: 5));
      expect(moved.valueOrNull, 302);
    });

    test('the public client connects to no private address, also through a host name', () async {
      final local = Uri.parse('http://localhost:${server.port}/moved');
      final refused = await publicWebhookPost(local, const {}, const [], timeout: const Duration(seconds: 5));
      expect(refused.issuesOrNull?.first.code, 'cadence.upstream_failed');
      final any = await httpWebhookPost(local, const {}, const [], timeout: const Duration(seconds: 5));
      expect(any.valueOrNull, 302);
    });

    test('stops at the timeout', () async {
      final slow = await httpWebhookPost(at('/slow'), const {}, const [], timeout: const Duration(milliseconds: 200));
      expect(slow.issuesOrNull?.first.code, 'cadence.upstream_timeout');
    });
  });
}
