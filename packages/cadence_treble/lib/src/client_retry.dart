/// The idempotency keys and the retry policy of the typed client.
library;

import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

import 'endpoint_response.dart';

/// The key that makes a write safe to send again. Make one key for each operation, not for each attempt.
///
/// Keep the key with the operation until the server decides. Then a retry, also after a restart of the app, gets
/// the answer to the first request.
extension type const IdempotencyKey(String value) implements Object {
  /// Makes a new random key: a UUID of version 4, from a secure random source.
  factory IdempotencyKey.generate({Random? random}) {
    final source = random ?? Random.secure();
    final bytes = [for (var i = 0; i < _uuidBytes; i++) source.nextInt(_byteValues)];
    // The list has a fixed length, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    bytes[_versionByte] = (bytes[_versionByte] & 0x0f) | 0x40;
    // ignore: avoid-unsafe-collection-methods
    bytes[_variantByte] = (bytes[_variantByte] & 0x3f) | 0x80;
    final hex = [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();
    return IdempotencyKey(
      '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}',
    );
  }
}

/// The time to wait before each retry.
final class Backoff {
  /// Waits [first] before the first retry, and two times longer before each next retry, to a maximum of [max].
  const Backoff.exponential({this.first = const Duration(milliseconds: 200), this.max = const Duration(seconds: 5)});

  /// The wait before the first retry.
  final Duration first;

  /// The longest wait.
  final Duration max;

  /// The wait before the retry after the attempt [attempt], from 1.
  ///
  /// The doubling stops at [max], so a large [attempt] does not overflow.
  Duration after(int attempt) {
    var wait = first;
    for (var i = 1; i < attempt && wait < max && wait > .zero; i++) {
      wait *= 2;
    }
    return wait > max ? max : wait;
  }
}

/// When the typed client sends a request again.
///
/// The client sends a request again only if the outcome can change, and if a repeat is safe:
///
/// * The outcome can change. This is true for these outcomes:
///   - an `Err` whose failure is `retryable`;
///   - a 502, 503 or 504;
///   - a 429 with a `retry-after` of at most [maxRetryAfter];
///   - a 409 with `cadence.idempotency_in_progress` or a `concurrent_update` conflict.
/// * A repeat is safe: the method is `GET`, `HEAD`, `OPTIONS`, `PUT`, `DELETE` or `QUERY`, or the request has an
///   idempotency key.
///
/// Each retry has the same idempotency key.
final class ClientRetry {
  /// Sends a request at most [maxAttempts] times. The wait is the `retry-after` of the response, or [backoff].
  ///
  /// The [pause] waits. Give a function that does not wait in a test.
  const ClientRetry.standard({
    this.maxAttempts = 3,
    this.backoff = const Backoff.exponential(),
    this.maxRetryAfter = const Duration(seconds: 10),
    this.pause = _wait,
  });

  /// Sends each request one time.
  const ClientRetry.none()
    : maxAttempts = 1,
      backoff = const Backoff.exponential(),
      maxRetryAfter = Duration.zero,
      pause = _wait;

  /// The maximum number of attempts, with the first attempt.
  final int maxAttempts;

  /// The wait when the response has no `retry-after`.
  final Backoff backoff;

  /// The longest `retry-after` that the client waits for. A longer wait goes back to the caller.
  final Duration maxRetryAfter;

  /// Waits for a duration.
  final Future<void> Function(Duration wait) pause;

  static Future<void> _wait(Duration wait) => .delayed(wait);

  static const _safe = {'GET', 'HEAD', 'OPTIONS', 'PUT', 'DELETE', 'QUERY'};

  /// The wait before the next attempt after [result] of the attempt [attempt], or `null` if the client does not
  /// send the request again.
  Duration? retryAfter(
    treble.Result<EndpointResponse> result, {
    required int attempt,
    required HttpMethod method,
    required bool hasKey,
  }) {
    if (attempt >= maxAttempts || !(hasKey || _safe.contains(method.value))) return null;
    final backoffWait = backoff.after(attempt);
    switch (result) {
      case treble.Err(:final failure) when failure.retryable:
        return backoffWait;
      case treble.Ok(value: ProblemResponse(:final status, :final meta, :final issues)):
        final wait = meta.retryAfter;
        if (wait != null && wait > maxRetryAfter) return null;
        final retryable = switch (status) {
          502 || 503 || 504 => true,
          429 => wait != null,
          409 => issues.any(_retryableConflict),
          _ => false,
        };
        return retryable ? (wait ?? backoffWait) : null;
      case treble.Ok() || treble.Err():
        return null;
    }
  }

  // Compare the codes, so that the rule works with each catalog.
  static bool _retryableConflict(Issue issue) =>
      issue.code == IdempotencyInProgress.info.code ||
      (issue.code == Conflict.info.code && issue.params['reason'] == 'concurrent_update');

  @override
  String toString() => 'ClientRetry($maxAttempts attempts)';
}

/// The length in bytes of a UUID.
const _uuidBytes = 16;

/// The number of values of a byte.
const _byteValues = 256;

/// The index of the byte that holds the version of a UUID (RFC 9562, section 4.2).
const _versionByte = 6;

/// The index of the byte that holds the variant of a UUID (RFC 9562, section 4.1).
const _variantByte = 8;
