/// The sample of the browser sessions on SQLite, in the transaction of the request.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

// #docregion sessions
/// The root of the portal: the database, and the sessions on the database.
typedef PortalRoot = ({SqliteDatabase database, Sessions sessions});

/// The dependencies of a request: the sessions in the transaction of the request, and the transaction.
typedef PortalDeps = ({Sessions sessions, SqliteTx? tx});

/// Builds the portal on the SQLite [database].
///
/// The sessions of each request, and the authenticator, use the transaction of the request. Thus a sign-in, a
/// sign-out and a touch do not wait for the write connection that the request holds.
Checked<App<PortalRoot, PortalDeps>> buildPortal(SqliteDatabase database, List<Route<Object?, PortalDeps>> routes) {
  final sessions = Sessions(store: SqliteSessionStore(database));
  return App.build(
    routes: routes,
    root: (database: database, sessions: sessions),
    authenticator: sessions.authenticator(storeOf: (deps) => deps.sessions.store),
    work: SqliteUnitOfWork(
      database: (root) => root.database,
      bind: (root, tx, work) => (sessions: root.sessions.withStore(SqliteSessionStore(root.database, tx: tx)), tx: tx),
      unbound: (root) => (sessions: root.sessions, tx: null),
    ),
  );
}
// #enddocregion sessions
