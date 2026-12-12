part of 'effect_registry.dart';

/// The facts that an effect handler gets about the effect.
final class EffectContext {
  /// Makes the context of one try to deliver an effect.
  const EffectContext({
    required this.effectId,
    required this.type,
    required this.requestId,
    required this.recordedAt,
    this.attempt = 1,
    this.traceId,
    this.traceparent,
    this.tracestate,
    this.deadline,
    Logger? logger,
  }) : _logger = logger;

  /// The id of the effect, a ULID. It does not change across retries. Use it as the idempotency key downstream.
  final EffectId effectId;

  /// The name of the type of the effect: the name of the contract, or the name of the route.
  final String type;

  /// The number of the try. The first try is 1.
  final int attempt;

  /// The id of the request that recorded the effect.
  final RequestId requestId;

  /// The trace id of the request, or `null`.
  final String? traceId;

  /// The W3C `traceparent` of the span that recorded the effect, or `null`. A job that the effect enqueues keeps it.
  final String? traceparent;

  /// The W3C `tracestate` of the trace, or `null`. The engine gives the `tracestate` of the request, if the effect
  /// runs after the response of the request.
  final String? tracestate;

  /// The span of this try, from [traceparent] and [tracestate], or `null` if the context has no `traceparent`.
  ///
  /// To send the trace to another system, use [outboundHeaders].
  SpanContext? get trace => SpanContext.tryParse(traceparent, tracestate: tracestate);

  /// The time when the handler recorded the effect.
  final DateTime recordedAt;

  /// The time when the runtime stops the work, or `null`. Use it for the time limits of calls to other systems.
  final DateTime? deadline;

  final Logger? _logger;

  static final _none = Logger.none();

  /// Gives the headers that send the trace of this try to another system, for each HTTP client.
  ///
  /// The headers are `traceparent` with a new child span of [trace], and `tracestate` if the trace has it. If
  /// [requestId] is `true`, the headers also have `x-request-id` with the [requestId] of the context. Call this
  /// method one time for each call.
  Map<String, String> outboundHeaders({bool requestId = false}) =>
      outboundHeadersOf(trace, requestId: requestId ? this.requestId : null);

  /// Gives the time to the [deadline], less the [margin], for the timeout of a call to another system.
  ///
  /// If the time is less than the margin, gives `Duration.zero`. If the context has no deadline, gives `null`. Give
  /// a [clock] in tests.
  Duration? timeLeft({Duration margin = const Duration(milliseconds: 250), Clock clock = const Clock.system()}) =>
      timeLeftOf(clock, margin, deadline);

  /// The logger of this try.
  ///
  /// Each record has the fields of the logger that the engine gave, for example `method` and `path` of the request
  /// that recorded the effect. Each record also has `requestId`, `traceId`, `effect` (the [type]), `effectId` and
  /// `attempt`. If the logger of the engine has a `requestId` or a `traceId` already, the record keeps it. If the
  /// context has no logger, the logger drops each record.
  Logger get logger {
    final base = _logger ?? _none;
    return base.child({
      if (!base.context.containsKey('requestId')) 'requestId': requestId,
      if (!base.context.containsKey('traceId')) 'traceId': ?traceId,
      'effect': type,
      'effectId': effectId,
      'attempt': attempt,
    });
  }
}
