import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

final class FixedClock implements Clock {
  FixedClock(this.time);
  DateTime time;
  @override
  DateTime now() => time;
}

final now = DateTime.utc(2026, 12, 8, 12);

/// A scheme for the tests: `x-test-signature: t=<seconds>,v1=<hex>`, signed over `"$t.$body"`.
WebhookAuthenticator<List<String>> authenticator({Duration? tolerance = const Duration(minutes: 5), int? max}) =>
    WebhookAuthenticator<List<String>>.hmac(
      provider: 'test',
      scheme: 'x-test-signature',
      secrets: (secrets) => secrets,
      tolerance: tolerance,
      clock: FixedClock(now),
      maxBodyBytes: max ?? WebhookAuthenticator.defaultMaxBodyBytes,
      signature: (request, body) {
        final parts = {
          for (final part in request.header('x-test-signature')!.split(','))
            if (part.split('=') case [final key, final value]) key: value,
        };
        final t = int.tryParse(parts['t'] ?? '');
        final v1 = hexBytes(parts['v1'] ?? '');
        if (t == null || v1.isEmpty) return null;
        return WebhookSignature(
          payload: [...utf8.encode('$t.'), ...body],
          signatures: [v1],
          signedAt: DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true),
          deliveryId: request.header('x-test-delivery'),
        );
      },
    );

String sign(String secret, int t, String body) =>
    Hmac(sha256, utf8.encode(secret)).convert(utf8.encode('$t.$body')).toString();

RawRequest request(String body, {String? signature, Map<String, String> headers = const {}, bool stream = false}) {
  final bytes = utf8.encode(body);
  return RawRequest(
    method: HttpMethod.post,
    uri: Uri.parse('/webhooks/test'),
    headers: Headers.of({
      'x-test-signature': ?signature,
      for (final MapEntry(:key, :value) in headers.entries) key: value,
    }),
    body: stream ? RequestBody.stream(Stream.value(bytes)) : RequestBody.bytes(bytes),
    meta: const RequestMeta(requestId: 'req_1', source: 'test'),
  );
}

int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

String signed(String secret, String body, {DateTime? at}) {
  final t = seconds(at ?? now);
  return 't=$t,v1=${sign(secret, t, body)}';
}

Object? kindOf(AuthOutcome outcome) => switch (outcome) {
  Refused(:final issues) => issues.single.kind,
  _ => outcome,
};

void main() {
  const body = '{"id":"evt_1","type":"thing.done"}';

  test('a correct signature gives the identity of the provider, with the kind webhook', () async {
    final outcome = await authenticator().authenticate(
      request(body, signature: signed('whsec_1', body), headers: {'x-test-delivery': 'd_1'}),
      ['whsec_1'],
    );
    final identity = (outcome as Authenticated).identity;
    expect(identity.subject, 'webhook:test');
    expect(identity.issuer, 'test');
    expect(identity.kind, CredentialKind.webhook);
    expect(identity.claims, {'signedAt': '2026-12-08T12:00:00.000Z', 'deliveryId': 'd_1'});
  });

  test('without the header of the scheme, the credential is required', () async {
    final outcome = await authenticator().authenticate(request(body), ['whsec_1']);
    expect(kindOf(outcome), isA<AuthenticationRequired>().having((kind) => kind.scheme, 'scheme', 'x-test-signature'));
  });

  test('a signature in a wrong form, a wrong secret or a changed body is an invalid signature', () async {
    for (final (name, req) in [
      ('wrong form', request(body, signature: 'nonsense')),
      ('wrong secret', request(body, signature: signed('whsec_other', body))),
      ('changed body', request('$body ', signature: signed('whsec_1', body))),
    ]) {
      final kind = kindOf(await authenticator().authenticate(req, ['whsec_1']));
      expect(kind, isA<AuthenticationInvalid>().having((kind) => kind.reason, 'reason', 'signature'), reason: name);
    }
  });

  test('a signed time out of the tolerance, before or after, is an invalid timestamp', () async {
    for (final at in [now.subtract(const Duration(minutes: 6)), now.add(const Duration(minutes: 6))]) {
      final kind = kindOf(
        await authenticator().authenticate(request(body, signature: signed('w', body, at: at)), ['w']),
      );
      expect(kind, isA<AuthenticationInvalid>().having((kind) => kind.reason, 'reason', 'timestamp'));
    }
    final edge = now.subtract(const Duration(minutes: 5));
    expect(
      await authenticator().authenticate(request(body, signature: signed('w', body, at: edge)), ['w']),
      isA<Authenticated>(),
    );
  });

  test('with no tolerance, an old signature is correct', () async {
    final old = now.subtract(const Duration(days: 30));
    final outcome = await authenticator(tolerance: null).authenticate(
      request(body, signature: signed('w', body, at: old)),
      ['w'],
    );
    expect(outcome, isA<Authenticated>());
  });

  test('each secret of the list verifies, so a secret can change with no downtime', () async {
    final req = request(body, signature: signed('whsec_old', body));
    expect(await authenticator().authenticate(req, ['whsec_new', 'whsec_old']), isA<Authenticated>());
  });

  test('a body larger than the limit is PayloadTooLarge, before the signature is read', () async {
    final outcome = await authenticator(max: 8).authenticate(
      request(body, signature: signed('w', body), stream: true),
      ['w'],
    );
    expect(kindOf(outcome), isA<PayloadTooLarge>());
  });

  test('the engine can read the body again after the authenticator', () async {
    final req = request(body, signature: signed('w', body), stream: true);
    expect(await authenticator().authenticate(req, ['w']), isA<Authenticated>());
    expect(utf8.decode((await req.body.bytes(limit: 1024)).valueOrNull!), body);
  });

  test('constantTimeEquals and hexBytes', () {
    expect(constantTimeEquals([1, 2], [1, 2]), isTrue);
    expect(constantTimeEquals([1, 2], [1, 3]), isFalse);
    expect(constantTimeEquals([1, 2], [1, 2, 0]), isFalse);
    expect(constantTimeEquals([], []), isTrue);
    expect(hexBytes('0aFf'), [10, 255]);
    expect(hexBytes('abc'), isEmpty);
    expect(hexBytes('zz'), isEmpty);
    expect(Uint8List.fromList(hexBytes('')), isEmpty);
  });
}
