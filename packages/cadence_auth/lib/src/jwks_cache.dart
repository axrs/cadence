/// A cache of the JWK set of an issuer. It fetches the keys, keeps them and refreshes them.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'jwk.dart';

/// The response of a fetch of a JWK set.
final class JwksResponse {
  /// Makes the response with the decoded JSON [document].
  const JwksResponse(this.document, {this.maxAge});

  /// The decoded JSON body.
  final Object? document;

  /// The `max-age` of the `Cache-Control` header, or `null` if the response has no `max-age`.
  final Duration? maxAge;
}

/// Fetches the JWK set at [uri]. This function must not throw.
typedef JwksFetch = Future<Checked<JwksResponse>> Function(Uri uri);

/// The times of a [JwksCache].
final class JwksPolicy {
  /// Makes the policy.
  const JwksPolicy({
    this.minAge = const Duration(minutes: 5),
    this.maxAge = const Duration(hours: 24),
    this.fetchInterval = const Duration(minutes: 1),
  });

  /// The shortest time that the cache keeps the keys. It applies when the `max-age` is shorter or is not given.
  final Duration minAge;

  /// The longest time that the cache keeps the keys before it fetches them again.
  final Duration maxAge;

  /// The shortest time between two fetches.
  ///
  /// A token with an unknown `kid` causes a fetch. This interval prevents a fetch for each forged `kid`.
  final Duration fetchInterval;
}

/// Keeps the JWK set of one issuer for the life of the process.
///
/// Make one cache for each issuer, and keep it in the root of the app. The cache obeys these rules:
///
/// - It fetches the keys one time, and keeps them for the `max-age` of the response, in the limits of [policy].
/// - It fetches the keys again for an unknown key, but not more frequently than `JwksPolicy.fetchInterval`.
/// - If a fetch fails, it keeps the previous keys.
/// - If two requests need the keys at the same time, it fetches them one time only.
final class JwksCache {
  /// Makes the cache of the JWK set at [uri]. The [fetch] function gets the document.
  JwksCache(this.uri, {required this.fetch, this.policy = const JwksPolicy(), this.clock = const Clock.system()});

  /// The location of the JWK set, for example the `jwks_uri` of an OIDC issuer.
  final Uri uri;

  /// The function that gets the document.
  final JwksFetch fetch;

  /// The times of the cache.
  final JwksPolicy policy;

  /// The source of the current time.
  final Clock clock;

  JwkSet? _keys;
  DateTime? _expiresAt;
  DateTime? _lastFetch;
  Issues? _lastFailure;
  Future<Checked<JwkSet>>? _pending;

  /// Gives the keys. If the cache has no keys, or the keys are too old, the cache fetches them.
  ///
  /// If the fetch fails, the result is the previous keys. If there are no previous keys, the result is the `Fail` of
  /// the fetch. This method does not throw.
  Future<Checked<JwkSet>> keys() async {
    final keys = _keys;
    if (keys != null && clock.now().isBefore(_expiresAt!)) return Pass(keys);
    return _fetch();
  }

  /// Fetches the keys again, because a token has a key that the cache does not know.
  ///
  /// If the last fetch is more recent than `JwksPolicy.fetchInterval`, the cache does not fetch, and gives the keys
  /// that it has. This method does not throw.
  ///
  /// If the fetch fails and the cache has no keys, gives a `Fail`.
  Future<Checked<JwkSet>> refresh() => _fetch();

  /// Fetches the keys before the first request, for example during the start of a Lambda function.
  ///
  /// If the fetch fails and the cache has no keys, gives a `Fail`. Thus the start can report a wrong JWKS URL.
  Future<Checked<JwkSet>> warm() => keys();

  Future<Checked<JwkSet>> _fetch() {
    final pending = _pending;
    if (pending != null) return pending;
    final last = _lastFetch;
    if (last != null && clock.now().isBefore(last.add(policy.fetchInterval))) return Future.value(_current());
    final started = _pending = _load();
    return started.whenComplete(() => _pending = null);
  }

  Future<Checked<JwkSet>> _load() async {
    final now = clock.now();
    _lastFetch = now;
    final fetched = await fetch(uri);
    final parsed = fetched.andThen(
      (response) => JwkSet.parse(response.document).map((keys) => (keys: keys, maxAge: response.maxAge)),
    );
    switch (parsed) {
      case Pass(value: (:final keys, :final maxAge)):
        _keys = keys;
        _expiresAt = now.add(_clamp(maxAge ?? .zero));
        _lastFailure = null;
      case Fail(:final issues):
        _lastFailure = issues;
    }
    return _current();
  }

  Checked<JwkSet> _current() {
    final keys = _keys;
    if (keys != null) return Pass(keys);
    return Fail(_lastFailure ?? Issues.single(const UpstreamFailed('jwks')));
  }

  Duration _clamp(Duration age) => age < policy.minAge
      ? policy.minAge
      : age > policy.maxAge
      ? policy.maxAge
      : age;
}
