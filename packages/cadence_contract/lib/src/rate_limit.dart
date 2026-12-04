/// The rate limits and the quotas that an endpoint or an app declares.
library;

import 'request/request_contract.dart';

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
/// A window limit allows at most [limit] requests for each value of the [key] in each window. Give exactly one
/// window: [per] for a window of a fixed length, or [every] for a calendar window. The [name] is the name of the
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

  /// What the limit counts, or `null` for an exemption.
  RateLimitKey? get key => null;

  /// The most requests in a window, or `null` for an exemption. If [sizedBy] gives `null`, the engine uses this value.
  ///
  /// For a `concurrent` limit, it is the most requests in flight.
  int? get limit => null;

  /// The name of the policy, or `null` for an exemption.
  String? get name => null;

  /// The length of the window, or `null` if the limit has a calendar window or no window.
  Duration? get per => null;

  /// The calendar window, or `null` if the limit has a window of a fixed length or no window.
  CalendarWindow? get every => null;

  /// The count that one request adds. The default is 1.
  int get cost => 1;

  /// The algorithm, or `null` for the default of the [kind].
  RateLimitAlgorithm? get algorithm => null;

  /// Whether the limit is a rate or a quota.
  LimitKind get kind => LimitKind.rate;

  /// What the engine does if the store fails, or `null` for the setting of the app.
  RateLimitFailure? get onStoreFailure => null;

  /// The size hook that gives the limit for each caller, for example from the plan of the tenant, or `null`.
  LimitHook? get sizedBy => null;

  /// The function of a `byRequest` limit, or `null`.
  String? Function(RequestParts parts)? get read => null;

  /// The key hook of a `byContext` limit, or `null`.
  LimitHook? get hook => null;

  /// The reason for an exemption, or `null` if the limit is not an exemption.
  String? get exemptReason => null;

  /// The most requests that wait for a slot of a `concurrent` limit, or `null` for a limit of another kind.
  int? get queue => null;

  /// The longest time that a request waits for a slot of a `concurrent` limit, or `null` for a limit of another
  /// kind. The `Retry-After` of a refused request has this value.
  Duration? get wait => null;

  /// Whether the limit counts the requests in flight, and not the requests in a window.
  bool get isConcurrent => this is ConcurrentLimit;

  /// Whether the limit removes the limits of the app from the endpoint.
  bool get isExempt => this is ExemptLimit;

  /// The algorithm that the store uses: [algorithm], or the default of the [kind].
  RateLimitAlgorithm get effectiveAlgorithm => algorithm ?? (kind == .quota ? .fixedWindow : .slidingWindow);

  /// The hooks that the limit names.
  Iterable<LimitHook> get hooks => [?hook, ?sizedBy];

  /// The problems of the declaration, for example a limit of 0. The list is empty if the declaration is correct.
  List<String> problems();

  /// The limit as Data, for the route listing and the contract snapshot.
  Map<String, Object?> toData();
}

/// A limit with a window: at most [limit] requests for each value of the [key] in each window.
final class WindowLimit extends RateLimit {
  /// Counts the requests of each client address. See `RateLimit.perIp`.
  const WindowLimit.perIp(
    this.limit, {
    required this.name,
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.ip,
       read = null,
       hook = null,
       super._();

  /// Counts the requests of each API key id. See `RateLimit.perApiKeyId`.
  const WindowLimit.perApiKeyId(
    this.limit, {
    required this.name,
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.apiKeyId,
       read = null,
       hook = null,
       super._();

  /// Counts the requests of each subject. See `RateLimit.perSubject`.
  const WindowLimit.perSubject(
    this.limit, {
    required this.name,
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.subject,
       read = null,
       hook = null,
       super._();

  /// Counts the requests of each tenant. See `RateLimit.perTenant`.
  const WindowLimit.perTenant(
    this.limit, {
    required this.name,
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.tenant,
       read = null,
       hook = null,
       super._();

  /// Counts the requests of each value that [read] gives. See `RateLimit.byRequest`.
  const WindowLimit.byRequest(
    this.name,
    String? Function(RequestParts parts) this.read,
    this.limit, {
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.request,
       hook = null,
       super._();

  /// Counts the requests of each value that the key hook [hook] gives. See `RateLimit.byContext`.
  const WindowLimit.byContext(
    this.name,
    LimitHook this.hook,
    this.limit, {
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.context,
       read = null,
       super._();

  @override
  final RateLimitKey key;

  @override
  final int limit;

  @override
  final String name;

  @override
  final Duration? per;

  @override
  final CalendarWindow? every;

  @override
  final int cost;

  @override
  final RateLimitAlgorithm? algorithm;

  @override
  final LimitKind kind;

  @override
  final RateLimitFailure? onStoreFailure;

  @override
  final LimitHook? sizedBy;

  @override
  final String? Function(RequestParts parts)? read;

  @override
  final LimitHook? hook;

  @override
  List<String> problems() => [
    if (name.trim().isEmpty) 'the limit needs a name.',
    if (limit < 1) 'the limit of $name is $limit, but it must be 1 or more.',
    if (cost < 1) 'the cost of $name is $cost, but it must be 1 or more.',
    if ((per == null) == (every == null)) 'the limit $name needs exactly one window: per or every.',
    if (per case final per? when per <= .zero) 'the window of $name is $per, but it must be longer than 0.',
  ];

  @override
  Map<String, Object?> toData() => {
    'name': name,
    'key': key.name,
    'hook': ?hook?.name,
    'limit': limit,
    'per': ?per?.inSeconds,
    'every': ?every?.name,
    if (cost != 1) 'cost': cost,
    'algorithm': effectiveAlgorithm.name,
    'kind': kind.name,
    'sizedBy': ?sizedBy?.name,
    'onStoreFailure': ?onStoreFailure?.name,
  };

  @override
  String toString() => 'RateLimit.${key.name}($name)';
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

  @override
  final RateLimitKey key;

  @override
  final int limit;

  @override
  final String name;

  @override
  final int queue;

  @override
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
  String get exemptReason => reason;

  @override
  List<String> problems() => [if (reason.trim().isEmpty) 'an exemption needs a reason.'];

  @override
  Map<String, Object?> toData() => {'exempt': reason};

  @override
  String toString() => 'RateLimit.exempt($reason)';
}
