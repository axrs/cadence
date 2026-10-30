/// The idempotency keys in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

import 'json_data.dart';
import 'pg_pool.dart';

/// An [IdempotencyStore] on the table `cadence_idempotency`, in the transaction of the request.
///
/// - [claim] adds a row in the transaction. A concurrent request with the same key waits on the primary key until
///   the first transaction ends. After a commit, it gets `Replay` or `KeyReused`. After a rollback, it gets `Fresh`.
///   With the isolation `repeatableRead` or `serializable`, it gets a concurrent update, and the engine runs it
///   again.
/// - [complete] writes the stored response in the same row. The commit of the request makes it visible.
/// - [release] removes the row in the transaction. After a rollback, the row is not there, so a release does nothing.
///
/// Make the table before the first request. Delete the old rows with [deleteExpired].
///
/// Make the table with the file `lib/sql/postgres/cadence_idempotency.sql` of this package. Copy the file into the migrations of
/// your service, and apply it with your migration tool, for example Flyway.
final class PgIdempotencyStore implements IdempotencyStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each claim and each completion. The [clock] gives the
  /// end of a lease and of a retention.
  PgIdempotencyStore(this.tx, {Work<Object?>? work, Clock clock = const Clock.system()}) : _work = work, _clock = clock;

  /// The transaction of the work.
  final PgTx tx;

  final Work<Object?>? _work;
  final Clock _clock;

  /// The statements that make the table and its index, if they are not there.
  ///
  /// Use the file `lib/sql/postgres/cadence_idempotency.sql` in a migration. These statements go in a later version.
  static const schema = [
    '''
CREATE TABLE IF NOT EXISTS cadence_idempotency (
  subject text NOT NULL,
  endpoint text NOT NULL,
  key text NOT NULL,
  fingerprint text NOT NULL,
  expires_at timestamptz NOT NULL,
  status integer,
  headers jsonb,
  data jsonb,
  contract text,
  PRIMARY KEY (subject, endpoint, key)
)''',
    'CREATE INDEX IF NOT EXISTS cadence_idempotency_expires_at ON cadence_idempotency (expires_at)',
  ];

  static final _claim = Sql.named('''
INSERT INTO cadence_idempotency AS i (subject, endpoint, key, fingerprint, expires_at)
VALUES (@subject, @endpoint, @key, @fingerprint, @until)
ON CONFLICT (subject, endpoint, key) DO UPDATE
SET fingerprint = EXCLUDED.fingerprint, expires_at = EXCLUDED.expires_at,
    status = NULL, headers = NULL, data = NULL, contract = NULL
WHERE i.expires_at <= @now
RETURNING 1''');

  static final _find = Sql.named('''
SELECT fingerprint, status, headers, data, contract FROM cadence_idempotency
WHERE subject = @subject AND endpoint = @endpoint AND key = @key''');

  static final _complete = Sql.named('''
UPDATE cadence_idempotency
SET expires_at = @until, status = @status, headers = @headers:jsonb, data = @data:jsonb, contract = @contract
WHERE subject = @subject AND endpoint = @endpoint AND key = @key AND expires_at > @now AND status IS NULL
RETURNING 1''');

  static final _release = Sql.named(
    'DELETE FROM cadence_idempotency WHERE subject = @subject AND endpoint = @endpoint AND key = @key',
  );

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc();
    final claimed = await tx.execute(
      _claim,
      parameters: {..._keyOf(key), 'fingerprint': fingerprint, 'until': now.add(lease), 'now': now},
    );
    switch (claimed) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final rows) when rows.isNotEmpty:
        return const Pass(Fresh());
      case Pass():
    }
    // The key has a live row. The row is a claim or a completed request.
    return (await tx.execute(_find, parameters: _keyOf(key))).map((rows) {
      final [stored, status, headers, data, contract] = rows.single;
      if (stored != fingerprint) return const KeyReused();
      if (status == null) return const InProgress();
      return Replay(
        StoredResponse(
          status: status as int,
          headers: _headersOf(headers! as List<Object?>),
          data: data,
          contract: contract as String?,
        ),
      );
    });
  }

  /// Writes the [response] in the row of the claim. If the [key] has no live claim, gives `Fail` with `NotFound`.
  ///
  /// The store keeps the Data as JSON. Thus a timestamp, bytes and a decimal become text, the same as in a JSON
  /// response.
  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final Object? data;
    switch (jsonData(response.data)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        data = value;
    }
    final now = _clock.now().toUtc();
    final completed = await tx.execute(
      _complete,
      parameters: {
        ..._keyOf(key),
        'until': now.add(retention),
        'now': now,
        'status': response.status,
        'headers': [
          for (final MapEntry(key: name, :value) in response.headers.toMap().entries)
            for (final one in value) [name, one],
        ],
        'data': data,
        'contract': response.contract,
      },
    );
    return completed.andThen(
      (rows) => rows.isEmpty ? Fail(Issues.single(NotFound('idempotency claim', key.key))) : Checked.ok,
    );
  }

  /// Removes the row of the [key] in the transaction.
  ///
  /// If the transaction is closed, the method does nothing. The claim went away with the rollback, and a completed
  /// row stays. The work does not refuse a release, because the engine releases a key also after a rollback.
  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async {
    if (tx.closed) return Checked.ok;
    return (await tx.execute(_release, parameters: _keyOf(key))).map((_) {});
  }

  /// Deletes a maximum of [limit] rows whose lease or retention ended, and gives the number of deleted rows.
  ///
  /// Run it in a work of its own, for example in a scheduled job, and commit the work. Call it again while it gives
  /// [limit], so that each transaction stays short. The method does not wait for a row that an open request locked.
  Future<Checked<int>> deleteExpired({int limit = 1000}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final deleted = await tx.execute(
      _deleteExpired,
      parameters: {'now': _clock.now().toUtc(), 'limit': limit},
    );
    return deleted.map((result) => result.affectedRows);
  }

  static final _deleteExpired = Sql.named('''
DELETE FROM cadence_idempotency WHERE (subject, endpoint, key) IN (
  SELECT subject, endpoint, key FROM cadence_idempotency WHERE expires_at <= @now
  LIMIT @limit FOR UPDATE SKIP LOCKED
)''');

  static Map<String, Object?> _keyOf(IdempotencyScopedKey key) => {
    'subject': key.subject,
    'endpoint': key.endpoint,
    'key': key.key,
  };

  /// Makes the headers from the pairs of a row: a name and a value in each pair.
  static Headers _headersOf(List<Object?> pairs) {
    var headers = const Headers.empty();
    for (final pair in pairs) {
      final [name, value] = pair! as List<Object?>;
      headers = headers.add(name! as String, value! as String);
    }
    return headers;
  }
}
