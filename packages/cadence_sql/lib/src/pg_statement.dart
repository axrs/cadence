/// One statement of a store, in the transaction of a request or in a transaction of its own. The package does not
/// export this library.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

import 'pg_pool.dart';

/// Runs one [statement] in the transaction of the [store], if it is open and does not only read. Else runs it in a transaction of its own
/// from the pool. This function does not throw.
///
/// A transaction of its own waits a maximum of `PgPool.acquireTimeout` for a connection, and then gives
/// `Unavailable`. An error of Postgres gives `UpstreamFailed`. If [conflict] gives an issue for an error, the result
/// has that issue in place of `UpstreamFailed`.
Future<Checked<Result>> runStatement(
  ({PgPool pool, PgTx? tx}) store,
  Sql statement,
  Map<String, Object?> parameters, {
  Issue? Function(ServerException error)? conflict,
}) async {
  final ran = switch (_open(store.tx)) {
    final tx? => await tx.execute(statement, parameters: parameters),
    null => await _alone(store.pool, statement, parameters),
  };
  return ran.mapIssues((issues) => _storeIssues(conflict, issues));
}

/// The [tx], if it is open and does not only read. Else `null`.
PgTx? _open(PgTx? tx) => switch (tx) {
  final tx? when !tx.closed && tx.options.readOnly != true => tx,
  _ => null,
};

/// Runs one statement in a transaction of its own, which waits for a connection of the [pool].
Future<Checked<Result>> _alone(PgPool pool, Sql statement, Map<String, Object?> parameters) async {
  switch (await pool.begin(const WorkOptions(), lazy: false)) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(value: final alone):
      final ran = await alone.execute(statement, parameters: parameters);
      final ended = ran is Pass ? await alone.commit() : await alone.rollback();
      return ended.andThen((_) => ran);
  }
}

/// Changes each error of a statement into an issue of the store. The issues of the pool, for example `Unavailable`,
/// stay as they are.
Issues _storeIssues(Issue? Function(ServerException error)? conflict, Issues issues) {
  final [first, ...rest] = [for (final issue in issues) _storeIssue(conflict, issue)];
  return Issues.of(first, rest: rest);
}

Issue _storeIssue(Issue? Function(ServerException error)? conflict, Issue issue) => switch (issue.kind) {
  Unexpected(:final ServerException error) when conflict?.call(error) != null => conflict!(error)!,
  Unexpected(:final error) => Issue(UpstreamFailed('postgres', cause: error)),
  _ => issue,
};
