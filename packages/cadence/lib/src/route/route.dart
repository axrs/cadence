/// A route: an endpoint, and the factory that makes its handler.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Makes the handler of a route from the dependencies [D] of the app.
///
/// The factory is plain and synchronous, and it cannot fail. The result type is `Object` until the `ApiHandler`
/// type exists. Then the result type becomes the handler type.
typedef HandlerFactory<D> = Object Function(D dependencies);

/// A route of an app: the public [endpoint], and the [create] factory for the handler.
///
/// The type [I] is the incoming value of the endpoint. The type [D] is the dependency type of the app.
///
/// ```dart
/// Route.of(getProduct, (deps) => GetProductHandler(deps.products));
/// ```
final class Route<I, D> {
  /// Makes the route for the [endpoint] with the factory [create].
  const Route.of(this.endpoint, this.create);

  /// The public description of the route.
  final Endpoint<I> endpoint;

  /// Makes the handler for one request.
  final HandlerFactory<D> create;

  @override
  String toString() => 'Route(${endpoint.name}, ${endpoint.routeKey})';
}
