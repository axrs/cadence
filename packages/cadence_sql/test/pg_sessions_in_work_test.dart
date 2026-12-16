@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

/// The root of the test app: the pool, and the sessions on the pool.
typedef _Root = ({PgPool pool, Sessions sessions});

/// The deps of a request: the sessions, and the transaction of the request.
typedef _Deps = ({Sessions sessions, PgTx? tx});

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

const _incoming = RequestContract(name: 'IncomingNothing', read: _readNothing);

const _signIn = Endpoint.post(
  '/sign-in',
  name: 'SignIn',
  incoming: _incoming,
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

const _addItem = Endpoint.post(
  '/items',
  name: 'AddItem',
  incoming: _incoming,
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

const _signOut = Endpoint.post(
  '/sign-out',
  name: 'SignOut',
  incoming: _incoming,
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;
    late MkClock clock;
    late MkApp<_Deps> app;

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_sessions.sql']);
      await pool.pool.execute('CREATE TABLE items (name text NOT NULL)');
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });

    setUp(() async {
      await pool.pool.execute('TRUNCATE cadence_sessions, items');
      clock = MkClock(DateTime.utc(2026, 12, 16, 9));
      app = MkApp.of(_build(pool, clock), clock: clock);
    });

    Future<String> signIn() async => _idOf(await app.send(MkRequest.post('/sign-in')));

    Future<int> count(String table) async =>
        (await pool.pool.execute('SELECT count(*) FROM $table')).single.single! as int;

    test('a sign-in in a work that writes passes', () async {
      await signIn();
      expect(await count('cadence_sessions'), 1);
    });

    test('after touchInterval, a write of a signed-in user passes, and the touch is stored', () async {
      final id = await signIn();
      clock.advance(const Duration(minutes: 2));
      expect(await app.send(MkRequest.post('/items').cookie('__Host-session', id)), hasStatus(204));
      final session = (await PgSessionStore(pool).find(Session.hashOf(id), now: clock.now())).valueOrNull!;
      expect(session.touchedAt, clock.now());
      expect(await count('items'), 1);
    });

    test('a sign-out in a work that writes passes, and removes the session', () async {
      final id = await signIn();
      expect(await app.send(MkRequest.post('/sign-out').cookie('__Host-session', id)), hasStatus(204));
      expect(await count('cadence_sessions'), 0);
      expect(await app.send(MkRequest.post('/items').cookie('__Host-session', id)), hasStatus(401));
    });
  });
}

/// Makes the app on [pool]. The sessions use the pool, not the transaction of the request. Postgres has more than one
/// write connection, so a write of a session does not wait for the request.
App<_Root, _Deps> _build(PgPool pool, Clock clock) {
  final sessions = Sessions(store: PgSessionStore(pool), clock: clock);
  return App.build<_Root, _Deps>(
    routes: [
      const Route.of(_signIn, _SignIn.new),
      const Route.of(_addItem, _AddItem.new),
      const Route.of(_signOut, _SignOut.new),
    ],
    root: (pool: pool, sessions: sessions),
    authenticator: sessions.authenticator(),
    work: PgUnitOfWork(
      begin: (root, options) => root.pool.begin(options),
      bind: (root, tx, work) => (sessions: root.sessions, tx: tx),
      commit: (tx) => tx.commit(),
      rollback: (tx) => tx.rollback(),
      unbound: (root) => (sessions: root.sessions, tx: null),
    ),
  ).valueOrNull!;
}

/// Gives the id in the `Set-Cookie` header of [response].
String _idOf(MkResponse response) {
  final header = response.headers.first('set-cookie')!;
  return header.substring(header.indexOf('=') + 1, header.indexOf(';'));
}

/// Starts a session, and sets its cookie.
final class _SignIn extends ActionHandler<int> {
  const _SignIn(this.deps);

  final _Deps deps;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async => Reply.from(
    await deps.sessions.start('usr_1', replacing: ctx.identity),
    (started) => const Reply.noContent().cookie(started.cookie),
  );
}

/// Adds a row to the table `items` in the transaction of the request.
final class _AddItem extends ActionHandler<int> {
  const _AddItem(this.deps);

  final _Deps deps;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async => Reply.from(
    await deps.tx!.execute('INSERT INTO items (name) VALUES (\$1)', parameters: ['an item']),
    (_) => const Reply.noContent(),
  );
}

/// Ends the session, and removes its cookie.
final class _SignOut extends ActionHandler<int> {
  const _SignOut(this.deps);

  final _Deps deps;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async =>
      Reply.from(await deps.sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}
