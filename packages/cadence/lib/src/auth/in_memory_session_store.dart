/// A session store in the memory of one isolate.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'session.dart';

/// Keeps the sessions in the memory of this isolate.
///
/// Use it with one instance of shelf, with `cadence dev`, and in tests. The sessions go when the process stops, and
/// each instance has its own sessions. For more than one instance, use a store in a database.
final class InMemorySessionStore implements SessionStore {
  /// Makes an empty store.
  InMemorySessionStore();

  final Map<String, Session> _sessions = {};

  /// The count of sessions in the store, also the sessions that are not live. Use it in tests.
  int get size => _sessions.length;

  @override
  Future<Checked<void>> create(Session session) async {
    if (_sessions.containsKey(session.hash)) {
      return Fail(Issues.single(const Conflict(reason: 'session_exists'), source: .store));
    }
    _sessions[session.hash] = session;
    return .ok;
  }

  @override
  Future<Checked<Session?>> find(String hash, {required DateTime now}) async => Pass(_live(hash, now));

  @override
  Future<Checked<bool>> touch(String hash, {required DateTime now}) async {
    final session = _live(hash, now);
    if (session == null) return const Pass(false);
    _sessions[hash] = session.copyWith(touchedAt: now);
    return const Pass(true);
  }

  @override
  Future<Checked<Session?>> rotate(
    String hash,
    String newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  }) async {
    final session = _live(hash, now);
    if (session == null) return const Pass(null);
    if (_sessions.containsKey(newHash)) {
      return Fail(Issues.single(const Conflict(reason: 'session_exists'), source: .store));
    }
    _sessions.remove(hash);
    final moved = session.copyWith(hash: newHash, touchedAt: now, data: data);
    _sessions[newHash] = moved;
    return Pass(moved);
  }

  @override
  Future<Checked<void>> delete(String hash) async {
    _sessions.remove(hash);
    return .ok;
  }

  @override
  Future<Checked<int>> purge({required DateTime now}) async {
    final before = _sessions.length;
    _sessions.removeWhere((_, session) => !session.isLiveAt(now));
    return Pass(before - _sessions.length);
  }

  Session? _live(String hash, DateTime now) => switch (_sessions[hash]) {
    final session? when session.isLiveAt(now) => session,
    _ => null,
  };
}
