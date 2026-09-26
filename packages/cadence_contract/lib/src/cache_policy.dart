/// How a cache can keep the successful responses of an endpoint.
library;

/// Who can keep a response in a cache.
enum CacheScope {
  /// No cache rule. The engine sends `Cache-Control: no-store` to a caller that it authenticated.
  none,

  /// Each cache can keep the response, also a shared cache such as a CDN.
  public,

  /// Only the cache of one user, for example a browser, can keep the response.
  private,
}

/// How a cache can keep the successful responses of an endpoint. The default is [CachePolicy.none].
///
/// ```dart
/// Endpoint.get(…, cache: CachePolicy.public(maxAge: Duration(minutes: 5), staleWhileRevalidate: Duration(minutes: 1)));
/// Endpoint.get(…, cache: CachePolicy.private(maxAge: Duration(seconds: 30)));
/// ```
///
/// The engine gives the policy in `Cache-Control` to each `2xx` and `304` response of the endpoint. A problem does
/// not get it. `App.build` fails for [CachePolicy.public] on an endpoint that requires authentication.
final class CachePolicy {
  const CachePolicy._(this.scope, this.maxAge, this.staleWhileRevalidate);

  /// Each cache can keep the response for [maxAge]. After [maxAge], a cache can send the old response for
  /// [staleWhileRevalidate] while it gets a new one.
  const CachePolicy.public({required Duration this.maxAge, this.staleWhileRevalidate}) : scope = CacheScope.public;

  /// Only the cache of one user can keep the response, for [maxAge].
  const CachePolicy.private({required Duration this.maxAge}) : scope = CacheScope.private, staleWhileRevalidate = null;

  /// No cache rule. This is the default of an endpoint.
  static const none = CachePolicy._(CacheScope.none, null, null);

  /// Who can keep the response.
  final CacheScope scope;

  /// How long a cache can keep the response, or `null` for [none].
  final Duration? maxAge;

  /// How long a cache can send an old response while it gets a new one, or `null`.
  final Duration? staleWhileRevalidate;

  /// The value of `Cache-Control`, for example `public, max-age=300, stale-while-revalidate=60`, or `null` for
  /// [none].
  String? get headerValue => switch (scope) {
    CacheScope.none => null,
    CacheScope.public || CacheScope.private => [
      scope.name,
      'max-age=${maxAge!.inSeconds}',
      if (staleWhileRevalidate case final stale?) 'stale-while-revalidate=${stale.inSeconds}',
    ].join(', '),
  };

  @override
  bool operator ==(Object other) =>
      other is CachePolicy &&
      other.scope == scope &&
      other.maxAge == maxAge &&
      other.staleWhileRevalidate == staleWhileRevalidate;

  @override
  int get hashCode => Object.hash(scope, maxAge, staleWhileRevalidate);

  @override
  String toString() => headerValue == null ? 'CachePolicy.none' : 'CachePolicy($headerValue)';
}
