/// The parts of a context that a call to another system uses: the headers of the trace and the time left.
///
/// `RequestContext`, `EffectContext` and `JobContext` use these functions. This library is not exported.
library;

import '../support/clock.dart';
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
Duration? timeLeftOf(DateTime? deadline, Duration margin, Clock clock) {
  if (deadline == null) return null;
  final left = deadline.difference(clock.now()) - margin;
  return left.isNegative ? Duration.zero : left;
}
