import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/webhooks.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

// The example of the Standard Webhooks specification.
const _secret = 'whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw';
const _id = 'msg_p5jXN8AQM9LWM0D4loKWxJek';
const _body = '{"test": 2432232314}';
const _signature = 'v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE=';
final _at = DateTime.fromMillisecondsSinceEpoch(1614265330 * 1000, isUtc: true);

RawRequest _request(Map<String, String> headers, {String body = _body}) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse('/webhooks/acme'),
  headers: Headers.of(headers),
  body: RequestBody.bytes(utf8.encode(body)),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

StandardWebhookAuthenticator<List<String>> _authenticator({DateTime? now}) =>
    StandardWebhookAuthenticator(provider: 'acme', secrets: (secrets) => secrets, clock: MkClock(now ?? _at));

Map<String, String> _headers(List<String> secrets, {DateTime? at, String id = _id, String body = _body}) =>
    StandardWebhookSigner.of(secrets).valueOrNull!.headers(id: id, at: at ?? _at, body: utf8.encode(body));

/// The handler of the convention test: it records one effect for each event that it knows.
final class _Handler extends ActionHandler<String?> {
  const _Handler();

  @override
  Future<Reply> handle(String? incoming, RequestContext ctx) async {
    if (incoming == 'invoice.paid') ctx.effects.record(const _InvoicePaid());
    return Reply.accepted();
  }
}

/// The effect of a paid invoice.
final class _InvoicePaid {
  const _InvoicePaid();
}

Checked<String?> _read(RequestReader r) {
  final body = r.body(const ObjectRule(_type, strict: false));
  return r.build(() => body.value);
}

Checked<String?> _type(ObjectReader f) {
  final type = f.optional('type', const TextRule());
  return f.build(() => type.value);
}

const _endpoint = Endpoint<String?>.post(
  '/webhooks/acme',
  name: 'AcmeWebhook',
  incoming: RequestContract(name: 'IncomingAcmeWebhook', read: _read, body: .required),
  authentication: .required,
  access: Access(credentials: {.webhook}),
  idempotency: StandardWebhookAuthenticator.idempotency,
  responses: {202: ResponseSpec.empty()},
);

void main() {
  test('the signer gives the signature of the example of the specification', () {
    expect(_headers(const [_secret]), {
      'webhook-id': _id,
      'webhook-timestamp': '1614265330',
      'webhook-signature': _signature,
    });
  });

  test('the authenticator accepts the example, with the id of the message as the delivery id', () async {
    final outcome = await _authenticator().authenticate(_request(_headers(const [_secret])), const [_secret]);
    final identity = (outcome as Authenticated).identity;
    expect((identity.subject, identity.claims['deliveryId']), ('webhook:acme', _id));
  });

  test('during a rotation, the signer signs with each secret, and a receiver with one of them accepts', () async {
    final next = StandardWebhookSigner.newSecret(random: Random(1));
    final headers = _headers([next, _secret]);
    expect(headers['webhook-signature']!.split(' '), hasLength(2));
    expect(await _authenticator().authenticate(_request(headers), const [_secret]), isA<Authenticated>());
    expect(await _authenticator().authenticate(_request(headers), [next]), isA<Authenticated>());
  });

  test('a changed body, an old time, a wrong secret or no id is refused', () async {
    final good = _headers(const [_secret]);
    Future<String?> reason(RawRequest request, {DateTime? now, List<String> secrets = const [_secret]}) async =>
        switch (await _authenticator(now: now).authenticate(request, secrets)) {
          Refused(:final issues) => (issues.first.kind as AuthenticationInvalid).reason,
          Anonymous() || Authenticated() => null,
        };
    expect(await reason(_request(good, body: '{"test": 1}')), 'signature');
    expect(await reason(_request(good), now: _at.add(const Duration(minutes: 6))), 'timestamp');
    expect(await reason(_request(good), secrets: [StandardWebhookSigner.newSecret()]), 'signature');
    expect(await reason(_request({...good}..remove('webhook-id'))), 'signature');
    expect(await reason(_request({...good, 'webhook-signature': 'v2,abc'})), 'signature');
  });

  test('a secret that is not whsec_ and a key of 16 bytes is an issue, each at its index', () {
    final issues = StandardWebhookSigner.of(const ['nope', 'whsec_c2hvcnQ=', 'whsec_!!', _secret]).issuesOrNull!;
    expect(issues.map((issue) => issue.at.pointer), ['/secrets/0', '/secrets/1', '/secrets/2']);
  });

  test('an issue of a secret does not show the secret', () {
    final issues = StandardWebhookSigner.of(const ['nope']).issuesOrNull!;
    expect('$issues', isNot(contains('nope')));
  });

  test('a list with no secret is an issue', () {
    expect(StandardWebhookSigner.of(const []).issuesOrNull!.single.code, 'cadence.required');
  });

  test('a new secret has a key of 24 bytes', () {
    final secret = StandardWebhookSigner.newSecret();
    expect(base64.decode(secret.substring('whsec_'.length)), hasLength(24));
    expect(StandardWebhookSigner.of([secret]), isA<Pass<Object?>>());
  });

  test('the whole convention, with the rotated secret', () async {
    final clock = MkClock(DateTime.utc(2026, 12, 13, 12));
    final next = StandardWebhookSigner.newSecret(random: Random(2));
    final signer = MkWebhook.standard(provider: 'acme', clock: clock);
    final app = MkApp<List<String>>(
      routes: [
        Route.of(
          _endpoint,
          (_) => const _Handler(),
          authenticator: WebhookAuthenticator<List<String>>.standard(
            provider: 'acme',
            secrets: (secrets) => secrets,
            clock: clock,
          ),
        ),
      ],
      deps: [next, signer.secret],
      effects: EffectHandling(
        registry: EffectRegistry([
          EffectRoute.afterCommit<_InvoicePaid, List<String>>(handle: (effect, ctx, secrets) async => const Pass(null)),
        ]),
      ),
      clock: clock,
    );
    await expectWebhookConvention(
      app,
      _endpoint,
      signer: signer,
      sample: const {'type': 'invoice.paid', 'data': <String, Object?>{}},
      rotatedSecret: next,
    );
  });
}
