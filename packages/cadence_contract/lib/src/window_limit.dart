part of 'rate_limit.dart';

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

  /// What the limit counts.
  final RateLimitKey key;

  /// The most requests in a window. If [sizedBy] gives `null`, the engine uses this value.
  final int limit;

  /// The name of the policy, for the headers and the issues.
  final String name;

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

  /// The algorithm that the store uses: [algorithm], or the default of the [kind].
  RateLimitAlgorithm get effectiveAlgorithm => algorithm ?? (kind == .quota ? .fixedWindow : .slidingWindow);

  /// The hooks that the limit names.
  Iterable<LimitHook> get hooks => [?hook, ?sizedBy];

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
