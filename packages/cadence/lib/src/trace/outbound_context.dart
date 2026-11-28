/// The parts of a context that a call to another system uses. These are the headers of the trace, the time left
/// and the record of the call.
///
/// `RequestContext`, `EffectContext` and `JobContext` use these functions. This library is not exported.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/upstream_answer.dart';
import '../support/circuit_breaker.dart';
import '../support/clock.dart';
import 'decision_trace.dart';
import 'span_context.dart';

/// Gives the headers of a call to another system, in a new child span of [span].
///
/// The headers are `traceparent`, `tracestate` if the trace has it, and `x-request-id` if [requestId] is not `null`.
/// If [span] is `null`, the headers have only `x-request-id`, or nothing.
Map<String, String> outboundHeadersOf(SpanContext? span, {String? requestId}) => {
  ...?span?.child().headers,
  'x-request-id': ?requestId,
};

/// Gives the time from now to [deadline], less the [margin], or `null` if there is no deadline.
///
/// If the time is less than the margin, gives `Duration.zero`. The result is never negative.
Duration? timeLeftOf(Clock clock, Duration margin, DateTime? deadline) {
  if (deadline == null) return null;
  final left = deadline.difference(clock.now()) - margin;
  return left.isNegative ? Duration.zero : left;
}

/// Runs the [call] of the app in the client span [span], and gives its result and the step of the call.
///
/// The [call] gets [headers]. If [status] is not `null`, it gives the status of the answer. If [accept] is not
/// `null`, the status goes through `upstreamIssueOf`, with the `Retry-After` value that [retryAfter] gives. The
/// [elapsed] function gives the time since the start of the request or the attempt.
///
/// The [bulkhead] and then the [breaker] can refuse the call at once. The breaker counts the result of the status
/// check. This function does not throw. An exception of the [call] gives a `Fail`:
///
/// - A `TimeoutException` gives `UpstreamTimedOut`.
/// - Another `Exception` gives `UpstreamFailed`, with the exception as the cause.
/// - An `Error` gives `Unexpected`, as the safety net does.
Future<(Checked<T>, OutboundCall)> runOutbound<T>(
  Future<T> Function(Map<String, String> headers) call, {
  required SpanContext span,
  required Map<String, String> headers,
  required String service,
  required HttpMethod method,
  required String route,
  required Duration Function() elapsed,
  int? Function(T answer)? status,
  Set<int>? accept,
  String? Function(T answer)? retryAfter,
  CircuitBreaker? breaker,
  Bulkhead? bulkhead,
}) async {
  final at = elapsed();
  int? code;
  Future<Checked<T>> attempt() async {
    try {
      final answer = await call(headers);
      code = status?.call(answer);
      if (accept != null && code != null) {
        final kind = upstreamIssueOf(service, code!, retryAfter: retryAfter?.call(answer), accept: accept);
        if (kind != null) return Fail(Issues.single(kind));
      }
      return Pass(answer);
    } on TimeoutException {
      return Fail(Issues.single(UpstreamTimedOut(service)));
    } on Exception catch (error) {
      return Fail(Issues.single(UpstreamFailed(service, cause: error)));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  Future<Checked<T>> guarded() => breaker == null ? attempt() : breaker.run(attempt);
  final result = await (bulkhead == null ? guarded() : bulkhead.run(guarded));
  final step = OutboundCall(
    at,
    service,
    method: method,
    route: route,
    spanId: span.spanId,
    took: elapsed() - at,
    status: code,
    issues: switch (result) {
      Fail(:final issues) => issues,
      Pass() => null,
    },
  );
  return (result, step);
}
