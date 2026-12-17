part of 'app.dart';

/// The rate-limit headers of one request: the states of the policies, and the wait of a refused request.
///
/// The headers follow the IETF draft of the `RateLimit` header fields:
///
/// - `RateLimit-Policy` lists each policy that the engine checked, with its quota `q` and its window `w` in seconds.
/// - `RateLimit` gives the policy with the fewest requests left, with the remaining count `r` and the seconds `t`
///   until it resets. For a refused request, it gives the policy that refused it, with `r=0`.
/// - `Retry-After` is on a `429` and on the `503` of a store that failed with `RateLimitFailure.deny`.
///
/// The value does not change. Each step of the rate limits puts a new value in `App._rates`.
final class _RateHeaders {
  const _RateHeaders({this.states = const [], this.refused, this.retryAfter});

  /// The states of the policies that the engine checked.
  final List<PolicyState> states;

  /// The policy that refused the request, with its wait, or `null`.
  final (String, Duration)? refused;

  /// The wait of a refused request, or `null`.
  final Duration? retryAfter;

  /// Gives these headers with the [more] states.
  _RateHeaders withStates(Iterable<PolicyState> more) =>
      _RateHeaders(states: [...states, ...more], refused: refused, retryAfter: retryAfter);

  /// Gives these headers for a request that the [policy] refused, with the [wait].
  _RateHeaders refusedBy(String policy, Duration wait) =>
      _RateHeaders(states: states, refused: (policy, wait), retryAfter: wait);

  /// Gives these headers for a request that can try again after the [wait].
  _RateHeaders waitFor(Duration wait) => _RateHeaders(states: states, refused: refused, retryAfter: wait);

  Handled apply(Handled handled) {
    final result = states.isEmpty ? handled : _withStates(handled);
    if (retryAfter case final wait? when result.response.status == 429 || result.response.status == 503) {
      // The problem of an `Unavailable` can have `Retry-After` already. A second header gives `30, 30` in an
      // adapter, and that is not a delay. Thus replace the header.
      return result.withHeader('retry-after', '${wholeSeconds(wait)}', replace: true);
    }
    return result;
  }

  /// Gives [handled] with the headers `RateLimit-Policy` and `RateLimit` of the states.
  ///
  /// The header `RateLimit` tells the policy that refused the request, else the tightest policy.
  Handled _withStates(Handled handled) {
    final policies = [
      for (final state in states) '${_name(state.policy)};q=${state.limit};w=${wholeSeconds(state.window)}',
    ];
    final (policy, remaining, reset) = switch (refused) {
      (final policy, final wait) => (policy, 0, wait),
      null => switch (states.reduce(_tighter)) {
        final state => (state.policy, state.remaining, state.resetIn),
      },
    };
    return handled
        .withHeader('ratelimit-policy', policies.join(', '))
        .withHeader('ratelimit', '${_name(policy)};r=$remaining;t=${wholeSeconds(reset)}');
  }

  /// The state with fewer requests left. If both have the same count, the state with the longer wait.
  static PolicyState _tighter(PolicyState a, PolicyState b) =>
      b.remaining < a.remaining || (b.remaining == a.remaining && b.resetIn > a.resetIn) ? b : a;

  /// The [name] as a Structured Field string.
  static String _name(String name) => '"${name.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

/// Gives the bytes of [stream], and calls [close] when the stream ends, stops or gives an error.
Stream<List<int>> _closeAfter(Stream<List<int>> stream, void Function() close) async* {
  try {
    yield* stream;
  } finally {
    close();
  }
}

/// Gives [result] with the [response] in place of its own.
Handled _withResponse(Handled result, RawResponse response) => Handled(
  response,
  result.trace,
  afterResponse: result.afterResponse,
  effects: result.effects,
  streamed: result.streamed,
  writeTimeout: result.writeTimeout,
  socket: result.socket,
);

/// The steps of [App] that apply the rate limits and the concurrency limits.
extension _AppRateLimits<R, D> on App<R, D> {
  /// The `is_rate_limited` node for the [checks]. Gives `null` if the request passes, or the issues and the answer
  /// of a refused request.
  ///
  /// If the endpoint [declared] no limit for this node, the trace does not show the node. If it declared limits, but
  /// the request has no value for their keys, the answer is `skipped`.
  ///
  /// If the store fails, the strictest `RateLimitFailure` of the limits applies. `deny` gives `503`. `local` counts
  /// in the memory of this app. `allow` lets the request continue. A failed store gives a warning in the log.
  ///
  /// After the store, the request takes a slot of each `concurrent` limit in [slots]. See [_enterSlots].
  Future<(Issues, Answer)?> _rateLimit(
    List<(WindowLimit, RateLimitCheck)> checks,
    RawRequest request,
    TraceRecorder trace, {
    required bool declared,
    List<(ConcurrentLimit, String)> slots = const [],
  }) async {
    if (checks.isEmpty && slots.isEmpty) {
      if (declared) trace.visit(.isRateLimited, .skipped);
      return null;
    }
    if (checks.isEmpty) return _enterSlots(slots, trace);
    final now = rateLimits.clock.now();
    final list = [for (final (_, check) in checks) check];
    var decided = await _rateStore.consume(list, now: now);
    if (decided case Fail(:final issues)) {
      final modes = {for (final (limit, _) in checks) limit.onStoreFailure ?? rateLimits.onStoreFailure};
      _noteStoreFailed(request, trace, issues);
      if (modes.contains(RateLimitFailure.deny)) return _denied(list, now, trace);
      if (modes.contains(RateLimitFailure.local)) decided = await _localRates.consume(list, now: now);
    }
    if (decided case Pass(:final value)) _changeRates(trace, (headers) => headers.withStates(value.states));
    if (decided case Pass(value: final Limited limited)) return _refused(checks, trace, (limited, now));
    return _enterSlots(slots, trace);
  }

  /// Records the failure of the rate limit store in the [trace], and writes a warning to the log.
  void _noteStoreFailed(RawRequest request, TraceRecorder trace, Issues issues) {
    trace.note('rate_limit.store_failed', _logger.redaction.codes(issues).first);
    _logger.warn(
      'The rate limit store failed.',
      fields: {'requestId': request.meta.requestId, 'issues': _logger.redaction.codes(issues)},
    );
  }

  /// Gives the `503` of a failed store with the mode `deny`. The client can try again after the shortest window.
  (Issues, Answer) _denied(List<RateLimitCheck> list, DateTime now, TraceRecorder trace) {
    final wait = list.map((check) => check.windowAt(now)).reduce((a, b) => a < b ? a : b);
    _changeRates(trace, (headers) => headers.waitFor(wait));
    return (Issues.single(Unavailable(retryAfter: wait)), Answer.fail);
  }

  /// Gives the issue of the limit that refused the request, and records its policy in the [trace].
  ///
  /// A quota gives `QuotaExceeded`. Another limit gives `RateLimited`.
  (Issues, Answer) _refused(List<(WindowLimit, RateLimitCheck)> checks, TraceRecorder trace, (Limited, DateTime) at) {
    final (Limited(:policy, :retryAfter), now) = at;
    _changeRates(trace, (headers) => headers.refusedBy(policy, retryAfter));
    final (limit, check) = checks.firstWhere((pair) => pair.$2.policy == policy);
    trace.note('rate_limit.policy', policy);
    final kind = limit.kind == .quota
        ? QuotaExceeded(policy: policy, limit: check.limit, resetsAt: now.add(retryAfter))
        : RateLimited(policy: policy, limit: check.limit, window: check.windowAt(now), retryAfter: retryAfter);
    return (Issues.single(kind), Answer.yes);
  }

  /// Puts the [change] of the rate-limit headers of the request of the [trace] in `_rates`.
  ///
  /// If the request has no headers, for example before the engine found a route, this step does nothing.
  void _changeRates(TraceRecorder trace, _RateHeaders Function(_RateHeaders headers) change) {
    if (_rates[trace] case final headers?) _rates[trace] = change(headers);
  }

  /// Adds the [change] to the count of the requests in flight, and records the new count as a metric.
  void _countInFlight(int change) {
    final count = _parts.counters.inFlight += change;
    try {
      observability.metrics.record(StandardMetrics.serverInFlightOf(count));
    } on Object {
      // Drop the measurement. A metric must not change the response.
    }
  }

  /// Takes a slot of each `concurrent` limit in [slots] for the request of [trace]. If the request gets each slot,
  /// records the answer `no` of `is_rate_limited`.
  ///
  /// If no slot is free, the request waits in the queue of the limit. If the queue is full, or the wait ends, the
  /// engine refuses the request with `Retry-After`:
  ///
  /// - A limit by endpoint gives `503` with `Unavailable`. The endpoint is full, and the caller did nothing wrong.
  /// - A limit by a key of the caller gives `429` with `RateLimited`. The caller sends too many requests at the
  ///   same time.
  ///
  /// The request keeps its slots until the response ends. See [_freeSlots].
  Future<(Issues, Answer)?> _enterSlots(List<(ConcurrentLimit, String)> slots, TraceRecorder trace) async {
    for (final (limit, bucket) in slots) {
      final lease = _leases[trace] ??= ConcurrencyLease();
      final name = limit.name;
      switch (await _concurrency.enter(lease, limit, bucket, endpoint: trace.endpoint ?? '')) {
        case .now:
          break;
        case .afterWait:
          trace.note('rate_limit.queued', name);
        case .refused:
          final wait = limit.wait;
          _changeRates(trace, (headers) => headers.waitFor(wait));
          trace.note('rate_limit.policy', name);
          final kind = limit.key == .endpoint
              ? Unavailable(retryAfter: wait)
              : RateLimited(policy: name, limit: limit.limit, window: wait, retryAfter: wait);
          return (Issues.single(kind), Answer.yes);
      }
    }
    trace.visit(.isRateLimited, .no);
    return null;
  }

  /// The `is_overloaded` node for the request of [trace] on [route]. Gives the issues of a refused request, or
  /// `null` if the request continues.
  ///
  /// If `RequestLimits.inFlight` is `null`, the node does nothing, and the trace does not show it. A route with
  /// `Route.neverShed` gets the answer `skipped`. Else, if the process has fewer requests in flight than the limit,
  /// the request takes a slot until its response ends. See [_freeSlots]. If not, the engine refuses the request at
  /// once with `Unavailable`. There is no queue.
  Issues? _shed(Route<Object?, D> route, TraceRecorder trace) {
    final max = security.limits.inFlight;
    if (max == null) return null;
    if (route.neverShed) {
      trace.visit(.isOverloaded, .skipped);
      return null;
    }
    if (_parts.counters.inFlight >= max) {
      trace.note('in_flight.limit', max);
      return Issues.single(Unavailable(retryAfter: security.limits.inFlightRetryAfter));
    }
    _countInFlight(1);
    (_leases[trace] ??= ConcurrencyLease()).hold(() => _countInFlight(-1));
    trace.visit(.isOverloaded, .no);
    return null;
  }

  /// Gives the step that closes the [lease] of the request of [trace].
  ///
  /// If the handler still runs after the deadline, the step closes the lease only when the handler ends.
  void Function() _closeOf(TraceRecorder trace, ConcurrencyLease lease) => switch (_lateRuns[trace]) {
    final Future<void> running? => () => unawaited(running.whenComplete(lease.close)),
    null => lease.close,
  };

  /// Releases the slots of the `concurrent` limits and of `RequestLimits.inFlight` for the request of [trace] when
  /// the response of [result] ends.
  ///
  /// If the body is a stream, the slots stay taken until the stream ends, the client stops the stream, or the stream gives an
  /// error. Else the engine releases the slots now. A `HEAD` response has no bytes, so its slots are free now.
  Handled _freeSlots(RawRequest request, TraceRecorder trace, Handled result) {
    final lease = _leases[trace];
    if (lease == null) return result;
    final close = _closeOf(trace, lease);
    final response = result.response;
    final body = response.body;
    final stream = body.stream;
    if (stream == null || request.method == HttpMethod.head) {
      close();
      return result;
    }
    final freed = EncodedBody.stream(
      _closeAfter(stream, close),
      contentType: body.contentType,
      contentEncoding: body.contentEncoding,
      fixesMediaType: body.fixesMediaType,
      length: body.length,
    );
    return _withResponse(result, RawResponse(status: response.status, headers: response.headers, body: freed));
  }
}
