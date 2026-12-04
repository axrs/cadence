/// The rate limits of an `MkApp`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'mk_app.dart';

/// The rate limits of an `MkApp`, in an `InMemoryRateLimitStore` that uses the clock of the app.
///
/// Move the clock of the app forward to end a window, with no wait. Call [reset] between tests that share an app.
///
/// ```dart
/// final app = MkApp(routes: routes, dependencies: deps, rateLimits: MkRateLimits(defaults: [perIp]));
/// app.clock.advance(const Duration(minutes: 1));
/// ```
final class MkRateLimits {
  /// Makes the limits. Each parameter has the same meaning as in `RateLimits`.
  ///
  /// The default [store] is a new `InMemoryRateLimitStore`. Give a store to test the failure of a store.
  MkRateLimits({
    this.defaults = const [],
    this.hooks = const {},
    this.onStoreFailure = RateLimitFailure.allow,
    this.apiKeyIdOf,
    RateLimitStore? store,
  }) : store = store ?? InMemoryRateLimitStore(),
       offReason = null;

  /// Stops all limits, for tests that are not about the limits. Give the [reason].
  MkRateLimits.none({required String reason})
    : offReason = reason,
      defaults = const [],
      hooks = const {},
      onStoreFailure = RateLimitFailure.allow,
      apiKeyIdOf = null,
      store = InMemoryRateLimitStore();

  /// The limits of each endpoint.
  final List<RateLimit> defaults;

  /// The functions of the hooks.
  final Map<String, RateLimitHook> hooks;

  /// What the engine does if the store fails.
  final RateLimitFailure onStoreFailure;

  /// Reads the id of the API key from a request.
  final String? Function(RawRequest request)? apiKeyIdOf;

  /// The store that counts the requests.
  final RateLimitStore store;

  /// The reason that the limits are off, or `null`.
  final String? offReason;

  /// The `RateLimits` of the app, with the [clock] of the app.
  RateLimits withClock(Clock clock) => switch (offReason) {
    final reason? => .none(reason: reason),
    null => .new(
      defaults: defaults,
      hooks: hooks,
      onStoreFailure: onStoreFailure,
      store: store,
      clock: clock,
      apiKeyIdOf: apiKeyIdOf,
    ),
  };

  /// Removes all counts. If the [store] is not an `InMemoryRateLimitStore`, this method does nothing.
  void reset() {
    if (store case final InMemoryRateLimitStore memory) memory.reset();
  }
}

/// Fails the test if a response of [app] breaks a rule of the rate-limit headers.
///
/// The function checks each response that the app sent, for an endpoint with limits:
///
/// - A response whose request the engine counted has `RateLimit-Policy` and `RateLimit`.
/// - A `429` has `Retry-After`.
///
/// The engine counts a request at `isRateLimited`, after the checks that come first. For example, a `401` on an
/// endpoint with a limit for each subject has no count, and thus no headers. The `503` of a failed store also has no
/// count.
///
/// A `concurrent` limit has no window, and thus no header. An endpoint with only `concurrent` limits does not count
/// as an endpoint with limits here.
///
/// If the app sent no response for an endpoint with limits, the test fails, because nothing was checked.
void expectRateLimitHeaders<D>(MkApp<D> app) {
  final sent = app.sent.where(
    (response) => switch (response.trace.endpoint) {
      final name? =>
        app.app.rateLimits
            .of(app.app.routes.firstWhere((route) => route.endpoint.name == name).endpoint)
            .any((limit) => limit is! ConcurrentLimit),
      null => false,
    },
  );
  if (sent.isEmpty) fail('expectRateLimitHeaders: the app sent no response for an endpoint with rate limits.');
  final problems = rateLimitHeaderProblems(sent);
  if (problems.isNotEmpty) {
    fail('expectRateLimitHeaders found ${problems.length} problem(s):\n${problems.map((p) => '  - $p').join('\n')}');
  }
}

/// Gives each break of a rule of the rate-limit headers in the [results], or an empty list.
///
/// Each result must be for an endpoint with limits. If the engine counted the request, or if the status is `429`,
/// the result must have `RateLimit-Policy` and `RateLimit`. A `429` must also have `Retry-After`.
List<String> rateLimitHeaderProblems(Iterable<Handled> results) => [
  for (final response in results) ...[
    if (response.response.status == 429 || _counted(response.trace))
      for (final name in ['ratelimit-policy', 'ratelimit'])
        if (response.response.headers.first(name) == null) '${_label(response)} has no $name header',
    if (response.response.status == 429 && response.response.headers.first('retry-after') == null)
      '${_label(response)} is a 429 with no retry-after header',
  ],
];

/// `true` if the [trace] shows that the engine counted the request against a limit.
bool _counted(DecisionTrace trace) => trace.steps.any(
  (step) => step is NodeVisited && step.node == .isRateLimited && (step.answer == .yes || step.answer == .no),
);

String _label(Handled handled) =>
    'the response of ${handled.trace.endpoint ?? 'no endpoint'} (${handled.response.status})';
