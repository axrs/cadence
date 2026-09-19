/// A route: an endpoint, and the factory that makes its handler.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/authenticator.dart';

/// Makes the handler of a route from the dependencies [D] of the app.
///
/// The factory is plain and synchronous, and it cannot fail. The result type is `Object` until the `ApiHandler`
/// type exists. Then the result type becomes the handler type.
typedef HandlerFactory<D> = Object Function(D dependencies);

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
  const Route.of(this.endpoint, this.create, {this.authenticator});

  /// The public description of the route.
  final Endpoint<I> endpoint;

  /// Makes the handler for one request.
  final HandlerFactory<D> create;

  /// The authenticator of this route, or `null` for the authenticator of the app. Only the server uses it.
  final Authenticator<D>? authenticator;

  @override
  String toString() => 'Route(${endpoint.name}, ${endpoint.routeKey})';
}
