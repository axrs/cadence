/// The invocation loop of the custom runtime of AWS Lambda.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dispatch.dart';
import 'event_format.dart';
import 'invocation.dart';
import 'lambda_error.dart';
import 'payload_limits.dart';
import 'response_stream.dart';
import 'runtime_client.dart';
import 'socket_limit_warnings.dart';
import 'websocket_events.dart';

part 'lambda_reply.dart';
part 'invocation_loop.dart';

/// Makes the state of a warm execution environment, for example the `App`. The runtime calls it one time.
typedef LambdaInit<S> = FutureOr<Checked<S>> Function();

/// Answers one [invocation] with the [state] of [LambdaInit].
///
/// A `Fail` goes to `/invocation/{id}/error`. Give a `Fail` only if the runtime cannot make a response, for example
/// if the event cannot be decoded. An HTTP failure is a response.
typedef LambdaHandle<S> = Future<Checked<LambdaReply>> Function(S state, Invocation invocation);

/// The invocation loop of the custom runtime of AWS Lambda.
final class LambdaRuntime {
  /// Makes the runtime with the [client] of the Runtime API.
  LambdaRuntime(this.client);

  /// Makes the runtime with the Runtime API of `AWS_LAMBDA_RUNTIME_API` in [environment].
  ///
  /// The default [environment] is the environment of the process. If the variable is not set, the runtime has no
  /// client, and [serveInvocations] gives a `Fail`.
  factory LambdaRuntime.fromEnvironment({Map<String, String>? environment}) {
    final api = (environment ?? Platform.environment)['AWS_LAMBDA_RUNTIME_API'];
    return api == null ? LambdaRuntime._none() : LambdaRuntime(HttpLambdaRuntimeClient(api));
  }

  LambdaRuntime._none() : client = null;

  /// The client of the Runtime API, or `null` if `AWS_LAMBDA_RUNTIME_API` is not set.
  final LambdaRuntimeClient? client;

  /// The time before the deadline at which the runtime stops to wait for the work after the response.
  ///
  /// The runtime then gets the next invocation. Lambda freezes the execution environment, so the work that did not
  /// complete continues in the next invocation. The outbox relay delivers the eager entries that the work did not
  /// deliver.
  static const afterResponseMargin = Duration(milliseconds: 250);

  /// The largest response, as JSON bytes, that a buffered integration carries: 6 MB.
  static const bufferedPayloadLimit = 6 * 1024 * 1024;

  static final _invocationKey = Object();

  /// The invocation that the current code answers, or `null` outside of [serveInvocations].
  ///
  /// The runtime calls the handle and the work after the response in a zone with the invocation.
  static Invocation? get current => switch (Zone.current[_invocationKey]) {
    final Invocation invocation => invocation,
    _ => null,
  };

  /// The X-Ray trace header of the current invocation.
  ///
  /// Other runtimes set the variable `_X_AMZN_TRACE_ID` for each invocation. Dart cannot change the environment
  /// of its process, so the runtime keeps the header in the zone of the invocation. Outside of an invocation, this
  /// gives `_X_AMZN_TRACE_ID` of the [environment], or `null`. The default [environment] is the environment of
  /// the process.
  static String? traceId({Map<String, String>? environment}) =>
      current?.traceId ?? (environment ?? Platform.environment)['_X_AMZN_TRACE_ID'];

  /// Serves the HTTP events of Lambda with the `App` that [init] makes.
  ///
  /// The runtime calls [init] one time. For each invocation, the first format of [formats] that recognises the
  /// event changes it into a request. The app handles the request, and the format changes the response into the
  /// response of the event. The default [formats] is `EventFormats.auto()`.
  ///
  /// The [dispatch] chooses the routes that serve each event. The default is `Dispatch.byRouteKeyOrPath()`. If the
  /// dispatch cannot prepare the app, for example because `Dispatch.byEnv` names no route, the runtime reports the
  /// issues to `/init/error`.
  ///
  /// The [sockets] choose the socket endpoint of an API Gateway WebSocket API. The default is
  /// `WebSocketEvents.fromEnvironment()`. The runtime gives each WebSocket event to `answerWebSocket`. If the app has
  /// more than one socket endpoint and [sockets] names none, the runtime reports the issue to `/init/error`.
  ///
  /// The [invokeMode] tells how the integration calls the function. With `InvokeMode.responseStream`, the runtime
  /// streams each response as `httpIntegrationResponseType`. The default is `InvokeMode.buffered`. In that mode,
  /// the runtime writes a warning to `stderr` for each streaming route after [init], from `bufferedStreamWarnings`.
  /// In each mode, the runtime also writes a warning for each body limit above the Lambda payload, from
  /// `bodyLimitWarnings`. It writes a warning for each socket limit that API Gateway does not allow, from
  /// `socketLimitWarnings`.
  ///
  /// An HTTP failure is a response, for example `404` or `500`. Only an event that the runtime cannot decode goes to
  /// `/invocation/{id}/error`. Such an event is not an object, no format recognises it, or it is not correct.
  /// See [serveInvocations] for the loop. This method does not throw.
  ///
  /// If [init] or the dispatch fails, or the Runtime API fails, gives a `Fail`, as [serveInvocations] does.
  Future<Checked<void>> serve<R, D>({
    required LambdaInit<App<R, D>> init,
    EventFormats? formats,
    Dispatch? dispatch,
    WebSocketEvents? sockets,
    InvokeMode invokeMode = .buffered,
  }) {
    final known = formats ?? EventFormats.auto();
    final choice = (dispatch: dispatch ?? Dispatch.byRouteKeyOrPath(), sockets: sockets ?? .fromEnvironment());
    return serveInvocations<_Served>(
      init: () async => _prepared(choice, invokeMode, await init()),
      handle: (state, invocation) => webSocketEventTypeOf(invocation.event) == null
          ? answer(state.app, known, invocation, dispatcher: state.dispatcher, invokeMode: invokeMode)
          : answerWebSocket(state.app, invocation, socket: state.socket),
    );
  }

  /// Prepares the dispatcher and the socket endpoint of the [built] app, and writes the warnings of the app.
  static Checked<_Served> _prepared(
    ({Dispatch dispatch, WebSocketEvents sockets}) choice,
    InvokeMode invokeMode,
    Checked<App<Object?, Object?>> built,
  ) => built.andThen(
    (app) => choice.dispatch
        .prepare(app)
        .andThen(
          (dispatcher) => choice.sockets
              .socketOf(app)
              .map(
                (socket) => _warned((app: app, dispatcher: dispatcher, socket: socket), invokeMode),
              ),
        ),
  );

  /// Writes the warnings of the app of [state] to `stderr`, and gives [state].
  ///
  /// Lambda sends `stderr` to the log of the function. The warnings are:
  ///
  /// - One for each body limit above the Lambda payload, in each mode.
  /// - One for each streaming route, with `InvokeMode.buffered` only.
  static _Served _warned(_Served state, InvokeMode invokeMode) {
    final warnings = [
      ...bodyLimitWarnings(state.app),
      ...socketLimitWarnings(state.app),
      if (invokeMode == .buffered) ...bufferedStreamWarnings(state.app.describe()),
    ];
    for (final warning in warnings) {
      final reason = switch (warning.hint) {
        Because(:final reason) => ': $reason',
        DidYouMean() || Expected() || AllowedValues() || AvailableIn() || RetryAfter() || null => '',
      };
      stderr.writeln('cadence warning ${warning.code} ${warning.at.pointer}$reason');
    }
    return state;
  }

  /// Answers one [invocation] with the [app]: decodes the event with [formats], handles the request and encodes
  /// the response.
  ///
  /// If you give a [dispatcher], it chooses the app that answers the request. Otherwise [app] answers it.
  ///
  /// With `InvokeMode.responseStream`, the reply has a streamed body, made by `httpIntegrationStream`.
  ///
  /// With `InvokeMode.buffered`, the runtime reads the full response into memory. If its JSON is larger than
  /// [bufferedPayloadLimit], the reply is a `413` problem with `ResponseTooLarge`. The client gets no part of the
  /// large response.
  ///
  /// Gives a `Fail` in these conditions:
  ///
  /// - the event is not an object;
  /// - no format recognises the event, or the format cannot decode it;
  /// - the [dispatcher] gives a `Fail`.
  static Future<Checked<LambdaReply>> answer(
    App<Object?, Object?> app,
    EventFormats formats,
    Invocation invocation, {
    Dispatcher? dispatcher,
    InvokeMode invokeMode = .buffered,
  }) async {
    final (Map<String, Object?>, EventFormat) found;
    switch (_eventAndFormat(formats, invocation)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        found = value;
    }
    final (event, format) = found;
    switch (format.decode(invocation, event)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final request):
        return switch (dispatcher?.call(event, request) ?? Pass(app)) {
          Fail(:final issues) => Fail(issues),
          Pass(value: final served) => _replyOf(format, event, (
            served: served,
            request: request,
          ), invokeMode: invokeMode),
        };
    }
  }

  /// Gives the event of the [invocation] and the format of the [formats] that recognises it.
  ///
  /// If the event is not an object, or no format recognises it, gives a `Fail` with `Malformed`.
  static Checked<(Map<String, Object?>, EventFormat)> _eventAndFormat(EventFormats formats, Invocation invocation) {
    final event = invocation.event;
    if (event == null) {
      return Fail(Issues.single(const Malformed('event'), hint: const Because('The event is not a JSON object.')));
    }
    final format = formats.of(event);
    if (format == null) {
      return Fail(
        Issues.single(const Malformed('event'), hint: const Because('No event format recognises the event.')),
      );
    }
    return Pass((event, format));
  }

  /// Handles the request of the [target] with its app, and gives the reply for the [event] of the [format].
  ///
  /// With `InvokeMode.buffered`, a response that is too large becomes the `413` problem of [_tooLarge].
  static Future<Checked<LambdaReply>> _replyOf(
    EventFormat format,
    Map<String, Object?> event,
    ({App<Object?, Object?> served, RawRequest request}) target, {
    required InvokeMode invokeMode,
  }) async {
    final (:served, :request) = target;
    final handled = await served.handle(request);
    if (invokeMode == .responseStream) {
      return Pass(
        LambdaReply.streamed(
          httpIntegrationStream(handled.response),
          contentType: httpIntegrationResponseType,
          afterResponse: handled.afterResponse,
        ),
      );
    }
    // A buffered integration cannot carry a large response. Then the reply is the `413` problem.
    final encoded = switch (await format.encode(event, handled.response)) {
      Pass(:final value) when utf8.encode(jsonEncode(value)).length > bufferedPayloadLimit => await format.encode(
        event,
        _tooLarge(served.namespace, request),
      ),
      final other => other,
    };
    return encoded.map((value) => LambdaReply(value, afterResponse: handled.afterResponse));
  }

  /// The `413` problem for a response that a buffered integration cannot carry.
  ///
  /// The codes of the framework in the problem are in the [namespace] of the app.
  static RawResponse _tooLarge(String namespace, RawRequest request) {
    final requestId = request.meta.requestId;
    final issue = Issue(
      const ResponseTooLarge(bufferedPayloadLimit),
      hint: const Because(
        'A buffered Lambda integration carries at most 6 MB. Use a streaming integration with '
        'InvokeMode.responseStream, or an export job.',
      ),
    );
    return RawResponse(
      status: 413,
      headers: Headers.of({'x-request-id': requestId}),
      body: EncodedBody.bytes(
        utf8.encode(jsonEncode(Problem.toData(Issues.of(issue), requestId: requestId, namespace: namespace))),
        contentType: 'application/problem+json',
      ),
    );
  }

  /// Runs the loop. It does these steps:
  ///
  /// 1. It calls [init] one time. If [init] gives a `Fail` or throws, it reports every issue to `/init/error`, and
  ///    gives a `Fail`. Then Lambda stops the execution environment.
  /// 2. For each invocation, it calls [handle] and sends the payload of the reply to `/invocation/{id}/response`.
  ///    If the reply has a streamed body, it streams the body to the same path.
  ///    If [handle] gives a `Fail` or throws, it sends the error to `/invocation/{id}/error`.
  /// 3. After the response, it runs the work after the response of the reply. It waits until the work completes,
  ///    or until [afterResponseMargin] before the deadline. Then it gets the next invocation.
  ///
  /// The runtime calls [handle] and the work after the response in a zone with the invocation. Use [current] and
  /// [traceId] to read it. `Invocation.meta` gives the deadline and the trace id to the request of the core.
  ///
  /// The loop stops only if the Runtime API fails. Then the method gives a `Fail` with the issues of the client. If
  /// the streamed body of a reply fails, the runtime writes the error to `stderr`, and the loop continues.
  /// The bootstrap must then stop with an exit code that is not zero. This method does not throw.
  Future<Checked<void>> serveInvocations<S>({required LambdaInit<S> init, required LambdaHandle<S> handle}) async {
    final client = this.client;
    if (client == null) {
      return Fail(
        Issues.single(const Unavailable(), hint: const Because('Set AWS_LAMBDA_RUNTIME_API to the Runtime API.')),
      );
    }
    return switch (await _start(client, init)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final state) => _loop(client, state, handle),
    };
  }
}

/// Gives one line for each issue of [issues]: the code, the pointer in the request, and the hint.
///
/// The issues are of an invocation, so the pointer starts with the part of the request, for example `/body`.
String describeIssues(Issues issues) => [
  for (final issue in issues)
    [
      issue.code,
      if (issue.pointer case final pointer?) ' at $pointer',
      if (issue.hint case final hint?) ': ${Issue.describeHint(hint)}',
    ].join(),
].join('\n');

/// The state of `LambdaRuntime.serve`: the app, its dispatcher, and the socket endpoint of a WebSocket API.
typedef _Served = ({App<Object?, Object?> app, Dispatcher dispatcher, Endpoint<Object?>? socket});
