/// The runner of the messages and the closes of the sockets.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../effect/effect_settler.dart';
import '../effect/effects.dart';
import '../effect/ulid.dart';
import '../handler/api_handler.dart';
import '../route/route.dart';
import '../telemetry/spans.dart';
import '../trace/decision_trace.dart' show SafetyNet;
import '../trace/span_context.dart';
import '../work/concurrent_update.dart';
import '../work/rollback_actions.dart';
import '../work/unit_of_work.dart';
import '../work/work_options.dart';
import 'connection.dart';
import 'socket_context.dart';
import 'socket_text.dart';

part 'socket_call.dart';

/// Runs the messages and the closes of the open sockets of an [app].
///
/// The adapter gives each text frame to [message], and each close to [close]. Each call is one run of the engine:
///
/// 1. Find the `SocketConnection` in the store.
/// 2. Read the text with the `In` contract of the endpoint.
/// 3. Begin a unit of work, and call `SocketHandler.access`, then `SocketHandler.onMessage`.
/// 4. Commit, and send the effects after the commit.
///
/// Steps 3 and 4 must finish in the `Timeouts.request` of the endpoint. If they do not, the work rolls back, and the
/// client gets `DeadlineExceeded`. The engine cannot stop the handler, but a later call to a store is refused.
///
/// If a step fails, the client gets an `error` message with the problem of the issues, and the socket stays open.
final class SocketRunner<R, D> {
  /// Makes the runner of the [app].
  SocketRunner(this.app);

  /// The app of the socket endpoints.
  final App<R, D> app;

  late final EffectSettler<D> _settler = .new(app.effectRegistry, maxEffects: app.maxEffects);

  /// Reads the [text] of one message to the connection [id], and runs the handler.
  ///
  /// If the runtime has a [deadline] that comes before the timeout of the endpoint, give it. Returns a `Fail` with the
  /// issues that the client got in the `error` message. This method does not throw.
  Future<Checked<void>> message(ConnectionId id, String text, {DateTime? deadline}) async {
    final call = _SocketCall(this, 'message', id, runtime: deadline);
    final found = await call.find();
    final ran = switch (found) {
      Pass(value: final target?) => await call.runMessage(target, text),
      Pass(value: null) => call.notOpen(),
      Fail(:final issues) => Fail<void>(issues),
    };
    if (ran case Fail(:final issues)) await call.sendError(issues);
    return call.finish(ran);
  }

  /// Runs `SocketHandler.onClose` for the connection [id], then removes the connection from the store.
  ///
  /// The [deadline] is the deadline of the runtime, as in [message]. If the connection is not in the store, returns
  /// `Checked.ok`. This method does not throw.
  Future<Checked<void>> close(ConnectionId id, {DateTime? deadline}) async {
    final call = _SocketCall(this, 'close', id, runtime: deadline);
    final ran = switch (await call.find()) {
      Pass(value: final target?) => await call.inWork(target, (handler, ctx) => handler.onClose(ctx)),
      Pass(value: null) => Checked.ok,
      Fail(:final issues) => Fail<void>(issues),
    };
    final removed = await call.remove();
    return call.finish(ran.isPass ? removed : ran);
  }

  @override
  String toString() => 'SocketRunner(${app.routes.where((route) => route.endpoint.isSocket).length} sockets)';
}

Future<Checked<void>> _onMessage(
  SocketHandler<Object?, Object?, Object?> handler,
  SocketContext ctx,
  Object? message,
) async {
  final allowed = await handler.access(message, ctx);
  if (allowed is Fail<void>) return allowed;
  return handler.onMessage(message, ctx);
}
