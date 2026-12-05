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
WebhookAuthenticator<List<String>> authenticator({
  Duration? tolerance = const Duration(minutes: 5),
  int? max,
  ReplayWindow? replay,
  Clock? clock,
}) => .hmac(
  provider: 'test',
  scheme: 'x-test-signature',
  secrets: (secrets) => secrets,
  tolerance: tolerance,
  replay: replay,
  clock: clock ?? FixedClock(now),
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
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  );
}

int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

String signed(String secret, String body, {DateTime? at}) {
  final t = seconds(at ?? now);
  return 't=$t,v1=${sign(secret, t, body)}';
}

Object? kindOf(AuthOutcome outcome) => switch (outcome) {
  Refused(:final issues) => issues.single.kind,
  Anonymous() || Authenticated() => outcome,
};

void main() {
  const body = '{"id":"evt_1","type":"thing.done"}';

  test('a correct signature gives the identity of the provider, with the kind webhook', () async {
    final outcome = await authenticator().authenticate(
      request(body, signature: signed('whsec_1_signing_key', body), headers: {'x-test-delivery': 'd_1'}),
      ['whsec_1_signing_key'],
    );
    final identity = (outcome as Authenticated).identity;
    expect(identity.subject, 'webhook:test');
    expect(identity.issuer, 'test');
    expect(identity.kind, CredentialKind.webhook);
    expect(identity.claims, {'signedAt': '2026-12-08T12:00:00.000Z', 'deliveryId': 'd_1'});
  });

  test('without the header of the scheme, the credential is required', () async {
    final outcome = await authenticator().authenticate(request(body), ['whsec_1_signing_key']);
    expect(kindOf(outcome), isA<AuthenticationRequired>().having((kind) => kind.scheme, 'scheme', 'x-test-signature'));
  });

  test('a signature in a wrong form, a wrong secret or a changed body is an invalid signature', () async {
    for (final (name, req) in [
      ('wrong form', request(body, signature: 'nonsense')),
      ('wrong secret', request(body, signature: signed('whsec_other_signing_key', body))),
      ('changed body', request('$body ', signature: signed('whsec_1_signing_key', body))),
    ]) {
      final kind = kindOf(await authenticator().authenticate(req, ['whsec_1_signing_key']));
      expect(kind, isA<AuthenticationInvalid>().having((kind) => kind.reason, 'reason', 'signature'), reason: name);
    }
  });

  test('a signed time out of the tolerance, before or after, is an invalid timestamp', () async {
    for (final at in [now.subtract(const Duration(minutes: 6)), now.add(const Duration(minutes: 6))]) {
      final kind = kindOf(
        await authenticator().authenticate(request(body, signature: signed('whsec_w_signing_key', body, at: at)), [
          'whsec_w_signing_key',
        ]),
      );
      expect(kind, isA<AuthenticationInvalid>().having((kind) => kind.reason, 'reason', 'timestamp'));
    }
    final edge = now.subtract(const Duration(minutes: 5));
    expect(
      await authenticator().authenticate(request(body, signature: signed('whsec_w_signing_key', body, at: edge)), [
        'whsec_w_signing_key',
      ]),
      isA<Authenticated>(),
    );
  });

  test('with no tolerance, an old signature is correct', () async {
    final old = now.subtract(const Duration(days: 30));
    final outcome = await authenticator(tolerance: null).authenticate(
      request(body, signature: signed('whsec_w_signing_key', body, at: old)),
      ['whsec_w_signing_key'],
    );
    expect(outcome, isA<Authenticated>());
  });

  test('a secret with fewer than 16 bytes is ignored; with no secret left, the outcome is Unavailable', () async {
    for (final secrets in [
      <String>[],
      [''],
      ['short'],
    ]) {
      final req = request(body, signature: signed(secrets.firstOrNull ?? '', body));
      expect(kindOf(await authenticator().authenticate(req, secrets)), isA<Unavailable>(), reason: '$secrets');
    }
    final req = request(body, signature: signed('whsec_new_signing_key', body));
    expect(await authenticator().authenticate(req, ['', 'whsec_new_signing_key']), isA<Authenticated>());
  });

  test('each secret of the list verifies, so a secret can change with no downtime', () async {
    final req = request(body, signature: signed('whsec_old_signing_key', body));
    expect(
      await authenticator().authenticate(req, ['whsec_new_signing_key', 'whsec_old_signing_key']),
      isA<Authenticated>(),
    );
  });

  test('a body larger than the limit is PayloadTooLarge, before the signature is read', () async {
    final outcome = await authenticator(max: 8).authenticate(
      request(body, signature: signed('whsec_w_signing_key', body), stream: true),
      ['whsec_w_signing_key'],
    );
    expect(kindOf(outcome), isA<PayloadTooLarge>());
  });

  test('the engine can read the body again after the authenticator', () async {
    final req = request(body, signature: signed('whsec_w_signing_key', body), stream: true);
    expect(await authenticator().authenticate(req, ['whsec_w_signing_key']), isA<Authenticated>());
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

  group('ReplayWindow', () {
    test('refuses a copy of an accepted delivery as an invalid replay', () async {
      final auth = authenticator(replay: ReplayWindow(const Duration(minutes: 5)));
      final header = signed('whsec_w_signing_key', body);
      expect(await auth.authenticate(request(body, signature: header), ['whsec_w_signing_key']), isA<Authenticated>());
      final copy = kindOf(await auth.authenticate(request(body, signature: header), ['whsec_w_signing_key']));
      expect(copy, isA<AuthenticationInvalid>().having((kind) => kind.reason, 'reason', 'replay'));
    });

    test('accepts a delivery signed again at a new time, as a Stripe retry is', () async {
      final auth = authenticator(replay: ReplayWindow(const Duration(minutes: 5)));
      final later = now.add(const Duration(seconds: 1));
      expect(
        await auth.authenticate(request(body, signature: signed('whsec_w_signing_key', body)), ['whsec_w_signing_key']),
        isA<Authenticated>(),
      );
      final retry = request(body, signature: signed('whsec_w_signing_key', body, at: later));
      expect(await auth.authenticate(retry, ['whsec_w_signing_key']), isA<Authenticated>());
    });

    test('accepts the copy again after the window', () async {
      final clock = FixedClock(now);
      final auth = authenticator(tolerance: null, replay: ReplayWindow(const Duration(minutes: 5)), clock: clock);
      final header = signed('whsec_w_signing_key', body);
      final outcomes = <AuthOutcome>[];
      for (final at in [now, now.add(const Duration(minutes: 5))]) {
        clock.time = at;
        outcomes.add(await auth.authenticate(request(body, signature: header), ['whsec_w_signing_key']));
      }
      expect(outcomes, everyElement(isA<Authenticated>()));
    });

    test('refuses a copy at the edge of the tolerance, also if the clock of the provider is ahead', () async {
      final clock = FixedClock(now);
      final auth = authenticator(replay: ReplayWindow(const Duration(minutes: 5)), clock: clock);
      // The provider clock is 1 minute ahead. The tolerance accepts the time until 6 minutes after the arrival.
      final header = signed('whsec_w_signing_key', body, at: now.add(const Duration(minutes: 1)));
      final outcomes = <AuthOutcome>[];
      for (final at in [now, now.add(const Duration(minutes: 5)), now.add(const Duration(minutes: 6))]) {
        clock.time = at;
        outcomes.add(await auth.authenticate(request(body, signature: header), ['whsec_w_signing_key']));
      }
      expect(outcomes.first, isA<Authenticated>());
      for (final copy in outcomes.skip(1)) {
        expect(kindOf(copy), isA<AuthenticationInvalid>().having((kind) => kind.reason, 'reason', 'replay'));
      }
    });

    test('does not record a delivery with a wrong signature', () async {
      final log = InMemoryDeliveryLog();
      final auth = authenticator(replay: ReplayWindow(const Duration(minutes: 5), log: log));
      await auth.authenticate(request(body, signature: signed('wrong', body)), ['whsec_w_signing_key']);
      expect(log.size, 0);
      expect(
        await auth.authenticate(request(body, signature: signed('whsec_w_signing_key', body)), ['whsec_w_signing_key']),
        isA<Authenticated>(),
      );
      expect(log.size, 1);
    });

    test('refuses the request with the issues of a log that fails', () async {
      final auth = authenticator(replay: ReplayWindow(const Duration(minutes: 5), log: const _FailingLog()));
      final outcome = await auth.authenticate(request(body, signature: signed('whsec_w_signing_key', body)), [
        'whsec_w_signing_key',
      ]);
      expect(kindOf(outcome), isA<Unavailable>());
    });

    test('the in-memory log removes the keys that expired', () async {
      final log = InMemoryDeliveryLog();
      for (var i = 0; i < 255; i++) {
        await log.record('k$i', now: now, expiresAt: now.add(const Duration(seconds: 1)));
      }
      expect(log.size, 255);
      final later = now.add(const Duration(seconds: 2));
      expect(await log.record('new', now: later, expiresAt: later.add(const Duration(seconds: 1))), const Pass(true));
      expect(log.size, 1);
    });
  });
}

final class _FailingLog implements DeliveryLog {
  const _FailingLog();

  @override
  Future<Checked<bool>> record(String key, {required DateTime now, required DateTime expiresAt}) async =>
      Fail(Issues.single(const Unavailable()));
}
