/// The signed `cadence-debug` header, which tells the app to keep the trace of one request.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../support/clock.dart';

/// Makes and examines the value of the `cadence-debug` header.
///
/// A staff tool signs a value with a debug key of the app. A client sends the value in the header, and
/// `KeepWhen.debugHeader` keeps the trace of each request with a correct value. Thus a support engineer can capture
/// the requests of one customer, with no change to the sampling of the other requests.
///
/// The value is `<expiry>.<signature>`. The expiry is the time in seconds since the epoch. The signature is the
/// base64url text of the HMAC-SHA256 of the expiry text, with the key. The app does not trust a value that is not
/// signed, that expired, or that is correct for longer than [maxLifetime].
abstract final class DebugHeader {
  /// The name of the header in the default namespace.
  static const name = 'cadence-debug';

  /// The name of the header in the [namespace] of the app, for example `shop-debug`.
  static String nameIn(String namespace) => '$namespace-debug';

  /// The minimum number of bytes in a key: 16.
  ///
  /// [verify] ignores a shorter key. An empty key is known to all persons, so a value signed with it proves nothing.
  static const minKeyBytes = 16;

  /// The maximum time from now to the expiry of a correct value: 15 minutes.
  static const maxLifetime = Duration(minutes: 15);

  /// Gives a value that is correct for the [lifetime] from the time of the [clock], signed with the [key].
  ///
  /// If [lifetime] is longer than [maxLifetime], the value is correct for [maxLifetime] only.
  static String sign(String key, {Clock clock = const Clock.system(), Duration lifetime = maxLifetime}) {
    final kept = lifetime > maxLifetime ? maxLifetime : lifetime;
    final expiry = '${clock.now().add(kept).millisecondsSinceEpoch ~/ 1000}';
    return '$expiry.${_signature(key, expiry)}';
  }

  /// Whether the [value] is signed with one of the [keys], and is correct now.
  ///
  /// To change the key with no downtime, give more than one key. Put the new key first. Keep the old key until each
  /// old value expires. This method ignores each key with fewer than [minKeyBytes] bytes. If [value] is `null` or no key
  /// is left, gives `false`. This method does not throw.
  static bool verify(String? value, List<String> keys, {Clock clock = const Clock.system()}) {
    final strong = [
      for (final key in keys)
        if (utf8.encode(key).length >= minKeyBytes) key,
    ];
    if (value == null || strong.isEmpty) return false;
    final dot = value.indexOf('.');
    if (dot <= 0) return false;
    final expiry = value.substring(0, dot);
    final seconds = int.tryParse(expiry);
    if (seconds == null || '$seconds' != expiry) return false;
    final now = clock.now().millisecondsSinceEpoch ~/ 1000;
    if (seconds <= now || seconds > now + maxLifetime.inSeconds) return false;
    final given = utf8.encode(value.substring(dot + 1));
    var matched = false;
    for (final key in strong) {
      // Examine each key, so the time does not tell which key matched.
      if (_same(utf8.encode(_signature(key, expiry)), given)) matched = true;
    }
    return matched;
  }

  static String _signature(String key, String expiry) =>
      base64Url.encode(Hmac(sha256, utf8.encode(key)).convert(utf8.encode(expiry)).bytes).replaceAll('=', '');

  /// Compares two texts in a time that does not depend on the first difference.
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
}
