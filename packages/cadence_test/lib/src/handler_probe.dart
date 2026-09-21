/// A test of one handler, with no routes of an app.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'mk_app.dart';
import 'mk_authenticator.dart';
import 'mk_request.dart';
import 'mk_response.dart';

/// A test of one [handler] for its [endpoint].
///
/// - [send] sends a request through the full engine, with one route. Strict mode applies, as in `MkApp`.
/// - [run] calls `handle` with an incoming value. It does not parse a request, and it does not call the gates.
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
  }) : app = MkApp<Object?>(
         routes: [Route<I, Object?>.of(endpoint, (_) => handler)],
         dependencies: null,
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
  RequestContext? lastContext;

  /// Sends the [request] through the engine, as `MkApp.send` does.
  Future<MkResponse> send(MkRequest request) => app.send(request);

  /// Calls `handle` of the [handler] with the [incoming] value, and gives its reply.
  ///
  /// The context has the [identity] and the [headers]. Its request id is `run_1`, `run_2` and so on. The context
  /// has no trace, and the probe keeps it in [lastContext].
  Future<Reply> run(I incoming, {Identity? identity, Headers headers = const Headers.empty()}) {
    final ctx = RequestContext(requestId: 'run_${++_runs}', endpoint: endpoint, identity: identity, headers: headers);
    lastContext = ctx;
    return switch (handler) {
      final ActionHandler<I> action => action.handle(incoming, ctx),
    };
  }

  @override
  String toString() => 'HandlerProbe(${endpoint.name}, $handler)';
}
