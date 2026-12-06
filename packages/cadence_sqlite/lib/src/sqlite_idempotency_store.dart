/// The idempotency keys in a SQLite table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_connection.dart';
import 'sqlite_tx.dart';

/// An [IdempotencyStore] on the table `cadence_idempotency`, in the transaction of the request.
///
/// - [claim] adds a row in the transaction. The writes of SQLite go one after the other, so a request with the same
///   key begins after the first request commits or rolls back. After a commit, it gets `Replay` or `KeyReused`.
///   After a rollback, it gets `Fresh`.
/// - [complete] writes the stored response in the same row. The commit of the request makes it visible.
/// - [release] removes the row in the transaction. After a rollback, the row is not there, so a release does nothing.
///
/// The store writes, so use it only in a work that writes. Delete the old rows with [purge].
///
/// Make the table with the file `lib/sql/sqlite/cadence_idempotency.sql` of this package. Copy the file into the
/// migrations of your service, and apply it with your migration tool, for example Flyway. The table keeps each time
/// in microseconds since 1970 in UTC. If the table came from version 0.3.0 or earlier, apply
/// `lib/sql/sqlite/cadence_idempotency_microseconds.sql` one time.
final class SqliteIdempotencyStore implements IdempotencyStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each claim and each completion. The [clock] gives the
  /// end of a lease and of a retention.
  const SqliteIdempotencyStore(this.tx, {Work<Object?>? work, Clock clock = const Clock.system()})
    : _work = work,
      _clock = clock;

  /// The transaction of the work.
  final SqliteTx tx;

  final Work<Object?>? _work;
  final Clock _clock;

  // The parameters: ?1 subject, ?2 endpoint, ?3 key, then the values of each statement.
  static const _claim = '''
INSERT INTO cadence_idempotency (subject, endpoint, key, fingerprint, expires_at)
VALUES (?1, ?2, ?3, ?4, ?5)
ON CONFLICT (subject, endpoint, key) DO UPDATE
SET fingerprint = excluded.fingerprint, expires_at = excluded.expires_at,
    status = NULL, headers = NULL, data = NULL, contract = NULL
WHERE cadence_idempotency.expires_at <= ?6
RETURNING 1 AS claimed''';

  static const _find = '''
SELECT fingerprint, status, headers, data, contract FROM cadence_idempotency
WHERE subject = ?1 AND endpoint = ?2 AND key = ?3''';

  static const _complete = '''
UPDATE cadence_idempotency
SET expires_at = ?4, status = ?5, headers = ?6, data = ?7, contract = ?8
WHERE subject = ?1 AND endpoint = ?2 AND key = ?3 AND expires_at > ?9 AND status IS NULL
RETURNING 1 AS completed''';

  static const _release = 'DELETE FROM cadence_idempotency WHERE subject = ?1 AND endpoint = ?2 AND key = ?3';

  static const _purge = '''
DELETE FROM cadence_idempotency WHERE rowid IN (
  SELECT rowid FROM cadence_idempotency WHERE expires_at <= ?1 LIMIT ?2
)''';

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc();
    final claimed = await tx.execute(_claim, parameters: [..._keyOf(key), fingerprint, _us(now.add(lease)), _us(now)]);
    switch (claimed) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: SqliteResult(:final rows)) when rows.isNotEmpty:
        return const Pass(Fresh());
      case Pass():
    }
    // The key has a live row. The row is a claim or a completed request.
    return (await tx.execute(
      _find,
      parameters: _keyOf(key),
    )).map((result) => _claimOf(fingerprint, result.rows.firstOrNull));
  }

  /// Writes the [response] in the row of the claim. If the [key] has no live claim, gives `Fail` with `NotFound`.
  ///
  /// The store keeps the Data as JSON text. Thus a timestamp, bytes and a decimal become text, the same as in a
  /// JSON response.
  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final String data;
    switch (StoredData.toText(response.data)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        data = value;
    }
    final now = _clock.now().toUtc();
    final completed = await tx.execute(
      _complete,
      parameters: [..._keyOf(key), _us(now.add(retention)), ..._responseRow(data, response), _us(now)],
    );
    return completed.andThen(
      (result) => result.rows.isEmpty ? Fail(Issues.single(NotFound('idempotency claim', id: key.key))) : Checked.ok,
    );
  }

  /// Removes the row of the [key] in the transaction.
  ///
  /// If the transaction is closed, the method does nothing. The claim went away with the rollback, and a completed
  /// row stays. The work does not refuse a release, because the engine releases a key also after a rollback.
  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async {
    if (tx.closed) return Checked.ok;
    return switch (await tx.execute(_release, parameters: _keyOf(key))) {
      Fail(:final issues) => Fail(issues),
      Pass() => Checked.ok,
    };
  }

  /// Deletes a maximum of [limit] rows whose lease or retention ended at [now], and gives the number of deleted rows.
  ///
  /// Run it in a work of its own that writes, for example in a scheduled job, and commit the work. Call it again
  /// while it gives [limit]. Thus each transaction stays short, and the other writes do not wait long.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<int>> purge({required DateTime now, int limit = 1000}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final deleted = await tx.execute(_purge, parameters: [_us(now), limit]);
    return deleted.map((result) => result.updatedRows);
  }

  static List<Object?> _keyOf(IdempotencyScopedKey key) => [key.subject, key.endpoint, key.key];

  static int _us(DateTime time) => time.toUtc().microsecondsSinceEpoch;

  /// Gives the parameters of the statement `_complete` for the [response], with its [data] as JSON text.
  static List<Object?> _responseRow(String data, StoredResponse response) => [
    response.status,
    StoredData.toText(StoredResponse.headersToJson(response.headers)).valueOrNull,
    data,
    response.contract,
  ];

  /// Gives the claim on a key from its live [row].
  static IdempotencyClaim _claimOf(String fingerprint, Map<String, Object?>? row) => IdempotencyClaim.ofStored(
    fingerprint: fingerprint,
    storedFingerprint: row?['fingerprint'],
    response: _responseOf(row ?? const {}),
  );

  /// Gives the stored response of the [row], or `null` if the row is still a claim.
  static StoredResponse? _responseOf(Map<String, Object?> row) => switch (row['status']) {
    final int status => .new(
      status: status,
      headers: StoredResponse.headersFromJson(StoredData.fromText(row['headers'])),
      data: StoredData.fromText(row['data']),
      contract: row['contract'] as String?,
    ),
    _ => null,
  };

  @override
  String toString() => 'SqliteIdempotencyStore($tx)';
}
