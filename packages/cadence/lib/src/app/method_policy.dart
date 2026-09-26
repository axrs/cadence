/// The rules of an app for the semantics of the HTTP methods.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of an app for the semantics of the HTTP methods. Give the policy to `App.build`.
///
/// The default policy has no rule. [MethodPolicy.strict] keeps the work of each safe method read-only:
///
/// ```dart
/// App.build(routes: routes, root: root, methods: const MethodPolicy.strict());
/// ```
///
/// With the strict policy, `App.build` fails for a route of a safe method whose work has `readOnly: false`. If the
/// route must write, for example to record a view, give `Route.of(writesBecause:)` a reason.
final class MethodPolicy {
  /// Makes the default policy. It has no rule.
  const MethodPolicy() : readOnlySafeMethods = false;

  /// Makes the strict policy. The work of each safe method is read-only.
  const MethodPolicy.strict() : readOnlySafeMethods = true;

  /// The safe methods: `GET`, `HEAD`, `QUERY` and `OPTIONS`. A request of a safe method does not change the state
  /// of the server.
  static const safeMethods = {HttpMethod.get, HttpMethod.head, HttpMethod.query, HttpMethod.options};

  /// Whether `App.build` fails for a route of a safe method whose work is not read-only.
  final bool readOnlySafeMethods;

  @override
  String toString() => readOnlySafeMethods ? 'MethodPolicy.strict()' : 'MethodPolicy()';
}
