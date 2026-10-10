/// A route: an endpoint, and the factory that makes its handler.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/authenticator.dart';
import '../handler/api_handler.dart';
import '../work/settlement.dart';
import '../work/work_options.dart';

/// Makes the handler for the incoming type [I] from the dependencies [D] of the app.
///
/// The factory is plain and synchronous, and it cannot fail. If the dependency injection of the app can fail, make
/// it fail when the app makes [D], not for each request.
typedef HandlerFactory<I, D> = ApiHandler<I> Function(D dependencies);

/// A route of an app: the public [endpoint], the [create] factory for the handler, and an optional [authenticator].
///
/// The type [I] is the incoming value of the endpoint. The type [D] is the dependency type of the app.
///
/// ```dart
/// Route.of(getProduct, (deps) => GetProductHandler(deps.products));
/// ```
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
  const Route.of(
    this.endpoint,
    this.create, {
    this.authenticator,
    this.commitWhen,
    this.work,
    this.writesBecause,
    this.hidden = false,
    this.devOnly = false,
  });

  /// The public description of the route.
  final Endpoint<I> endpoint;

  /// Makes the handler for one request.
  final HandlerFactory<I, D> create;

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

  @override
  String toString() => 'Route(${endpoint.name}, ${endpoint.routeKey})';
}
