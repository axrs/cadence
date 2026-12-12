/// What a handler knows about the request, apart from the incoming value.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/identity.dart';
import '../effect/effects.dart';
import '../flags/flag_source.dart';
import '../http/headers.dart';
import '../http/request_id.dart';
import '../socket/connection.dart';
import '../support/circuit_breaker.dart';
import '../support/clock.dart';
import '../telemetry/logger.dart';
import '../trace/decision_trace.dart';
import '../trace/outbound_context.dart';
import '../trace/span_context.dart';

/// The context of one request. The engine gives it to the gates and to `handle`, after the incoming value.
///
/// A later feature adds its own fields, for example the clock.
final class RequestContext {
  /// Makes the context of the request [requestId] for the [endpoint].
  ///
  /// If you give a [trace], [note] records each note in it, and the server span of the trace is the span of the
  /// context. A unit test of a handler can make a context with no trace: then the context has a new span in a new
  /// trace. If you do not give [effects], the context makes an empty set.
  RequestContext({
    required this.requestId,
    required this.endpoint,
    this.identity,
    this.deadline,
    this.headers = const Headers.empty(),
    this.version = const ApiVersion.major(1),
    Effects? effects,
    TraceRecorder? trace,
    Logger? logger,
    this.flags = RequestFlags.fallbacks,
    this.connectionId,
  }) : effects = effects ?? Effects(),
       trace = trace?.span ?? SpanContext.of(null),
       _trace = trace,
       logger = logger ?? Logger.none();

  /// The id of the request.
  final RequestId requestId;

  /// The endpoint that matched the request.
  final Endpoint<Object?> endpoint;

  /// The identity of the caller, or `null` if the caller is anonymous or the endpoint does not authenticate.
  final Identity? identity;

  /// The time when the runtime stops the request, or `null`. Use it for the time limits of calls to other systems.
  final DateTime? deadline;

  /// The headers of the request. Read a header in the contract of the endpoint if you can.
  final Headers headers;

  /// The server span of the request: its trace id, its span id, and the `tracestate` of the caller.
  ///
  /// If the request has a correct `traceparent` header, the span is in the trace of the caller. To send the trace
  /// to another system, use [outboundHeaders].
  final SpanContext trace;

  /// The API version of the request. If the app has one version, this is the version `1`.
  ///
  /// Use it to choose the outgoing contract of the version.
  final ApiVersion version;

  /// The effects that the handler records.
  final Effects effects;

  /// The feature flags of the request: `ctx.flags.isOn(flag)`. The source of `App.build(flags:)` gives them.
  ///
  /// If you make a context with no flags, each flag has its fallback.
  final RequestFlags flags;

  /// The id of the WebSocket connection that this request opens, or `null` if the endpoint is not a socket.
  ///
  /// `SocketHandler.onOpen` can send a first message to it with `ctx.effects.send`.
  final ConnectionId? connectionId;

  /// The logger of the request.
  ///
  /// Each record has the fields of the request: `requestId`, `traceId`, `method`, `path`, `routeTemplate`,
  /// `endpoint` and `version`. A field of a record cannot replace one of them. Give a short event name as the
  /// message, and give the values in the fields:
  ///
  /// ```dart
  /// ctx.logger.info('product.read', {'productId': incoming.productId});
  /// ```
  ///
  /// If you make a context with no logger, the logger drops each record.
  final Logger logger;

  final TraceRecorder? _trace;

  /// Gives the user of the app as a [T], with `Identity.userAs`.
  ///
  /// If the caller is anonymous, the result is a `Fail` with `AuthenticationRequired` (401). This method does not
  /// throw.
  Checked<T> userAs<T>() => switch (identity) {
    final identity? => identity.userAs(),
    null => Fail(Issues.single(const AuthenticationRequired())),
  };

  /// The value of the header `Last-Event-ID`, or `null` if the request does not have it.
  ///
  /// A browser sends the id of the last Server-Sent Event that it read when it connects again. A handler of a stream
  /// can continue after that event.
  String? get lastEventId => headers.first('last-event-id');

  /// Gives the headers that send the trace of the request to another system, for each HTTP client.
  ///
  /// The headers are `traceparent` with a new child span of [trace], and `tracestate` if the caller sent it. If
  /// [requestId] is `true`, the headers also have `x-request-id` with the id of this request. Call this method one
  /// time for each call, because each call has its own span.
  ///
  /// ```dart
  /// final response = await client.get(uri, headers: ctx.outboundHeaders());
  /// ```
  Map<String, String> outboundHeaders({bool requestId = false}) =>
      outboundHeadersOf(trace, requestId: requestId ? this.requestId : null);

  /// Gives the time to the [deadline], less the [margin], for the timeout of a call to another system.
  ///
  /// The [margin] is the time that the handler keeps to make its response after the call. If the time is less than
  /// the margin, gives `Duration.zero`. If the request has no deadline, gives `null`. Give a [clock] in tests.
  Duration? timeLeft({Duration margin = const Duration(milliseconds: 250), Clock clock = const Clock.system()}) =>
      timeLeftOf(clock, margin, deadline);

  /// Runs the [call] of the app to the [service], and records it in the trace of the request.
  ///
  /// The [call] gets the headers of a new client span: `traceparent`, `tracestate`, and `x-request-id` if
  /// [requestId] is `true`. Send them with the call. Give the [method] and the template of the [route], for example
  /// `/rates/{currency}`. Do not give the path of the call: it can hold ids. If you give [status], it gives the
  /// status of the answer.
  ///
  /// The trace gets an `OutboundCall` step. The span export gets a client span, and the metrics get
  /// `http.client.request.duration` with the dimensions `service`, `method` and `status` (the class of the status).
  ///
  /// If you do not give [accept], the result is the answer of the call, for each status. If you give [accept] and
  /// [status], the status goes through `upstreamIssueOf`. A `2xx` or a status in [accept] passes. Each other status
  /// gives a `Fail`. The [retryAfter] function gives the `Retry-After` header of the answer.
  ///
  /// The [bulkhead] and the [breaker] can refuse the call at once, with `UpstreamUnavailable`. Then the call does
  /// not run. The [breaker] counts the result of the call, after the status check.
  ///
  /// This method does not throw:
  ///
  /// - A `TimeoutException` gives a `Fail` with `UpstreamTimedOut`.
  /// - Another `Exception` gives a `Fail` with `UpstreamFailed`.
  /// - An `Error` gives a `Fail` with `Unexpected`.
  ///
  /// ```dart
  /// final rate = await ctx.outbound(
  ///   'rates',
  ///   method: HttpMethod.get,
  ///   route: '/rates/{currency}',
  ///   status: (response) => response.statusCode,
  ///   accept: {404},
  ///   breaker: rates,
  ///   (headers) => client.get(uri, headers: headers).timeout(ctx.timeLeft()!),
  /// );
  /// ```
  Future<Checked<T>> outbound<T>(
    String service,
    Future<T> Function(Map<String, String> headers) call, {
    required HttpMethod method,
    required String route,
    int? Function(T answer)? status,
    Set<int>? accept,
    String? Function(T answer)? retryAfter,
    CircuitBreaker? breaker,
    Bulkhead? bulkhead,
    bool requestId = false,
  }) async {
    final recorder = _trace;
    final watch = Stopwatch()..start();
    final span = trace.child();
    final (result, step) = await runOutbound(
      call,
      span: span,
      headers: {...span.headers, if (requestId) 'x-request-id': this.requestId},
      service: service,
      method: method,
      route: route,
      elapsed: recorder == null ? () => watch.elapsed : () => recorder.elapsed,
      status: status,
      accept: accept,
      retryAfter: retryAfter,
      breaker: breaker,
      bulkhead: bulkhead,
    );
    recorder?.outbound(step);
    return result;
  }

  /// Records a decision of a policy, for example `note('refund.approval', 'manager')`, in the trace of the request.
  void note(String key, Object? value) => _trace?.note(key, value);

  @override
  String toString() => 'RequestContext($requestId, ${endpoint.name})';
}
