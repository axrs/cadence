/// An idempotency store in memory, for the dev root and the tooling root.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Keeps the idempotency keys and their responses in memory.
///
/// Warning: Do not use this store with more than one process. Each process has its own keys. Use
/// `PgIdempotencyStore` in production.
final class InMemoryKeyStore implements IdempotencyStore {
  final _entries = <IdempotencyScopedKey, ({String fingerprint, DateTime until, StoredResponse? response})>{};

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async {
    final now = DateTime.now();
    final entry = _entries[key];
    if (entry == null || !entry.until.isAfter(now)) {
      _entries[key] = (fingerprint: fingerprint, until: now.add(lease), response: null);
      return const Pass(Fresh());
    }
    if (entry.fingerprint != fingerprint) return const Pass(KeyReused());
    if (entry.response case final response?) return Pass(Replay(response));
    return const Pass(InProgress());
  }

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    final entry = _entries[key];
    if (entry == null) return Fail(Issues.single(NotFound('idempotency claim', id: key.key)));
    _entries[key] = (fingerprint: entry.fingerprint, until: DateTime.now().add(retention), response: response);
    return Checked.ok;
  }

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async {
    _entries.remove(key);
    return Checked.ok;
  }
}
