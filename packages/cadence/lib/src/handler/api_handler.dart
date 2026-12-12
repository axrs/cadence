/// The handlers: the code of an app that answers the requests of one endpoint.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../reply/reply.dart';
import '../socket/socket_context.dart';
import 'lookup.dart';
import 'request_context.dart';

/// The handler of an endpoint. [I] is the incoming value that the contract of the endpoint parses.
///
/// The class is sealed, so the engine can examine each kind of handler. An app extends [ActionHandler],
/// [ResourceHandler] or [SocketHandler].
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
  ///
  /// If the caller cannot do the request, give a `Fail`. The engine then sends `403`, or `404` for a `NotFound` kind.
  FutureOr<Checked<void>> ensureAuthorized(I incoming, RequestContext ctx) => Checked.ok;

  /// Checks that the caller paid for this feature. The default passes. Do not throw.
  ///
  /// If the caller did not pay, give a `Fail`. The engine then sends `402`.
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
abstract base class ActionHandler<I> extends ApiHandler<I> {
  /// Makes the handler.
  const ActionHandler();

  /// Answers the request with a [Reply]. The incoming value comes first, and the context second.
  ///
  /// Do not throw. Give a `Reject` for a failure. If the method throws, the safety net gives `500`.
  Future<Reply> handle(I incoming, RequestContext ctx);
}

/// A handler for one addressable resource. It adds the RETRIEVE phase to the decision diagram.
///
/// The engine calls the methods in this sequence:
///
/// 1. [load] finds the resource. See `Lookup`.
/// 2. If the resource is there, [ensureAuthorizedFor] checks the caller against the resource. A `Fail` gives `403`,
///    or `404` for a `NotFound` kind.
/// 3. [handleFound] makes the reply for the resource. If the reply is a success, the response gets the [etag] and
///    the [lastModified] of the resource. If the reply has its own headers for them, the reply keeps them.
/// 4. If the resource is not there and the `Lookup` has no kind, [handleMissing] makes the reply.
///
/// Do not throw from these methods. Return a `Lookup.failed` or a `Reply.fail` instead.
abstract base class ResourceHandler<I, R> extends ApiHandler<I> {
  /// Makes the handler.
  const ResourceHandler();

  /// Finds the resource of the request.
  Future<Lookup<R>> load(I incoming, RequestContext ctx);

  /// Checks that the caller can use the [resource]. The default gives `Pass`.
  ///
  /// If the caller cannot use the [resource], give a `Fail`. The engine then sends `403`, or `404` for a `NotFound` kind.
  FutureOr<Checked<void>> ensureAuthorizedFor(I incoming, R resource, RequestContext ctx) => Checked.ok;

  /// The entity tag of the [resource] for the `ETag` header, or `null` if the resource has no entity tag.
  ///
  /// Give the full entity tag with its quotes, for example `"prd_1.3"`, or `W/"prd_1.3"` for a weak tag. Change the
  /// tag each time that the representation of the resource changes, for example with the version of the row.
  String? etag(R resource) => null;

  /// The time of the last change of the [resource] for the `Last-Modified` header, or `null` if it is not known.
  ///
  /// The header has no fractions of a second.
  DateTime? lastModified(R resource) => null;

  /// Makes the reply for the [resource] that [load] found.
  Future<Reply> handleFound(I incoming, R resource, RequestContext ctx);

  /// Makes the reply if [load] gave `Lookup.missing` with no kind. The default gives `404` with
  /// `NotFound('resource')`.
  ///
  /// Override this method to make the resource, for example for a `PUT` that creates.
  Future<Reply> handleMissing(I incoming, RequestContext ctx) async => Reply.fail(const NotFound('resource'));
}

/// A handler for a WebSocket endpoint of `Endpoint.socket`.
///
/// [I] is the incoming value of the open request. [In] is a message of the client, and [Out] is a message of the
/// server. The engine runs the open, each message and the close each in its own unit of work. Thus the handler keeps
/// no state in memory. It keeps the state of a connection in the Data that [onOpen] gives.
///
/// The open goes through the decision diagram. The gates [ensureAuthorized] and [ensurePaid] run before [onOpen].
abstract base class SocketHandler<I, In, Out> extends ApiHandler<I> {
  /// Makes the handler.
  const SocketHandler();

  /// Accepts or refuses the open of a socket. The default accepts, with no Data.
  ///
  /// The method runs in the work of the open request. `ctx.connectionId` is the id of the new connection, so the
  /// method can record a first message. A `Pass` gives the Data that the engine keeps with the connection. A `Fail`
  /// gives the normal problem response, and the client gets no socket. Do not throw.
  Future<Checked<Map<String, Object?>>> onOpen(I incoming, RequestContext ctx) async => const Pass({});

  /// Accepts or refuses one [message] before [onMessage]. The default accepts each message.
  ///
  /// The open checked the identity and the access of the endpoint once. Use this method for a check on each message,
  /// for example the permission to write to a room. A `Fail` sends an `error` message with the issues, and [onMessage]
  /// does not run. The socket stays open. Do not throw.
  Future<Checked<void>> access(In message, SocketContext ctx) async => Checked.ok;

  /// Handles one [message] from the client.
  ///
  /// The method runs in its own unit of work. Record each answer with `ctx.effects.send`. A `Fail` sends an `error`
  /// message with the issues, and the engine commits nothing. The socket stays open. Do not throw.
  Future<Checked<void>> onMessage(In message, SocketContext ctx);

  /// Handles the close of the socket. The default does nothing.
  ///
  /// The method runs in its own unit of work, after the client or the server closed the socket. Then the engine
  /// removes the connection from the store. Do not throw.
  Future<Checked<void>> onClose(SocketContext ctx) async => Checked.ok;
}
