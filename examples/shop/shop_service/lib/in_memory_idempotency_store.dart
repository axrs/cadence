/// The idempotency keys of the shop, in memory.
///
/// The engine claims a key before the handler runs, and keeps the response with the key in the same transaction. A
/// retry with the same key gets that response again. The handlers do not use this store.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'memory_guard.dart';

/// An [IdempotencyStore] on the table `idempotency` of a `MemoryDatabase`.
///
/// The store works as a store on a SQL database: the claim is a row in the transaction of the request.
///
/// - [claim] writes the row in the transaction. It also locks the key, so that an other transaction gets
///   `InProgress`. The lock ends at the commit, at the rollback, or at the end of the lease.
/// - [complete] writes the stored response in the same row. The commit of the request makes it visible.
/// - [release] removes the row. After a rollback, the row is not there, so a release has no effect.
///
/// If two transactions claim the same key, the commit of the second transaction gives
/// `Conflict(reason: 'concurrent_update')`. The engine then runs the request again, and the claim gives `Replay`.
final class InMemoryIdempotencyStore implements IdempotencyStore {
  /// Makes the store on the [rows] of a table. The store writes to [rows].
  ///
  /// The store uses [now] for the end of a lease and a retention. If you give [work], the store calls
  /// `work.check()` before each claim and each completion. If you give [guard], the store also calls it before each
  /// claim and each completion. If you give [locks], a claim also locks the key.
  InMemoryIdempotencyStore.on(
    Map<String, Map<String, Object?>> rows, {
    DateTime Function()? now,
    Work<Object?>? work,
    MemoryGuard? guard,
    MemoryKeyLocks? locks,
  }) : _rows = rows,
       _now = now ?? DateTime.now,
       _work = work,
       _guard = guard,
       _locks = locks;

  /// The rows of the table, by id. They are the rows of a transaction, or the committed rows.
  final Map<String, Map<String, Object?>> _rows;

  /// The clock of the times of a change.
  final DateTime Function() _now;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The guard of the transaction: the time limit, the read-only state and the isolation.
  final MemoryGuard? _guard;

  /// The locks of the keys of the database. A claim locks its key until the commit.
  final MemoryKeyLocks? _locks;

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async {
    if (_refused() case final refused?) return refused;
    final id = _idOf(key);
    final now = _now();
    if (_live(_rows[id], now) case final data?) {
      if (data['fingerprint'] != fingerprint) return const Pass(KeyReused());
      if (_responseOf(data) case final response?) return Pass(Replay(response));
      return const Pass(InProgress());
    }
    if (_locks?.other(id, now) case final lock?) {
      return Pass(lock.fingerprint == fingerprint ? const InProgress() : const KeyReused());
    }
    final until = now.add(lease);
    _rows[id] = {'fingerprint': fingerprint, 'until': until};
    _locks?.lock(id, fingerprint, until);
    return const Pass(Fresh());
  }

  /// Writes the [response] in the row of the claim. If the [key] has no live claim, gives `Fail` with `NotFound`.
  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    if (_refused() case final refused?) return refused;
    final id = _idOf(key);
    final now = _now();
    final data = _live(_rows[id], now);
    if (data == null || _responseOf(data) != null) return Fail(Issues.single(NotFound('idempotency claim', key.key)));
    _rows[id] = {
      'fingerprint': data['fingerprint'],
      'until': now.add(retention),
      'status': response.status,
      'headers': [
        for (final MapEntry(key: name, :value) in response.headers.toMap().entries)
          for (final one in value) [name, one],
      ],
      'data': response.data,
      'contract': response.contract,
    };
    return Checked.ok;
  }

  /// Removes the row of the [key] and the lock of the key. The work does not refuse a release, because the engine
  /// releases a key also after a rollback.
  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async {
    final id = _idOf(key);
    _rows.remove(id);
    _locks?.unlock(id);
    return Checked.ok;
  }

  /// Gives the `Fail` of the checks of the work and the guard, or `null` if the store can continue. A claim and a
  /// completion are writes.
  Fail<Never>? _refused() {
    for (final check in [_work?.check(), _guard?.call(write: true)]) {
      if (check case Fail(:final issues)) return Fail(issues);
    }
    return null;
  }

  /// The id of the row of [key]. The JSON array keeps the three parts apart.
  static String _idOf(IdempotencyScopedKey key) => jsonEncode([key.subject, key.endpoint, key.key]);

  /// Gives [data] if its lease or its retention did not end at [now], else `null`.
  static Map<String, Object?>? _live(Map<String, Object?>? data, DateTime now) => switch (data?['until']) {
    final DateTime until when now.isBefore(until) => data,
    _ => null,
  };

  /// Gives the stored response of a completed row, or `null` for a claim.
  static StoredResponse? _responseOf(Map<String, Object?> data) => switch (data['status']) {
    final int status => StoredResponse(
      status: status,
      headers: _headersOf(data['headers']! as List<Object?>),
      data: data['data'],
      contract: data['contract'] as String?,
    ),
    _ => null,
  };

  /// Makes the headers from the pairs of a row: a name and a value in each pair.
  static Headers _headersOf(List<Object?> pairs) {
    var headers = const Headers.empty();
    for (final pair in pairs) {
      final [name, value] = (pair! as List<Object?>).cast<String>();
      headers = headers.add(name, value);
    }
    return headers;
  }
}

/// A lock on an idempotency key: a claim in a transaction that is not committed.
final class MemoryKeyLock {
  /// Makes the lock of the [owner] transaction.
  const MemoryKeyLock(this.owner, this.fingerprint, this.until);

  /// The transaction that holds the lock.
  final Object owner;

  /// The fingerprint of the request that holds the lock.
  final String fingerprint;

  /// The end of the lease. After this time, the lock has no effect.
  final DateTime until;
}

/// The locks of a database, as one transaction sees them.
final class MemoryKeyLocks {
  /// Makes the view of the locks of a database for the transaction `owner`.
  const MemoryKeyLocks(this._locks, this._owner);

  /// The lock of each key, by the id of the key.
  final Map<String, MemoryKeyLock> _locks;

  /// The transaction that sees the locks.
  final Object _owner;

  /// Gives the lock of an other transaction on [id], or `null` if the key has no such lock at [now].
  MemoryKeyLock? other(String id, DateTime now) => switch (_locks[id]) {
    final lock? when lock.owner != _owner && now.isBefore(lock.until) => lock,
    _ => null,
  };

  /// Locks [id] for the owner until [until].
  void lock(String id, String fingerprint, DateTime until) => _locks[id] = MemoryKeyLock(_owner, fingerprint, until);

  /// Removes the lock of the owner on [id]. A lock of an other transaction stays.
  void unlock(String id) {
    if (_locks[id]?.owner == _owner) _locks.remove(id);
  }
}
