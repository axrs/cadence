/// The decision to commit or to roll back the unit of work of a request.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../handler/request_context.dart';

/// All that the engine knows when the response is decided, before the work commits or rolls back.
final class Settlement {
  /// Makes the settlement of a request.
  const Settlement({required this.status, required this.endpoint, this.issues, this.context});

  /// The status of the response.
  final int status;

  /// The issues of the node that decided the status, or `null` if the response is not a problem.
  final Issues? issues;

  /// The endpoint of the request.
  final Endpoint<Object?> endpoint;

  /// The context of the request, or `null` if the request ended before the engine made the context.
  ///
  /// For example, a request that fails the authentication or the parse has no context.
  final RequestContext? context;

  @override
  String toString() => 'Settlement($status, ${endpoint.name})';
}

/// Decides if the work of a request commits. If the result is `false`, the work rolls back.
typedef CommitWhen = bool Function(Settlement settlement);

/// The usual [CommitWhen] functions.
abstract final class Commit {
  /// Commits if the status is less than [status]. `Commit.statusBelow(400)` is the default of the app.
  static CommitWhen statusBelow(int status) =>
      (settlement) => settlement.status < status;

  /// Commits each request.
  ///
  /// If the commit fails, the response is still a `500`, and nothing is kept.
  static CommitWhen always() =>
      (settlement) => true;
}
