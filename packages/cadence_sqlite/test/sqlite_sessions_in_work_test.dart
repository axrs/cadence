import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The root of the test app: the database, and the sessions on the database.
typedef _Root = ({SqliteDatabase database, Sessions sessions});

/// The deps of a request: the sessions in the transaction of the request, and the transaction.
typedef _Deps = ({Sessions sessions, SqliteTx? tx});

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

const _me = Endpoint.get(
  '/me',
  name: 'GetMe',
  incoming: _incoming,
  authentication: .required,
  responses: {204: ResponseSpec.empty()},
);

/// The longest time of a request in these tests. A write that waits for the write connection takes 5 s.
const _atOnce = Duration(seconds: 1);

void main() {
  late Directory dir;
  late SqliteDatabase db;
  late MkClock clock;
  late MkApp<_Deps> app;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_sessions_in_work_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script(File('lib/sql/sqlite/cadence_sessions.sql').readAsStringSync());
    await db.writer.script('CREATE TABLE items (name TEXT NOT NULL)');
    clock = MkClock(DateTime.utc(2026, 12, 16, 9));
    app = MkApp.of(_build(db, clock), clock: clock);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  // Sends the [request], and checks that the response came at once. Gives the response.
  Future<MkResponse> sendAtOnce(MkRequest request) async {
    final watch = Stopwatch()..start();
    final response = await app.send(request);
    expect(watch.elapsed, lessThan(_atOnce), reason: 'The request waited for the write connection.');
    return response;
  }

  Future<String> signIn() async => _idOf(await sendAtOnce(MkRequest.post('/sign-in')));

  Future<int> count(String table) async =>
      (await db.read('SELECT COUNT(*) AS n FROM $table')).valueOrNull!.rows.single['n']! as int;

  test('a sign-in in a work that writes passes at once', () async {
    await signIn();
    expect(await count('cadence_sessions'), 1);
  });

  test('after touchInterval, a write of a signed-in user passes at once, and the touch is stored', () async {
    final id = await signIn();
    clock.advance(const Duration(minutes: 2));
    expect(await sendAtOnce(MkRequest.post('/items').cookie('__Host-session', id)), hasStatus(204));
    final session = (await SqliteSessionStore(db).find(Session.hashOf(id), now: clock.now())).valueOrNull!;
    expect(session.touchedAt, clock.now());
    expect(await count('items'), 1);
  });

  test('after touchInterval, a read of a signed-in user passes at once while another work holds the writer', () async {
    final id = await signIn();
    clock.advance(const Duration(minutes: 2));
    final held = (await SqliteTx.begin(
      db,
      const WorkOptions(readOnly: false),
      queueTimeout: const Duration(seconds: 5),
    )).valueOrNull!;
    addTearDown(held.rollback);
    // The writer is held, so a touch in a work of its own would wait 5 s and fail.
    expect(await held.execute('INSERT INTO items (name) VALUES (?)', parameters: ['held']), isPass());
    expect(await sendAtOnce(MkRequest.get('/me').cookie('__Host-session', id)), hasStatus(204));
  });

  test('a sign-out in a work that writes passes at once, and removes the session', () async {
    final id = await signIn();
    expect(await sendAtOnce(MkRequest.post('/sign-out').cookie('__Host-session', id)), hasStatus(204));
    expect(await count('cadence_sessions'), 0);
    expect(await sendAtOnce(MkRequest.post('/items').cookie('__Host-session', id)), hasStatus(401));
  });
}

/// Makes the app on [db]. Each request that writes gets the sessions in its transaction.
App<_Root, _Deps> _build(SqliteDatabase db, Clock clock) {
  final sessions = Sessions(store: SqliteSessionStore(db), clock: clock);
  return App.build<_Root, _Deps>(
    routes: [
      const Route.of(_signIn, _SignIn.new),
      const Route.of(_addItem, _AddItem.new),
      const Route.of(_signOut, _SignOut.new),
      const Route.of(_me, _Me.new),
    ],
    root: (database: db, sessions: sessions),
    authenticator: sessions.authenticator(storeOf: (deps) => deps.sessions.store),
    work: SqliteUnitOfWork(
      database: (root) => root.database,
      bind: (root, tx, work) => (sessions: root.sessions.withStore(SqliteSessionStore(root.database, tx: tx)), tx: tx),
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
    await deps.tx!.execute('INSERT INTO items (name) VALUES (?)', parameters: ['an item']),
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

/// Answers `204` to a signed-in user.
final class _Me extends ActionHandler<int> {
  const _Me(this.deps);

  final _Deps deps;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async => const Reply.noContent();
}
