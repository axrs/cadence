/// A route: an endpoint, and the factory that makes its handler.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/authenticator.dart';
import '../handler/api_handler.dart';
import '../handler/request_context.dart';
import '../reply/reply.dart';
import '../work/settlement.dart';
import '../work/work_options.dart';

/// Makes the handler for the incoming type [I] from the dependencies [D] of the app.
///
/// The factory is plain and synchronous, and it cannot fail. The dependency injection of the app can fail. If it
/// can, make it fail when the app makes [D], not for each request.
typedef HandlerFactory<I, D> = ApiHandler<I> Function(D dependencies);

/// Answers one request of the incoming type [I] with the [dependencies] of the request.
///
/// The incoming value comes first, the context second and the dependencies third. Do not throw. Give a `Reject` for
/// a failure. If the function throws, the safety net gives `500`.
typedef HandlerFunction<I, D> = Future<Reply> Function(I incoming, RequestContext ctx, D dependencies);

/// A route of an app: the public [endpoint], the [create] factory for the handler, and an optional [authenticator].
///
/// The type [I] is the incoming value of the endpoint. The type [D] is the dependency type of the app.
///
/// ```dart
/// Route.of(getProduct, (deps) => GetProductHandler(deps.products));
/// ```
///
/// For a short handler, give a function with [Route.handle].
final class Route<I, D> {
  /// Makes the route for the [endpoint] with the factory [create].
  ///
  /// If you give an [authenticator], it replaces the authenticator of the app for this route only. For example, a
  /// webhook route uses the authenticator of its provider.
  ///
  /// If you give [commitWhen], it replaces the policy of the app for this route only.
  ///
  /// If you give [work], each option that is not `null` replaces the option of the app for this route only.
  ///
  /// If the route has a safe method and its work must write, give the reason in [writesBecause].
  /// `MethodPolicy.strict` then accepts the route.
  ///
  /// If [hidden] is `true`, the contract snapshot and the OpenAPI document do not have the route.
  ///
  /// If [devOnly] is `true`, the route is for the computer of a developer only. `App.build` fails for such a route
  /// when the environment is production.
  ///
  /// If [neverShed] is `true`, `RequestLimits.inFlight` does not count the requests of the route, and does not
  /// refuse them. Use it for a health check.
  ///
  /// If [allowDotSegments] is `true`, the engine accepts a path with a dot segment, for example `..`, for this route
  /// only. Use it for a route that sends the path to a different system as it is.
  const Route.of(
    this.endpoint,
    HandlerFactory<I, D> create, {
    this.authenticator,
    this.commitWhen,
    this.work,
    this.writesBecause,
    this.hidden = false,
    this.devOnly = false,
    this.neverShed = false,
    this.allowDotSegments = false,
  }) : _factory = create,
       _function = null;

  /// Makes the route for the [endpoint] with the function [handle], which answers each request.
  ///
  /// Use it for a short handler with no gates. For `ensureAuthorized`, `ensurePaid` or a resource with `load`, make
  /// a handler class and use [Route.of]. A route with a top-level or a static function is `const`:
  ///
  /// ```dart
  /// Future<Reply> _getNote(String id, RequestContext ctx, NotesDeps deps) async => …;
  ///
  /// const getNoteRoute = Route.handle(getNote, _getNote);
  /// ```
  ///
  /// The other parameters are the same as for [Route.of].
  const Route.handle(
    this.endpoint,
    HandlerFunction<I, D> handle, {
    this.authenticator,
    this.commitWhen,
    this.work,
    this.writesBecause,
    this.hidden = false,
    this.devOnly = false,
    this.neverShed = false,
    this.allowDotSegments = false,
  }) : _factory = null,
       _function = handle;

  /// The public description of the route.
  final Endpoint<I> endpoint;

  final HandlerFactory<I, D>? _factory;

  final HandlerFunction<I, D>? _function;

  /// Whether the route handles each request with a function, from [Route.handle]. Such a route is an action.
  bool get isFunction => _function != null;

  /// Makes the handler for one request with the [dependencies] of the request.
  ApiHandler<I> create(D dependencies) => switch ((_factory, _function)) {
    (final factory?, _) => factory(dependencies),
    (null, final function?) => _FunctionHandler(function, dependencies),
    // Each constructor sets one of the two functions. Thus this case does not occur.
    (null, null) => _FunctionHandler(_noHandler, dependencies),
  };

  /// The authenticator of this route, or `null` for the authenticator of the app. Only the server uses it.
  final Authenticator<D>? authenticator;

  /// Decides if the work of a request on this route commits, or `null` for the policy of the app. Only the server
  /// uses it.
  final CommitWhen? commitWhen;

  /// The options of the work of this route, or `null` for the options of the app. Only the server uses them.
  final WorkOptions? work;

  /// The reason why the work of this route writes, although the route has a safe method, or `null`.
  ///
  /// `MethodPolicy.strict` fails for a route of a safe method whose work is not read-only, if this value is `null`.
  final String? writesBecause;

  /// Whether the contract snapshot and the OpenAPI document leave out the route, for example the route that serves
  /// the OpenAPI document.
  final bool hidden;

  /// Whether the route is for the computer of a developer only, for example a route of the trace explorer.
  final bool devOnly;

  /// Whether `RequestLimits.inFlight` does not count and does not refuse the requests of the route. The admin routes
  /// and the health checks set it, so that a full process still answers them.
  final bool neverShed;

  /// Whether the engine accepts a path with a dot segment, for example `/files/../admin`, for this route.
  ///
  /// If `false`, the `has_dot_segments` node refuses such a path with `400`. Set it only for a route that does not
  /// use the path to find a file or a different route. `RequestLimits.allowDotSegments` turns the check off for all
  /// routes.
  final bool allowDotSegments;

  @override
  String toString() => 'Route(${endpoint.name}, ${endpoint.routeKey})';
}

Future<Reply> _noHandler(Object? incoming, RequestContext ctx, Object? dependencies) async =>
    Reply.fail(const Unexpected('the route has no handler'));

/// The handler of a route that [Route.handle] made: it gives each request to the function.
final class _FunctionHandler<I, D> extends ActionHandler<I> {
  const _FunctionHandler(this._function, this._dependencies);

  final HandlerFunction<I, D> _function;

  final D _dependencies;

  @override
  Future<Reply> handle(I incoming, RequestContext ctx) => _function(incoming, ctx, _dependencies);
}
