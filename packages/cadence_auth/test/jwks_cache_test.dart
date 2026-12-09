import 'dart:async';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/test_keys.dart';

final uri = Uri.parse('https://id.example/.well-known/jwks.json');

/// A fetch that gives the next answer of [answers] at each call, and counts the calls.
final class FakeFetch {
  FakeFetch(this.answers);

  final List<Checked<JwksResponse>> answers;
  var calls = 0;
  Completer<void>? gate;

  Future<Checked<JwksResponse>> call(Uri uri) async {
    calls++;
    await gate?.future;
    return answers.length > 1 ? answers.removeAt(0) : answers.single;
  }
}

Checked<JwksResponse> document(List<TestKey> keys, {Duration? maxAge}) => Pass(
  JwksResponse({
    'keys': [for (final key in keys) key.jwk],
  }, maxAge: maxAge),
);

final Checked<JwksResponse> failed = Fail(Issues.single(const UpstreamFailed('jwks', upstreamStatus: 503)));

/// The ids of the keys, separated by commas.
String kids(Checked<JwkSet> checked) => checked.valueOrNull!.keys.map((key) => key.keyId).join(',');

void main() {
  late TestKey a;
  late TestKey b;
  late MkClock clock;

  setUpAll(() {
    a = TestKey.ed25519(kid: 'a');
    b = TestKey.ed25519(kid: 'b');
  });
  setUp(() => clock = MkClock(DateTime.utc(2026, 12, 8, 12)));

  JwksCache cacheOf(FakeFetch fetch) => JwksCache(uri, fetch: fetch.call, clock: clock);

  test('the cache fetches one time, and keeps the keys for the max-age', () async {
    final fetch = FakeFetch([
      document([a], maxAge: const Duration(minutes: 10)),
      document([b]),
    ]);
    final cache = cacheOf(fetch);
    expect(kids(await cache.keys()), 'a');
    clock.advance(const Duration(minutes: 9));
    expect((kids(await cache.keys()), fetch.calls), ('a', 1));
    clock.advance(const Duration(minutes: 2));
    expect((kids(await cache.keys()), fetch.calls), ('b', 2));
  });

  test('the max-age has a floor of 5 minutes and a ceiling of 24 hours', () async {
    final short = FakeFetch([
      document([a], maxAge: const Duration(seconds: 10)),
    ]);
    final cache = cacheOf(short);
    await cache.keys();
    clock.advance(const Duration(minutes: 4));
    await cache.keys();
    expect(short.calls, 1);
    clock.advance(const Duration(minutes: 2));
    await cache.keys();
    expect(short.calls, 2);

    final long = FakeFetch([
      document([a], maxAge: const Duration(days: 7)),
    ]);
    final other = cacheOf(long);
    await other.keys();
    clock.advance(const Duration(hours: 24, seconds: 1));
    await other.keys();
    expect(long.calls, 2);
  });

  test('two requests at the same time cause one fetch', () async {
    final fetch = FakeFetch([
      document([a]),
    ])..gate = Completer<void>();
    final cache = cacheOf(fetch);
    final both = Future.wait([cache.keys(), cache.keys(), cache.warm()]);
    fetch.gate!.complete();
    expect((await both).map(kids), ['a', 'a', 'a']);
    expect(fetch.calls, 1);
  });

  test('if a fetch fails, the cache keeps the previous keys', () async {
    final fetch = FakeFetch([
      document([a]),
      failed,
      const Pass(JwksResponse({'keys': 'none'})),
    ]);
    final cache = cacheOf(fetch);
    await cache.keys();
    clock.advance(const Duration(minutes: 6));
    expect((kids(await cache.keys()), fetch.calls), ('a', 2));
    clock.advance(const Duration(minutes: 2));
    expect((kids(await cache.keys()), fetch.calls), ('a', 3), reason: 'a document that is not correct');
  });

  test('with no keys, a failed fetch is a Fail, and the next fetch waits for the interval', () async {
    final fetch = FakeFetch([
      failed,
      document([a]),
    ]);
    final cache = cacheOf(fetch);
    expect((await cache.keys()).issuesOrNull!.single.code, 'cadence.upstream_failed');
    expect(((await cache.keys()).isFail, fetch.calls), (true, 1));
    clock.advance(const Duration(minutes: 1));
    expect(kids(await cache.keys()), 'a');
  });

  test('a refresh fetches at most one time for each interval', () async {
    final fetch = FakeFetch([
      document([a]),
    ]);
    final cache = cacheOf(fetch);
    await cache.keys();
    await Future.forEach(List.filled(5, cache), (cache) => cache.refresh());
    expect(fetch.calls, 1);
    clock.advance(const Duration(minutes: 1));
    await cache.refresh();
    expect(fetch.calls, 2);
  });

  group('verifyFrom', () {
    final now = DateTime.utc(2026, 12, 8, 12).millisecondsSinceEpoch ~/ 1000;
    final claims = {'iss': 'https://id.example', 'aud': 'shop-api', 'sub': 'stf_1', 'exp': now + 3600};
    JwtVerifier verifier() => JwtVerifier(
      const JwtRules(issuer: 'https://id.example', audience: 'shop-api'),
      clock: clock,
    );

    test('a token of a new key passes after the cache fetches the rotated keys', () async {
      final fetch = FakeFetch([
        document([a]),
        document([a, b]),
      ]);
      final cache = cacheOf(fetch);
      expect((await verifier().verifyFrom(cache, a.token(claims))).isPass, isTrue);
      clock.advance(const Duration(minutes: 1));
      expect((await verifier().verifyFrom(cache, b.token(claims))).valueOrNull?.header['kid'], 'b');
      expect(fetch.calls, 2);
    });

    test('forged kids are unknown_key, with at most one fetch for each interval', () async {
      final fetch = FakeFetch([
        document([a]),
      ]);
      final cache = cacheOf(fetch);
      await cache.keys();
      clock.advance(const Duration(minutes: 1));
      final forged = List.generate(10, (i) => a.token(claims, header: {'kid': 'forged-$i'}));
      final checked = <Checked<Object?>>[];
      await Future.forEach(forged, (token) async => checked.add(await verifier().verifyFrom(cache, token)));
      final reasons = checked.map((result) => (result.issuesOrNull!.single.kind as AuthenticationInvalid).reason);
      expect(reasons, everyElement('unknown_key'));
      expect(fetch.calls, 2);
    });

    test('with no keys, the result is the Fail of the fetch', () async {
      final checked = await verifier().verifyFrom(cacheOf(FakeFetch([failed])), a.token(claims));
      expect(checked.issuesOrNull!.single.code, 'cadence.upstream_failed');
    });
  });
}
