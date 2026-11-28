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

/// One limit: at most [limit] requests for each value of the [key] in each window.
///
/// Give exactly one window: [per] for a window of a fixed length, or [every] for a calendar window. The [name] is
/// the name of the policy in the headers and in the issues. It must be unique for each endpoint. A
/// `RateLimit.concurrent` limit has no window: it counts the requests in flight.
///
/// ```dart
/// RateLimit.perIp(10, per: Duration(minutes: 5), name: 'login-attempts')
/// ```
final class RateLimit {
  /// Counts the requests of each client address.
  const RateLimit.perIp(
    int this.limit, {
    required String this.name,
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
       exemptReason = null,
       queue = null,
       wait = null;

  /// Counts the requests of each API key id, after the authenticator verified the key.
  ///
  /// A request with a key that is not valid gets `401` before this limit, so it does not count for the owner of the
  /// key.
  const RateLimit.perApiKeyId(
    int this.limit, {
    required String this.name,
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
       exemptReason = null,
       queue = null,
       wait = null;

  /// Counts the requests of each subject. For an anonymous caller, the engine counts the client address.
  const RateLimit.perSubject(
    int this.limit, {
    required String this.name,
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
       exemptReason = null,
       queue = null,
       wait = null;

  /// Counts the requests of each tenant.
  const RateLimit.perTenant(
    int this.limit, {
    required String this.name,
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
       exemptReason = null,
       queue = null,
       wait = null;

  /// Counts the requests of each value that [read] gives. If [read] gives `null`, the limit does not count the
  /// request.
  ///
  /// The engine calls [read] before authentication. Use it to limit the attempts to log in to one account.
  const RateLimit.byRequest(
    String this.name,
    String? Function(RequestParts parts) this.read,
    int this.limit, {
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.request,
       hook = null,
       exemptReason = null,
       queue = null,
       wait = null;

  /// Counts the requests of each value that the key hook [hook] gives. The app gives the function of the hook.
  const RateLimit.byContext(
    String this.name,
    LimitHook this.hook,
    int this.limit, {
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm,
    this.kind = LimitKind.rate,
    this.onStoreFailure,
    this.sizedBy,
  }) : key = RateLimitKey.context,
       read = null,
       exemptReason = null,
       queue = null,
       wait = null;

  /// Removes the limits of the app from the endpoint. The [reason] shows in the route listing.
  ///
  /// Do not put other limits in the same list. `App.build` fails for that list.
  const RateLimit.exempt({required String reason})
    : exemptReason = reason,
      key = null,
      limit = null,
      name = null,
      per = null,
      every = null,
      cost = 1,
      algorithm = null,
      kind = LimitKind.rate,
      onStoreFailure = null,
      sizedBy = null,
      read = null,
      hook = null,
      queue = null,
      wait = null;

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
  const RateLimit.concurrent(
    int this.limit, {
    required String this.name,
    RateLimitKey by = .endpoint,
    int this.queue = 0,
    Duration this.wait = const Duration(seconds: 1),
  }) : key = by,
       per = null,
       every = null,
       cost = 1,
       algorithm = null,
       kind = LimitKind.rate,
       onStoreFailure = null,
       sizedBy = null,
       read = null,
       hook = null,
       exemptReason = null;

  /// What the limit counts, or `null` for an exemption.
  final RateLimitKey? key;

  /// The most requests in a window, or `null` for an exemption. If [sizedBy] gives `null`, the engine uses this value.
  ///
  /// For a `concurrent` limit, it is the most requests in flight.
  final int? limit;

  /// The name of the policy, or `null` for an exemption.
  final String? name;

  /// The length of the window, or `null` if the limit has a calendar window.
  final Duration? per;

  /// The calendar window, or `null` if the limit has a window of a fixed length.
  final CalendarWindow? every;

  /// The count that one request adds. The default is 1.
  final int cost;

  /// The algorithm, or `null` for the default of the [kind].
  final RateLimitAlgorithm? algorithm;

  /// Whether the limit is a rate or a quota.
  final LimitKind kind;

  /// What the engine does if the store fails, or `null` for the setting of the app.
  final RateLimitFailure? onStoreFailure;

  /// The size hook that gives the limit for each caller, for example from the plan of the tenant, or `null`.
  final LimitHook? sizedBy;

  /// The function of a `byRequest` limit, or `null`.
  final String? Function(RequestParts parts)? read;

  /// The key hook of a `byContext` limit, or `null`.
  final LimitHook? hook;

  /// The reason for an exemption, or `null` if the limit is not an exemption.
  final String? exemptReason;

  /// The most requests that wait for a slot of a `concurrent` limit, or `null` for a limit of another kind.
  final int? queue;

  /// The longest time that a request waits for a slot of a `concurrent` limit, or `null` for a limit of another
  /// kind. The `Retry-After` of a refused request has this value.
  final Duration? wait;

  /// Whether the limit counts the requests in flight, and not the requests in a window.
  bool get isConcurrent => wait != null;

  /// Whether the limit removes the limits of the app from the endpoint.
  bool get isExempt => exemptReason != null;

  /// The algorithm that the store uses: [algorithm], or the default of the [kind].
  RateLimitAlgorithm get effectiveAlgorithm => algorithm ?? (kind == .quota ? .fixedWindow : .slidingWindow);

  /// The hooks that the limit names.
  Iterable<LimitHook> get hooks => [?hook, ?sizedBy];

  /// The problems of the declaration, for example a limit of 0. The list is empty if the declaration is correct.
  List<String> problems() => [
    if (isExempt && exemptReason!.trim().isEmpty) 'an exemption needs a reason.',
    if (isConcurrent) ...[
      if (name!.trim().isEmpty) 'the limit needs a name.',
      if (limit! < 1) 'the limit of ${name ?? ''} is ${limit!}, but it must be 1 or more.',
      if (queue! < 0) 'the queue of ${name ?? ''} is ${queue!}, but it must be 0 or more.',
      if (wait! <= .zero) 'the wait of ${name ?? ''} is ${wait!}, but it must be longer than 0.',
      if (key == .request || key == .context)
        'the limit ${name ?? ''} counts by ${key!.name}. A concurrent limit counts by endpoint, ip, apiKeyId, subject '
            'or tenant.',
    ],
    if (!isExempt && !isConcurrent) ...[
      if (name!.trim().isEmpty) 'the limit needs a name.',
      if (limit! < 1) 'the limit of ${name ?? ''} is ${limit!}, but it must be 1 or more.',
      if (cost < 1) 'the cost of ${name ?? ''} is $cost, but it must be 1 or more.',
      if ((per == null) == (every == null)) 'the limit ${name ?? ''} needs exactly one window: per or every.',
      if (per case final per? when per <= .zero) 'the window of ${name ?? ''} is $per, but it must be longer than 0.',
    ],
  ];

  /// The declaration as Data, for a snapshot or a listing.
  Map<String, Object?> toData() => isExempt
      ? {'exempt': exemptReason}
      : isConcurrent
      ? _concurrentData()
      : _windowData();

  /// Gives the Data of a concurrent limit.
  Map<String, Object?> _concurrentData() => {
    'name': name,
    'key': key!.name,
    'limit': limit,
    'kind': 'concurrent',
    'queue': queue,
    'waitMs': wait!.inMilliseconds,
  };

  /// Gives the Data of a limit of requests in a window of time.
  Map<String, Object?> _windowData() => {
    'name': name,
    'key': key!.name,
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
  String toString() => switch (this) {
    _ when isExempt => 'RateLimit.exempt(${exemptReason ?? ''})',
    _ when isConcurrent => 'RateLimit.concurrent(${name ?? ''}, by: ${key!.name})',
    _ => 'RateLimit.${key!.name}(${name ?? ''})',
  };
}
