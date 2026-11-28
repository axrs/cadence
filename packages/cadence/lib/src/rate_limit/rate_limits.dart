/// The rate limits of an app, and their startup checks.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../app/startup_issues.dart';
import '../handler/request_context.dart';
import '../http/raw_request.dart';
import '../route/route.dart';
import '../support/clock.dart';
import 'rate_limit_store.dart';

/// The function of a `LimitHook` that the app gives.
sealed class RateLimitHook {
  const RateLimitHook();

  /// A key hook for `RateLimit.byContext`. If [read] gives `null`, the limit does not count the request.
  const factory RateLimitHook.key(String? Function(RequestContext ctx) read) = KeyHook;

  /// A size hook for `RateLimit(sizedBy:)`. If [read] gives `null`, the engine uses the limit of the declaration.
  const factory RateLimitHook.size(int? Function(RequestContext ctx) read) = SizeHook;
}

/// A hook that gives the key of a request.
final class KeyHook extends RateLimitHook {
  /// Makes the hook with [read].
  const KeyHook(this.read);

  /// Reads the key from the context of the request.
  final String? Function(RequestContext ctx) read;
}

/// A hook that gives the size of a limit for a caller.
final class SizeHook extends RateLimitHook {
  /// Makes the hook with [read].
  const SizeHook(this.read);

  /// Reads the size from the context of the request.
  final int? Function(RequestContext ctx) read;
}

/// The rate limits of the whole app: the default limits of each endpoint, the hooks, and the failure setting.
///
/// The engine adds the limits of an endpoint to the [defaults]. If an endpoint has `RateLimit.exempt`, the
/// [defaults] do not apply to it. If an endpoint does not authenticate the caller, a default limit that needs the
/// identity does not apply to it.
///
/// ```dart
/// App.build(
///   rateLimits: RateLimits(
///     defaults: [RateLimit.perIp(300, per: Duration(minutes: 1), name: 'per-ip')],
///     hooks: {'plan-calls': RateLimitHook.size((ctx) => ctx.userAs<StaffUser>().plan.calls)},
///   ),
/// );
/// ```
final class RateLimits {
  /// Makes the limits of the app.
  ///
  /// If you do not give a [store], `App.build` uses an `InMemoryRateLimitStore`. The [clock] gives the time of each
  /// count; give a `MkClock` in tests. The [apiKeyIdOf] function reads the id of the API key from a request. A
  /// `RateLimit.perApiKeyId` needs it. The engine calls it only after an API key authenticated the caller.
  const RateLimits({
    this.defaults = const [],
    this.hooks = const {},
    this.onStoreFailure = RateLimitFailure.allow,
    this.store,
    this.clock = const Clock.system(),
    this.apiKeyIdOf,
  }) : offReason = null;

  /// Stops all limits, also the limits of each endpoint. Give the [reason], for example `'a test'`.
  const RateLimits.none({required String reason})
    : offReason = reason,
      defaults = const [],
      hooks = const {},
      onStoreFailure = RateLimitFailure.allow,
      store = null,
      clock = const Clock.system(),
      apiKeyIdOf = null;

  /// The limits of each endpoint, before the limits of the endpoint.
  final List<RateLimit> defaults;

  /// The functions of the hooks, by the name of the hook.
  final Map<String, RateLimitHook> hooks;

  /// What the engine does if the store fails. A limit can replace it with `RateLimit(onStoreFailure:)`.
  final RateLimitFailure onStoreFailure;

  /// The store that counts the requests, or `null` for an `InMemoryRateLimitStore`.
  final RateLimitStore? store;

  /// The clock that gives the time of each count.
  final Clock clock;

  /// Reads the id of the API key from a request, or gives `null` if the request has no key.
  final String? Function(RawRequest request)? apiKeyIdOf;

  /// The reason that the limits are off, or `null` if the limits are on.
  final String? offReason;

  /// Whether the limits are off.
  bool get isOff => offReason != null;

  /// The limits that apply to [endpoint]: the [defaults] and the limits of the endpoint.
  List<RateLimit> of(Endpoint<Object?> endpoint) {
    if (isOff || endpoint.rateLimits.any((limit) => limit.isExempt)) return const [];
    final anonymous = endpoint.authentication == .none;
    return [
      for (final limit in defaults)
        if (!(anonymous && limit.key!.afterAuthentication)) limit,
      ...endpoint.rateLimits,
    ];
  }
}

/// The kind of an issue for a declaration with a wrong value, for example a limit of 0.
const _invalid = Inconsistent(['rateLimits'], 'invalid_rate_limit');

/// Gives an issue for each problem of the limits of the app and of the [routes].
List<Issue> checkRateLimits(RateLimits limits, List<Route<Object?, Object?>> routes) => collectStartupIssues((startup) {
  if (limits.isOff) return;
  for (final limit in limits.defaults) {
    if (limit.isExempt) {
      startup.setting(
        'rateLimits',
        const Inconsistent(['defaults'], 'exempt_in_defaults'),
        'RateLimit.exempt is for an endpoint. Remove it from the defaults.',
      );
      continue;
    }
    for (final problem in limit.problems()) {
      startup.setting('rateLimits', _invalid, problem);
    }
    _checkHooks(limit, limits.hooks, (kind, reason) => startup.setting('rateLimits', kind, reason));
  }
  final all = [...limits.defaults, for (final route in routes) ...route.endpoint.rateLimits];
  final keyed = all.where((limit) => limit.key == .apiKeyId);
  if (keyed.isNotEmpty && limits.apiKeyIdOf == null) {
    startup.setting(
      'rateLimits',
      const Required(),
      'the limit ${keyed.first.name ?? 'with no name'} counts by API key id, but the app cannot read the id. Give '
          'RateLimits(apiKeyIdOf:).',
    );
  }
  _checkNames(limits.defaults, (kind, reason) => startup.setting('rateLimits', kind, reason));
  for (final route in routes) {
    final endpoint = route.endpoint;
    void add(IssueKind kind, String reason) => startup.route(endpoint.name, kind, reason);
    final own = endpoint.rateLimits;
    if (own.any((limit) => limit.isExempt) && own.length > 1) {
      add(
        const Inconsistent(['rateLimits'], 'exempt_with_limits'),
        'RateLimit.exempt removes the limits of the endpoint. Do not put other limits with it.',
      );
    }
    for (final limit in own) {
      for (final problem in limit.problems()) {
        add(_invalid, problem);
      }
      if (limit.isExempt) continue;
      _checkHooks(limit, limits.hooks, add);
      if (limit.key!.afterAuthentication && endpoint.authentication == .none) {
        add(
          const Inconsistent(['authentication', 'rateLimits'], 'rate_limit_needs_identity'),
          'the limit ${limit.name ?? 'with no name'} counts by ${limit.key!.name}, which needs an identity, but the endpoint does '
          'not authenticate the caller.',
        );
      }
    }
    _checkNames(limits.of(endpoint), add);
  }
});

/// Adds an issue for each hook of [limit] that has no function, or a function of the wrong kind.
void _checkHooks(RateLimit limit, Map<String, RateLimitHook> hooks, void Function(IssueKind, String) add) {
  void check(LimitHook? hook, {required bool key}) {
    if (hook == null) return;
    final kind = key ? 'key' : 'size';
    switch (hooks[hook.name]) {
      case null:
        add(
          const Required(),
          'the limit ${limit.name ?? 'with no name'} uses the $kind hook ${hook.name}, but the app has no function for it. Give it in '
          'RateLimits(hooks:).',
        );
      case KeyHook() when !key:
      case SizeHook() when key:
        add(
          const Inconsistent(['rateLimits', 'hooks'], 'wrong_hook_kind'),
          'the limit ${limit.name ?? 'with no name'} uses ${hook.name} as a $kind hook. Give RateLimitHook.$kind for it.',
        );
      case KeyHook() || SizeHook():
    }
  }

  check(limit.hook, key: true);
  check(limit.sizedBy, key: false);
}

/// Adds an issue for each limit in [limits] with the name of an earlier limit.
void _checkNames(List<RateLimit> limits, void Function(IssueKind, String) add) {
  final seen = <String, int>{};
  for (final (index, limit) in limits.indexed) {
    final name = limit.name;
    if (name == null) continue;
    if (seen[name] case final first?) {
      add(DuplicateItem(first, by: 'name'), 'two limits have the name $name. The name of a policy must be unique.');
    } else {
      seen[name] = index;
    }
  }
}
