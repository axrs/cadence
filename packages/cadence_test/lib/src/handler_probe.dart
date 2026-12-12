/// A test of one handler, with no routes of an app.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'mk_app.dart';
import 'mk_authenticator.dart';
import 'mk_logger.dart';
import 'mk_request.dart';
import 'mk_response.dart';

/// A test of one [handler] for its [endpoint].
///
/// - [send] sends a request through the full engine, with one route. Strict mode applies, as in `MkApp`.
/// - [run] calls the handler with an incoming value. It does not parse a request, and it does not call the gates.
///
/// ```dart
/// final probe = HandlerProbe(getProduct, GetProductHandler(store));
/// expect(await probe.send(MkRequest.get('/products/prd_1')), hasStatus(200));
/// final reply = await probe.run('prd_1');
/// ```
final class HandlerProbe<I> {
  /// Makes the probe for the [handler] of the [endpoint].
  ///
  /// The default [authenticator] makes each caller anonymous. If the build of the app fails, the test fails. If
  /// [strict] is `false`, [send] does not do the checks of strict mode.
  HandlerProbe(
    this.endpoint,
    this.handler, {
    Authenticator<Object?>? authenticator,
    CodecRegistry? codecs,
    bool strict = true,
  }) : app = MkApp(
         routes: [Route<I, Object?>.of(endpoint, (_) => handler)],
         deps: null,
         authenticator: authenticator ?? MkAuthenticator.anonymous(),
         codecs: codecs,
         strict: strict,
       );

  /// The endpoint of the [handler].
  final Endpoint<I> endpoint;

  /// The handler that the probe tests.
  final ApiHandler<I> handler;

  /// The app with one route, which [send] uses.
  final MkApp<Object?> app;

  var _runs = 0;

  /// The context of the last [run], or `null` before the first run. It has the effects that the handler recorded.
  RequestContext? get lastContext => _lastContext;
  RequestContext? _lastContext;

  /// The lines that the handler wrote with `ctx.logger` in each [run]. Each line has the `requestId` of its run.
  final logs = MkLogger();

  /// Sends the [request] through the engine, as `MkApp.send` does.
  Future<MkResponse> send(MkRequest request) => app.send(request);

  /// Calls the [handler] with the [incoming] value, and gives its reply.
  ///
  /// For an `ActionHandler`, [run] calls `handle`. For a `ResourceHandler`, [run] calls `load`, and then
  /// `handleFound` or `handleMissing` as the engine does. Each other `Lookup` gives the reply of the engine, for
  /// example `Reply.moved` or `Reply.fail` with `Gone`. [run] does not call `ensureAuthorizedFor`. For a
  /// `SocketHandler`, [run] calls `onOpen`: a `Pass` gives `101`, and a `Fail` gives the rejection.
  ///
  /// The context has the [identity] and the [headers]. Its request id is `run_1`, `run_2` and so on. The context
  /// has no trace, and the probe keeps it in [lastContext].
  Future<Reply> run(I incoming, {Identity? identity, Headers headers = const Headers.empty()}) {
    final requestId = 'run_${++_runs}';
    final ctx = RequestContext(
      requestId: RequestId(requestId),
      endpoint: endpoint,
      identity: identity,
      headers: headers,
      logger: logs.logger.child({'requestId': requestId, 'endpoint': endpoint.name}),
    );
    _lastContext = ctx;
    return switch (handler) {
      final ActionHandler<I> action => action.handle(incoming, ctx),
      final ResourceHandler<Object?, Object?> resource => _retrieve(resource, incoming, ctx),
      final SocketHandler<Object?, Object?, Object?> socket => _open(socket, incoming, ctx),
    };
  }

  static Future<Reply> _open(
    SocketHandler<Object?, Object?, Object?> handler,
    Object? incoming,
    RequestContext ctx,
  ) async => switch (await handler.onOpen(incoming, ctx)) {
    Pass() => Reply.status(101, Payload.empty),
    Fail(:final issues) => Reply.reject(issues),
  };

  static Future<Reply> _retrieve(
    ResourceHandler<Object?, Object?> handler,
    Object? incoming,
    RequestContext ctx,
  ) async => switch (await handler.load(incoming, ctx)) {
    Found(:final value) => await handler.handleFound(incoming, value, ctx),
    Missing(:final kind?) => Reply.fail(kind),
    Missing() => await handler.handleMissing(incoming, ctx),
    Moved(:final to, :final permanent, :final preserveMethod) => Reply.moved(
      to,
      permanent: permanent,
      preserveMethod: preserveMethod,
    ),
    GoneLookup(:final kind) => Reply.fail(kind ?? const Gone('resource')),
    LookupFailed(:final issues) => Reply.reject(issues),
  };

  @override
  String toString() => 'HandlerProbe(${endpoint.name}, ${handler.runtimeType})';
}
