/// The store of the idempotency keys, and the values that it keeps.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/headers.dart';

/// The identity of an idempotency key: the subject, the endpoint and the key.
///
/// The store finds a key only in its scope. Thus two callers with the same key do not see the responses of the
/// other caller. A key for one endpoint also has no meaning for another endpoint.
final class IdempotencyScopedKey {
  /// Makes the scoped key.
  const IdempotencyScopedKey({required this.subject, required this.endpoint, required this.key});

  /// The scope of the caller, or the value of the scope rule of the endpoint.
  ///
  /// For a scope of the caller, the value is the JSON array of the issuer, the tenant and the subject of the caller.
  final String subject;

  /// The name of the endpoint, for example `CreateRefund`. The name is the same in each API version.
  final String endpoint;

  /// The idempotency key from the request, with no quotes.
  final String key;

  @override
  bool operator ==(Object other) =>
      other is IdempotencyScopedKey && other.subject == subject && other.endpoint == endpoint && other.key == key;

  @override
  int get hashCode => Object.hash(subject, endpoint, key);

  @override
  String toString() => 'IdempotencyScopedKey($subject, $endpoint, $key)';
}

/// A `2xx` response that the store keeps for a key.
///
/// The store keeps the data before the encoding. Thus a retry with a different `Accept` gets the same data in its
/// own format.
final class StoredResponse {
  /// Makes the stored response.
  const StoredResponse({required this.status, this.headers = const Headers.empty(), this.data, this.contract});

  /// The status, from `200` to `299`.
  final int status;

  /// The headers that a replay sends again, for example `location` and `etag`.
  final Headers headers;

  /// The data of the body, or `null` if the response has no body.
  final Object? data;

  /// The name of the contract of [data], or `null` if the response has no body.
  final String? contract;

  /// Gives the [headers] as a JSON value that a store can keep: a list of pairs, with a name and a value in each pair.
  ///
  /// A header with more than one value gives one pair for each value. [headersFromJson] reads the list again.
  static List<List<String>> headersToJson(Headers headers) => [
    for (final MapEntry(key: name, :value) in headers.toMap().entries)
      for (final one in value) [name, one],
  ];

  /// Reads the headers from the JSON value that [headersToJson] gave.
  ///
  /// A pair that is not a list of two strings does not count. If the [json] is not a list, the result has no
  /// headers. This method does not throw.
  static Headers headersFromJson(Object? json) => switch (json) {
    final List<Object?> pairs => pairs.fold(const Headers.empty(), _addPair),
    _ => const .empty(),
  };

  static Headers _addPair(Headers headers, Object? pair) => switch (pair) {
    [final String name, final String value] => headers.add(name, value),
    _ => headers,
  };

  /// Gives a copy of this response with the [data].
  StoredResponse withData(Object? data) =>
      StoredResponse(status: status, headers: headers, data: data, contract: contract);

  @override
  String toString() => 'StoredResponse($status, ${contract ?? 'no contract'})';
}

/// The result of [IdempotencyStore.claim].
sealed class IdempotencyClaim {
  const IdempotencyClaim();

  /// Gives the claim on a key that has a live record, from the values of that record.
  ///
  /// - If the [storedFingerprint] is not the [fingerprint] of the request, the result is `KeyReused`.
  /// - If the record has no [response], the first request still runs, and the result is `InProgress`.
  /// - If not, the result is a `Replay` of the [response].
  ///
  /// Each store reads its own record, and then calls this function. Thus each store gives the same claim.
  static IdempotencyClaim ofStored({
    required String fingerprint,
    required Object? storedFingerprint,
    required StoredResponse? response,
  }) {
    if (storedFingerprint != fingerprint) return const KeyReused();
    if (response == null) return const InProgress();
    return Replay(response);
  }
}

/// The key was not known, or its time ended. The store now holds a claim on the key, and the request runs.
final class Fresh extends IdempotencyClaim {
  /// Makes the result.
  const Fresh();

  @override
  String toString() => 'Fresh';
}

/// The key has a completed request with the same fingerprint. The engine sends [response] again, and the handler
/// does not run.
final class Replay extends IdempotencyClaim {
  /// Makes the result with the stored [response].
  const Replay(this.response);

  /// The response of the first request.
  final StoredResponse response;

  @override
  String toString() => 'Replay($response)';
}

/// A request with the same key and the same fingerprint still runs. The response is `409` with
/// `IdempotencyInProgress`.
final class InProgress extends IdempotencyClaim {
  /// Makes the result.
  const InProgress();

  @override
  String toString() => 'InProgress';
}

/// The key has a request with a different fingerprint. The response is `422` with `IdempotencyKeyReused`.
final class KeyReused extends IdempotencyClaim {
  /// Makes the result.
  const KeyReused();

  @override
  String toString() => 'KeyReused';
}

/// Keeps the idempotency keys and the responses of the completed requests.
///
/// There are two correct types of store:
///
/// - A store that claims the key in the transaction of the request, for example SQL. A rollback removes the claim.
///   Thus [release] does nothing.
/// - A store with a claim that has a lease, for example DynamoDB. [release] removes the claim. If the process
///   stops, the claim ends when the lease ends.
///
/// Each method gives a `Fail` for a failure and does not throw.
abstract interface class IdempotencyStore {
  /// Claims the [key] for a request with the [fingerprint]. The claim stays for a maximum of [lease].
  ///
  /// The result is [Fresh], [Replay], [InProgress] or [KeyReused].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<IdempotencyClaim>> claim(IdempotencyScopedKey key, String fingerprint, {required Duration lease});

  /// Keeps the [response] of the claimed [key] for [retention].
  ///
  /// Call this method in the unit of work of the request. The response then commits or rolls back with the data.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> complete(IdempotencyScopedKey key, StoredResponse response, {required Duration retention});

  /// Removes the claim on the [key] after a rollback. Then the client can send the same key again.
  ///
  /// If the claim was in the transaction that rolled back, this method does nothing.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> release(IdempotencyScopedKey key);
}
