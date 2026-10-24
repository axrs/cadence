/// An example of `cadence_sql`: one Postgres transaction for each request.
///
/// Run it with `dart run example/example.dart`. Give the database in `DATABASE_URL`, for example
/// `postgres://notes:secret@localhost:5432/notes`. The example makes the table `notes` if it does not exist, and
/// sends one request to the app with no server. An adapter, for example `cadence_shelf`, serves the same app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' as pg;

/// The root of the app: the pool of connections.
final class NotesRoot {
  /// Makes the root with the [pool].
  const NotesRoot(this.pool);

  /// The pool of Postgres connections.
  final PgPool pool;
}

/// The dependencies of one request: the transaction of the request.
final class NotesDeps {
  /// Makes the dependencies in the transaction [tx].
  const NotesDeps(this.tx, this.work);

  /// The transaction of the request.
  final PgTx tx;

  /// The work of the request. Check it before each statement.
  final Work<NotesDeps> work;

  /// Counts the notes in the transaction of the request.
  Future<Checked<int>> countNotes() async {
    if (work.check() case Fail(:final issues)) return Fail(issues);
    final result = await tx.execute('SELECT count(*) FROM notes');
    return result.map((rows) => rows.single.single! as int);
  }
}

/// The unit of work: `begin` takes a connection only when the handler runs a statement.
final notesWork = SqlUnitOfWork<NotesRoot, NotesDeps, PgTx>(
  begin: (root, options) => root.pool.begin(options),
  bind: (root, tx, work) => NotesDeps(tx, work),
  commit: (tx) => tx.commit(),
  rollback: (tx) => tx.rollback(),
);

/// The number of notes.
const _count = Contract<int>(name: 'NoteCount', schema: ObjectRule(_readCount), toData: _countData);

Checked<int> _readCount(ObjectReader f) {
  final count = f.required('count', const Integer(min: 0));
  return f.build(() => count());
}

Object? _countData(int count) => {'count': count};

Checked<void> _readNothing(RequestReader r) => r.build(() {});

/// `GET /notes:count`: the number of notes.
const countNotes = Endpoint<void>.get(
  '/notes:count',
  name: 'CountNotes',
  incoming: RequestContract(name: 'IncomingCountNotes', read: _readNothing),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.of(_count)},
);

/// Counts the notes. If the database fails, the reply is the `Fail`, for example `503` with `Retry-After`.
final class CountNotesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const CountNotesHandler(this.deps);

  /// The dependencies of the request.
  final NotesDeps deps;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => switch (await deps.countNotes()) {
    Pass(:final value) => Reply.ok(_count.of(value)),
    Fail(:final issues) => Reply.reject(issues),
  };
}

/// Builds the app on the [pool]. `App.build` does no I/O, so the pool has no connection yet.
Checked<App<NotesRoot, NotesDeps>> buildApp(PgPool pool) => App.build<NotesRoot, NotesDeps>(
  routes: const [Route<void, NotesDeps>.of(countNotes, CountNotesHandler.new)],
  root: NotesRoot(pool),
  work: notesWork,
);

/// Makes the table of the example, if it does not exist.
Future<void> migrate(PgPool pool) => pool.pool.execute('CREATE TABLE IF NOT EXISTS notes (id text PRIMARY KEY)');

Future<void> main() async {
  final url = Uri.parse(Platform.environment['DATABASE_URL'] ?? 'postgres://notes:notes@localhost:5432/notes');
  final pool = PgPool.endpoint(
    pg.Endpoint(
      host: url.host,
      port: url.hasPort ? url.port : 5432,
      database: url.pathSegments.first,
      username: Uri.decodeComponent(url.userInfo.split(':').first),
      password: Uri.decodeComponent(url.userInfo.split(':').skip(1).join(':')),
    ),
    // Use `SslMode.disable` only for a database on the local machine.
    sslMode: url.host == 'localhost' ? pg.SslMode.disable : pg.SslMode.require,
  );
  await migrate(pool);
  final app = switch (buildApp(pool)) {
    Pass(:final value) => value,
    Fail(:final issues) => throw StateError('$issues'),
  };
  print(await countOf(app));
  await pool.pool.close();
}

/// Sends `GET /notes:count` to the [app] with no server, and gives the status and the body as text.
Future<String> countOf(App<NotesRoot, NotesDeps> app) async {
  final response = await app.call(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse('/notes:count'),
      headers: Headers.of({'accept': 'application/json'}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: 'req_1', source: 'example'),
    ),
  );
  return '${response.status} ${utf8.decode(response.body.bytes ?? const [])}';
}
