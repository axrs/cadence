/// The keys of the cursors, and the signature and the check of a cursor.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import '../support/clock.dart';

/// The keys and the expiry of the cursors of the list endpoints.
///
/// The engine signs each cursor with HMAC-SHA256 and the first key. It accepts a cursor that one of the keys
/// signed, so you can rotate the keys. Put the new key first, and keep the old key until its cursors expire.
///
/// ```dart
/// App.build(paging: PagingPolicy(keys: [Platform.environment['CURSOR_KEY']!]));
/// ```
final class PagingPolicy {
  /// Makes the policy with the [keys] and the [expiry] of a cursor.
  ///
  /// Each key must have 32 bytes or more. `App.build` fails for a shorter key.
  const PagingPolicy({required this.keys, this.expiry = const Duration(hours: 24)});

  /// No keys. Each cursor is `InvalidCursor`. This is the default of `App.build`.
  const PagingPolicy.none() : keys = const [], expiry = const Duration(hours: 24);

  /// The minimum number of bytes in a key.
  static const minKeyBytes = 32;

  /// The secret keys. The first key signs, and each key verifies.
  final List<String> keys;

  /// The time that a cursor stays valid.
  final Duration expiry;

  /// The index and the reason of each key that is too short.
  Iterable<(int, String)> problems() sync* {
    for (final (index, key) in keys.indexed) {
      final bytes = utf8.encode(key).length;
      if (bytes < minKeyBytes) yield (index, 'the key $index has $bytes bytes. Give $minKeyBytes bytes or more.');
    }
  }
}

/// Signs and verifies the cursors of one request.
///
/// A cursor is bound to the [endpoint], the [version] and the query. If the endpoint has a caller, the cursor is
/// also bound to the [subject]. Thus a caller cannot use the cursor of a different caller.
final class Cursors implements CursorVerifier {
  /// Makes the cursors of a request.
  Cursors(
    this.policy, {
    required this.endpoint,
    required this.version,
    this.subject,
    this.clock = const Clock.system(),
  });

  /// The format version of the payload.
  static const format = 1;

  /// The keys and the expiry.
  final PagingPolicy policy;

  /// The name of the endpoint.
  final String endpoint;

  /// The API version of the request.
  final String version;

  /// The subject of the caller, or `null`.
  final String? subject;

  /// Gives the time.
  final Clock clock;

  /// Makes a signed cursor for the [query], the [direction] and the sort values [keys] of the boundary row.
  ///
  /// The [keys] must be Data that JSON can write: texts, numbers, flags and `null`. If the policy has no key, or a
  /// value is not Data of JSON, the result is a `Fail`. This method does not throw.
  Checked<String> sign({required String query, required PageDirection direction, required List<Object?> keys}) {
    if (policy.keys.isEmpty) return Fail(Issues.single(const Internal()));
    return Checked.guard(() {
      final payload = utf8.encode(
        jsonEncode({
          'v': format,
          'e': endpoint,
          'a': version,
          'q': _hash(query),
          'd': direction == .forward ? 'f' : 'b',
          'k': keys,
          'x': clock.now().add(policy.expiry).millisecondsSinceEpoch ~/ 1000,
        }),
      );
      return '${_encode(payload)}.${_encode(_sign(policy.keys.first, payload))}';
    });
  }

  @override
  Checked<Cursor> verify(String text, {required String query}) {
    const invalid = InvalidCursor();
    final parts = text.split('.');
    if (parts.length != 2) return _fail(invalid);
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final payload = _decode(parts[0]);
    // ignore: avoid-unsafe-collection-methods
    final signature = _decode(parts[1]);
    if (payload == null || signature == null) return _fail(invalid);
    if (!policy.keys.any((key) => _same(_sign(key, payload), signature))) return _fail(invalid);
    final Object? data;
    try {
      data = jsonDecode(utf8.decode(payload));
    } on FormatException {
      return _fail(invalid);
    }
    if (data case {
      'v': format,
      'e': final String forEndpoint,
      'a': final String forVersion,
      'q': final String forQuery,
      'd': final String direction && ('f' || 'b'),
      'k': final List<Object?> keys,
      'x': final int expires,
    }) {
      if (forEndpoint != endpoint) return _fail(const CursorMismatch('endpoint'));
      if (forVersion != version) return _fail(const CursorMismatch('version'));
      if (forQuery != _hash(query)) return _fail(const CursorMismatch('query'));
      if (clock.now().millisecondsSinceEpoch ~/ 1000 >= expires) return _fail(const CursorExpired());
      final forward = direction == 'f' ? PageDirection.forward : PageDirection.backward;
      return Pass(Cursor(direction: forward, keys: List.unmodifiable(keys), text: text));
    }
    return _fail(invalid);
  }

  /// The hash of the [query] and the subject.
  String _hash(String query) => _encode(sha256.convert(utf8.encode('$query\n${subject ?? ''}')).bytes.sublist(0, 16));

  static List<int> _sign(String key, List<int> payload) => Hmac(sha256, utf8.encode(key)).convert(payload).bytes;

  static String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

  static List<int>? _decode(String text) {
    try {
      return base64Url.decode(base64Url.normalize(text));
    } on FormatException {
      return null;
    }
  }

  /// Compares two signatures in a time that does not depend on the first difference.
  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  static Fail<Cursor> _fail(IssueKind kind) => .new(Issues.single(kind));
}
