/// The rate limits and the quotas that an endpoint or an app declares.
library;

import 'request/request_parts.dart';

part 'window_limit.dart';

/// What a limit counts: the caller, the tenant or a value of the request.
enum RateLimitKey {
  /// The address of the client, from `RequestMeta.clientIp`.
  ip(afterAuthentication: false),

  /// The id of the API key, after the authenticator verified the key.
  apiKeyId(afterAuthentication: true),

  /// A value that a function reads from the `RequestParts`.
  request(afterAuthentication: false),

  /// The subject of the identity.
  subject(afterAuthentication: true),

  /// The tenant of the identity.
  tenant(afterAuthentication: true),

  /// A value that a named hook of the app reads from the `RequestContext`.
  context(afterAuthentication: true),

  /// The endpoint. Each endpoint has its own count. Only `RateLimit.concurrent` uses this key.
  endpoint(afterAuthentication: false);

  const RateLimitKey({required this.afterAuthentication});

  /// Whether the key needs the identity. If true, the engine counts the request after authentication.
  final bool afterAuthentication;
}

/// How the store counts the requests in a window.
enum RateLimitAlgorithm {
  /// A weighted average of the current window and the previous window. It is the default for a rate.
  slidingWindow,

  /// A bucket of tokens that fills at a constant rate. It lets a short burst through.
  tokenBucket,

  /// A counter that starts again at the start of each window. It is the default for a quota.
  fixedWindow,
}

/// Whether a limit is a rate or a quota.
enum LimitKind {
  /// A limit with a short window. The issue is `cadence.rate_limited`, and the client can try again.
  rate,

  /// A limit that a plan includes, with a long window. The issue is `cadence.quota_exceeded`.
  quota,
}

/// What the engine does if the store of the limits fails.
enum RateLimitFailure {
  /// Let the request continue. The engine writes a warning to the log.
  allow,

  /// Refuse the request with a 503 and `Retry-After`.
  deny,

  /// Count the request in the memory of this instance.
  local,
}

/// A window that starts at the start of a calendar unit, in UTC.
enum CalendarWindow {
  /// From midnight to midnight, in UTC.
  day,

  /// From the first day of a month to the first day of the next month, in UTC.
  month,
}

/// The name of a function that the app gives in `RateLimits(hooks:)`.
///
/// The contract cannot use the types of the engine, for example `RequestContext`. Thus a limit that needs them
/// names a hook, and the app gives the function. `App.build` fails for a hook that has no function.
final class LimitHook {
  /// Makes the hook [name].
  const LimitHook(this.name);

  /// The name of the hook.
  final String name;

  @override
  bool operator ==(Object other) => other is LimitHook && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'LimitHook($name)';
}

/// One limit of an endpoint: a [WindowLimit], a [ConcurrentLimit] or an [ExemptLimit].
///
/// A window limit allows at most `limit` requests for each value of the `key` in each window. Give exactly one
/// window: `per` for a window of a fixed length, or `every` for a calendar window. The `name` is the name of the
/// policy in the headers and in the issues. It must be unique for each endpoint. A `RateLimit.concurrent` limit has
/// no window: it counts the requests in flight.
///
/// ```dart
/// RateLimit.perIp(10, per: Duration(minutes: 5), name: 'login-attempts')
/// ```
sealed class RateLimit {
  const RateLimit._();

  /// Counts the requests of each client address.
  const factory RateLimit.perIp(
    int limit, {
    required String name,
    Duration? per,
    CalendarWindow? every,
    int cost,
    RateLimitAlgorithm? algorithm,
    LimitKind kind,
    RateLimitFailure? onStoreFailure,
    LimitHook? sizedBy,
  }) = WindowLimit.perIp;

  /// Counts the requests of each API key id, after the authenticator verified the key.
  ///
  /// A request with a key that is not valid gets `401` before this limit, so it does not count for the owner of the
  /// key.
  const factory RateLimit.perApiKeyId(
    int limit, {
    required String name,
    Duration? per,
    CalendarWindow? every,
    int cost,
    RateLimitAlgorithm? algorithm,
    LimitKind kind,
    RateLimitFailure? onStoreFailure,
    LimitHook? sizedBy,
  }) = WindowLimit.perApiKeyId;

  /// Counts the requests of each subject. For an anonymous caller, the engine counts the client address.
  const factory RateLimit.perSubject(
    int limit, {
    required String name,
    Duration? per,
    CalendarWindow? every,
    int cost,
    RateLimitAlgorithm? algorithm,
    LimitKind kind,
    RateLimitFailure? onStoreFailure,
    LimitHook? sizedBy,
  }) = WindowLimit.perSubject;

  /// Counts the requests of each tenant.
  const factory RateLimit.perTenant(
    int limit, {
    required String name,
    Duration? per,
    CalendarWindow? every,
    int cost,
    RateLimitAlgorithm? algorithm,
    LimitKind kind,
    RateLimitFailure? onStoreFailure,
    LimitHook? sizedBy,
  }) = WindowLimit.perTenant;

  /// Counts the requests of each value that [read] gives. If [read] gives `null`, the limit does not count the
  /// request.
  ///
  /// The engine calls [read] before authentication. Use it to limit the attempts to log in to one account.
  const factory RateLimit.byRequest(
    String name,
    String? Function(RequestParts parts) read,
    int limit, {
    Duration? per,
    CalendarWindow? every,
    int cost,
    RateLimitAlgorithm? algorithm,
    LimitKind kind,
    RateLimitFailure? onStoreFailure,
    LimitHook? sizedBy,
  }) = WindowLimit.byRequest;

  /// Counts the requests of each value that the key hook [hook] gives. The app gives the function of the hook.
  const factory RateLimit.byContext(
    String name,
    LimitHook hook,
    int limit, {
    Duration? per,
    CalendarWindow? every,
    int cost,
    RateLimitAlgorithm? algorithm,
    LimitKind kind,
    RateLimitFailure? onStoreFailure,
    LimitHook? sizedBy,
  }) = WindowLimit.byContext;

  /// Removes the limits of the app from the endpoint. The [reason] shows in the route listing.
  ///
  /// Do not put other limits in the same list. `App.build` fails for that list.
  const factory RateLimit.exempt({required String reason}) = ExemptLimit;

  /// Limits the requests in flight: at most [limit] requests at the same time for each value of the key [by].
  ///
  /// The key [by] is `RateLimitKey.endpoint`, `ip`, `apiKeyId`, `subject` or `tenant`. Up to [queue] requests wait
  /// in a queue, each for a maximum of [wait]. The engine refuses each other request:
  ///
  /// - For `RateLimitKey.endpoint`, the answer is `503` with `Unavailable`. The service is full, not the caller.
  /// - For a key of the caller, the answer is `429` with `RateLimited`. The caller sends too much at the same time.
  ///
  /// Both answers have `Retry-After` with the [wait]. The engine counts in the memory of each process, not in the
  /// store. The slot is free when the response ends.
  ///
  /// ```dart
  /// RateLimit.concurrent(4, name: 'exports', queue: 8, wait: Duration(seconds: 2))
  /// ```
  const factory RateLimit.concurrent(int limit, {required String name, RateLimitKey by, int queue, Duration wait}) =
      ConcurrentLimit;

  /// The problems of the declaration, for example a limit of 0. The list is empty if the declaration is correct.
  List<String> problems();

  /// The limit as Data, for the route listing and the contract snapshot.
  Map<String, Object?> toData();
}

/// A limit of the requests in flight. See `RateLimit.concurrent`.
final class ConcurrentLimit extends RateLimit {
  /// Limits the requests in flight: at most [limit] requests at the same time for each value of the key [by].
  const ConcurrentLimit(
    this.limit, {
    required this.name,
    RateLimitKey by = .endpoint,
    this.queue = 0,
    this.wait = const Duration(seconds: 1),
  }) : key = by,
       super._();

  /// What the limit counts: the endpoint, or a key of the caller.
  final RateLimitKey key;

  /// The most requests in flight at the same time.
  final int limit;

  /// The name of the policy, for the headers and the issues.
  final String name;

  /// The most requests that wait for a slot.
  final int queue;

  /// The longest time that a request waits for a slot. The `Retry-After` of a refused request is this time.
  final Duration wait;

  @override
  List<String> problems() => [
    if (name.trim().isEmpty) 'the limit needs a name.',
    if (limit < 1) 'the limit of $name is $limit, but it must be 1 or more.',
    if (queue < 0) 'the queue of $name is $queue, but it must be 0 or more.',
    if (wait <= .zero) 'the wait of $name is $wait, but it must be longer than 0.',
    if (key == .request || key == .context)
      'the limit $name counts by ${key.name}. A concurrent limit counts by endpoint, ip, apiKeyId, subject or tenant.',
  ];

  @override
  Map<String, Object?> toData() => {
    'name': name,
    'key': key.name,
    'limit': limit,
    'kind': 'concurrent',
    'queue': queue,
    'waitMs': wait.inMilliseconds,
  };

  @override
  String toString() => 'RateLimit.concurrent($name, by: ${key.name})';
}

/// A limit that removes the limits of the app from the endpoint. See `RateLimit.exempt`.
final class ExemptLimit extends RateLimit {
  /// Removes the limits of the app from the endpoint, for the [reason].
  const ExemptLimit({required this.reason}) : super._();

  /// Why the endpoint has no limits. The route listing shows it.
  final String reason;

  @override
  List<String> problems() => [if (reason.trim().isEmpty) 'an exemption needs a reason.'];

  @override
  Map<String, Object?> toData() => {'exempt': reason};

  @override
  String toString() => 'RateLimit.exempt($reason)';
}
