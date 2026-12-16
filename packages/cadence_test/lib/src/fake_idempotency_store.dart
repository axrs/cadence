/// An idempotency store in memory, for tests.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// An [IdempotencyStore] in memory, with a claim that has a lease.
///
/// The store works as a store on DynamoDB: a claim stays until [complete], [release] or the end of its lease. A
/// completed key stays until the end of its retention, or until [release]. Give an `MkClock` to `clock`, and move the time in the test.
///
/// The [log] records each call:
///
/// - `claim <key> fresh`, `claim <key> replay`, `claim <key> in_progress` or `claim <key> key_reused`.
/// - `complete <key> <status>`.
/// - `release <key>`.
///
/// ```dart
/// final store = FakeIdempotencyStore(clock: MkClock(DateTime.utc(2026, 12, 6)));
/// // Send the requests.
/// expect(store.log, ['claim k1 fresh', 'complete k1 201', 'claim k1 replay']);
/// ```
final class FakeIdempotencyStore implements IdempotencyStore {
  /// Makes an empty store. The default [clock] is the clock of the system.
  FakeIdempotencyStore({Clock clock = const Clock.system()}) : _clock = clock;

  final Clock _clock;
  final Map<IdempotencyScopedKey, _Entry> _entries = {};
  final List<String> _log = [];
  final List<Issues> _failures = [];

  /// The calls, in sequence. Each item names the method, the key and the result.
  List<String> get log => .unmodifiable(_log);

  /// The number of keys that the store holds now, claimed or completed. Keys with a time that ended do not count.
  int get length => _entries.values.where((entry) => _live(entry)).length;

  /// Gives the stored response of the [key], or `null` if the key has no live completed request.
  StoredResponse? stored(IdempotencyScopedKey key) => switch (_entries[key]) {
    final entry? when _live(entry) => entry.response,
    _ => null,
  };

  /// Makes the next call fail with the [issues]. The call does not change the store.
  ///
  /// Each call to this method adds one failure. The calls use the failures in sequence.
  void failNext(Issues issues) => _failures.add(issues);

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async {
    if (_failure() case final failure?) return failure;
    final entry = _entries[key];
    final IdempotencyClaim result;
    if (entry == null || !_live(entry)) {
      _entries[key] = _Entry(fingerprint, _clock.now().add(lease));
      result = const Fresh();
    } else if (entry.fingerprint != fingerprint) {
      result = const KeyReused();
    } else if (entry.response case final response?) {
      result = Replay(response);
    } else {
      result = const InProgress();
    }
    _log.add('claim ${key.key} ${_name(result)}');
    return Pass(result);
  }

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    if (_failure() case final failure?) return failure;
    final entry = _entries[key];
    if (entry == null || entry.response != null || !_live(entry)) {
      return Fail(Issues.single(NotFound('idempotency claim', id: key.key)));
    }
    // Keep the Data as JSON text, as the real stores do. Then a replay in a test has the texts that a real replay
    // reads again with the contract.
    final text = StoredData.toText(response.data);
    if (text case Fail(:final issues)) return Fail(issues);
    entry
      ..response = response.withData(StoredData.fromText(text.valueOrNull))
      ..until = _clock.now().add(retention);
    _log.add('complete ${key.key} ${response.status}');
    return Checked.ok;
  }

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async {
    if (_failure() case final failure?) return failure;
    // The engine releases a key only if the work did not commit. A real store then has no completion, because the
    // completion was in the same transaction. This store has no transaction, so it removes the completion too.
    _entries.remove(key);
    _log.add('release ${key.key}');
    return Checked.ok;
  }

  bool _live(_Entry entry) => entry.until.isAfter(_clock.now());

  Fail<Never>? _failure() => _failures.isEmpty ? null : .new(_failures.removeAt(0));

  static String _name(IdempotencyClaim claim) => switch (claim) {
    Fresh() => 'fresh',
    Replay() => 'replay',
    InProgress() => 'in_progress',
    KeyReused() => 'key_reused',
  };

  @override
  String toString() => 'FakeIdempotencyStore(${_entries.length} keys)';
}

/// A key in the store: a claim until [until], or a completed request if [response] is not `null`.
final class _Entry {
  _Entry(this.fingerprint, this.until);

  final String fingerprint;
  DateTime until;
  StoredResponse? response;
}
