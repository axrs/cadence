/// The handlers: the code of an app that answers the requests of one endpoint.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../reply/reply.dart';
import 'request_context.dart';

/// The handler of an endpoint. [I] is the incoming value that the contract of the endpoint parses.
///
/// The class is sealed, so the engine can examine each kind of handler. An app extends [ActionHandler]. A handler
/// for one resource with a `load` step comes later.
///
/// The engine calls the gates after the incoming contract parsed the request, in this sequence:
///
/// 1. [ensureAuthorized]. A `Fail` gives `403`, or `404` for a `NotFound` kind.
/// 2. [ensurePaid]. A `Fail` gives `402`.
///
/// A caller with no authorization thus does not learn the state of the payment.
sealed class ApiHandler<I> {
  /// Makes the handler.
  const ApiHandler();

  /// Checks that the caller can do this request. The default passes. Do not throw.
  FutureOr<Checked<void>> ensureAuthorized(I incoming, RequestContext ctx) => Checked.ok;

  /// Checks that the caller paid for this feature. The default passes. Do not throw.
  FutureOr<Checked<void>> ensurePaid(I incoming, RequestContext ctx) => Checked.ok;
}

/// A handler for a command, a collection, or each request that is not about one resource.
///
/// ```dart
/// final class CreateRefundHandler extends ActionHandler<IncomingCreateRefund> {
///   const CreateRefundHandler(this.refunds);
///   final RefundStore refunds;
///
///   @override
///   Future<Reply> handle(IncomingCreateRefund incoming, RequestContext ctx) async => …;
/// }
/// ```
abstract class ActionHandler<I> extends ApiHandler<I> {
  /// Makes the handler.
  const ActionHandler();

  /// Answers the request with a [Reply]. The incoming value comes first, and the context second.
  ///
  /// Do not throw. Give a `Reject` for a failure. If the method throws, the safety net gives `500`.
  Future<Reply> handle(I incoming, RequestContext ctx);
}
