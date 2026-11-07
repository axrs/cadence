/// The rules that choose which traces the app keeps in its trace store.
library;

import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/raw_request.dart';
import '../support/clock.dart';
import 'debug_header.dart';
import 'decision_trace.dart';
import 'trace_store.dart';

/// One rule of [TraceSampling.rules]: a condition on a finished request, and the rate of the requests to keep.
///
/// The app examines the rules in sequence, at the end of the request, when the status is known. The first rule
/// whose condition is true decides. The app keeps the trace with the probability [rate]. If no rule is true, the app
/// does not keep the trace.
final class KeepWhen {
  const KeepWhen._(this.description, this.rate, this._matches);

  /// The requests with a status of [atLeast] or more, for example `500`.
  static KeepWhen status({required int atLeast, double rate = 1}) =>
      ._('status >= $atLeast', rate, (trace, _) => trace.status >= atLeast);

  /// The requests whose terminal node has the wire name [wireName], for example `safety_net`.
  static KeepWhen terminalNode(String wireName, {double rate = 1}) =>
      ._('terminal node $wireName', rate, (trace, _) => trace.terminalNode.wireName == wireName);

  /// The requests that took longer than [duration].
  static KeepWhen slowerThan(Duration duration, {double rate = 1}) =>
      ._('slower than ${duration.inMilliseconds} ms', rate, (trace, _) => trace.duration > duration);

  /// The requests with a `<namespace>-debug` header that is signed with one of the [keys] and is correct now.
  ///
  /// Give the [namespace] of `App.build`. The default is `cadence`, so the header is `cadence-debug`.
  /// The app never trusts a header that is not signed. Make a value with `DebugHeader.sign`. Put this rule before
  /// the rules with a rate, so that it keeps each such request. The rule ignores each key with fewer than
  /// `DebugHeader.minKeyBytes` bytes. If no key is left, the rule is never true.
  static KeepWhen debugHeader({
    required List<String> keys,
    Clock clock = const Clock.system(),
    double rate = 1,
    String namespace = Problem.defaultNamespace,
  }) {
    final name = DebugHeader.nameIn(namespace);
    return KeepWhen._(
      'signed $name header',
      rate,
      (_, request) => DebugHeader.verify(request.headers.first(name), keys, clock: clock),
    );
  }

  /// Each request. Put this rule last.
  static KeepWhen any({double rate = 1}) => ._('any', rate, (_, _) => true);

  /// The requests for which [test] gives `true`. The [description] goes into the startup listing.
  static KeepWhen where(
    String description,
    bool Function(DecisionTrace trace, RawRequest request) test, {
    double rate = 1,
  }) => ._(description, rate, test);

  /// A short text of the condition, for example `status >= 500`.
  final String description;

  /// The part of the matching requests to keep, from 0 to 1.
  final double rate;

  final bool Function(DecisionTrace trace, RawRequest request) _matches;

  /// Whether the condition is true for the [trace] of the [request].
  bool matches(DecisionTrace trace, RawRequest request) => _matches(trace, request);

  @override
  String toString() => rate >= 1 ? description : '$description (${rate * 100} %)';
}

/// Chooses which traces the app keeps.
final class TraceSampling {
  /// Keeps the traces as the first matching rule of [rules] decides. See [KeepWhen].
  ///
  /// The [random] decides each rate between 0 and 1. Give a seeded `Random` in a test.
  TraceSampling.rules(List<KeepWhen> rules, {Random? random})
    : rules = List.unmodifiable(rules),
      _random = random ?? Random();

  /// The standard rules:
  ///
  /// 1. A status of 500 or more: always.
  /// 2. The safety net: always.
  /// 3. A request that took longer than 2 seconds: always.
  /// 4. A status of 400 or more: 10 %.
  /// 5. Each other request: 1 %.
  factory TraceSampling.standard({Random? random}) => TraceSampling.rules([
    KeepWhen.status(atLeast: 500),
    KeepWhen.terminalNode('safety_net'),
    KeepWhen.slowerThan(const Duration(seconds: 2)),
    KeepWhen.status(atLeast: 400, rate: 0.10),
    KeepWhen.any(rate: 0.01),
  ], random: random);

  /// Keeps each trace. Use it for `cadence dev` and for tests.
  factory TraceSampling.all() => TraceSampling.rules([KeepWhen.any()]);

  /// The rules, in sequence.
  final List<KeepWhen> rules;

  final Random _random;

  /// Whether the app keeps the [trace] of the [request].
  bool keeps(DecisionTrace trace, RawRequest request) {
    for (final rule in rules) {
      if (rule.matches(trace, request)) return rule.rate >= 1 || (rule.rate > 0 && _random.nextDouble() < rule.rate);
    }
    return false;
  }

  @override
  String toString() => 'TraceSampling(${rules.join(', ')})';
}

/// Where the app keeps the traces of its requests, and which traces it keeps.
///
/// The summary line of each request goes to the log, also when the app does not keep the trace. Thus the log tells
/// what happened, and a kept trace tells why.
///
/// ```dart
/// Observability(traces: TracePolicy(store: RingBufferTraceStore(), keep: TraceSampling.standard()))
/// ```
final class TracePolicy {
  /// Keeps the traces that [keep] chooses in the [store]. The default [keep] is [TraceSampling.standard].
  TracePolicy({required TraceStore this.store, TraceSampling? keep}) : keep = keep ?? TraceSampling.standard();

  /// Keeps no trace. This is the default.
  const TracePolicy.none() : store = null, keep = null;

  /// The store of the traces, or `null` if the app keeps no trace.
  final TraceStore? store;

  /// The rules that choose the traces, or `null` if the app keeps no trace.
  final TraceSampling? keep;

  @override
  String toString() =>
      store == null ? 'TracePolicy.none' : 'TracePolicy(${store.runtimeType}, ${keep ?? 'no sampling'})';
}
