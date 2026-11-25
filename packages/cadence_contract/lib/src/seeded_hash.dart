/// A hash with a secret seed for each isolate, for the sets and maps of the input of a client.
library;

import 'dart:collection';
import 'dart:math';

import 'data.dart';

/// A hash of texts and Data with a secret seed for each isolate.
///
/// The `hashCode` of a `String` in the Dart VM has no seed. Thus a client can send many keys with one hash code, and
/// a usual `Map` or `Set` of those keys becomes quadratic. A body of 1 MiB can then cost seconds.
///
/// Use these sets and maps for each set or map of the input of a client. The hash follows HalfSipHash-1-3 with a
/// key of 64 bits from `Random.secure`. The key changes for each isolate, so a client cannot make keys with one hash.
///
/// The equality does not change: [textMap] and [textSet] compare with `==`, and [dataMap] compares with
/// `Data.equals`.
abstract final class SeededHash {
  /// The two words of the secret key. Each isolate gets its own key.
  static final _key = (_word(), _word());

  /// A hash of [text] with the seed. Equal texts have the same hash in one isolate.
  static int text(String text) {
    var state = _start();
    final length = text.length;
    var index = 0;
    for (; index + 1 < length; index += 2) {
      state = _add(state, text.codeUnitAt(index) | text.codeUnitAt(index + 1) << 16);
    }
    final tail = index < length ? text.codeUnitAt(index) : 0;
    return _finish(state, tail | (length & 0xFF) << 24);
  }

  /// A hash of the Data [value] with the seed. It agrees with `Data.equals`.
  ///
  /// A text, a list and a map use the hash with the seed for each part. Each other value mixes `Data.hash` with
  /// the seed.
  static int data(Object? value) => switch (value) {
    String() => text(value),
    List<Object?>() => _words(value.map(data)),
    Map<String, Object?>() => _words([_entries(value), value.length]),
    _ => _words([Data.hash(value)]),
  };

  /// A new map with keys of text. It keeps the order in which the keys were added.
  static Map<String, V> textMap<V>() => LinkedHashMap<String, V>(equals: _same, hashCode: text);

  /// A new set of texts. It keeps the order in which the texts were added.
  static Set<String> textSet() => LinkedHashSet<String>(equals: _same, hashCode: text);

  /// A new map with keys of Data. It compares the keys with `Data.equals`, and keeps their order.
  static Map<Object?, V> dataMap<V>() => LinkedHashMap<Object?, V>(equals: Data.equals, hashCode: data);

  static bool _same(String left, String right) => left == right;

  /// Gives a random word of 32 bits.
  static int _word() => Random.secure().nextInt(0x100000000);

  /// The sum of the hashes of the entries of [map]. A sum does not depend on the order of the keys.
  static int _entries(Map<String, Object?> map) =>
      map.entries.fold(0, (sum, entry) => (sum + _words([text(entry.key), data(entry.value)])) & 0xFFFFFFFF);

  /// A hash of [words], each a number of 32 bits, with the seed.
  static int _words(Iterable<int> words) {
    var state = _start();
    var count = 0;
    for (final word in words) {
      state = _add(state, word);
      count++;
    }
    return _finish(state, (count & 0xFF) << 24);
  }

  /// Gives the start state of the hash, from the key.
  static _State _start() {
    final (low, high) = _key;
    return (low, high, 0x6C796765 ^ low, 0x74656462 ^ high);
  }

  /// Gives the [state] after the [word].
  static _State _add(_State state, int word) {
    final (v0, v1, v2, v3) = _round((state.$1, state.$2, state.$3, state.$4 ^ word));
    return (v0 ^ word, v1, v2, v3);
  }

  /// Adds the last [word] to the [state], and gives the hash.
  static int _finish(_State state, int word) {
    final (v0, v1, v2, v3) = _add(state, word);
    final (_, h1, _, h3) = _round(_round(_round((v0, v1, v2 ^ 0xFF, v3))));
    return (h1 ^ h3) & 0x3FFFFFFF;
  }

  /// Gives the [state] after one round of HalfSipHash. Each value of the state has 32 bits.
  static _State _round(_State state) {
    var (v0, v1, v2, v3) = state;
    v0 = (v0 + v1) & _mask;
    v1 = _rotate(v1, 5) ^ v0;
    v0 = _rotate(v0, 16);
    v2 = (v2 + v3) & _mask;
    v3 = _rotate(v3, 8) ^ v2;
    v0 = (v0 + v3) & _mask;
    v3 = _rotate(v3, 7) ^ v0;
    v2 = (v2 + v1) & _mask;
    v1 = _rotate(v1, 13) ^ v2;
    return (v0, v1, _rotate(v2, 16), v3);
  }

  /// Rotates the 32 bits of [value] to the left by [bits].
  static int _rotate(int value, int bits) => (value << bits | value >> (32 - bits)) & _mask;

  static const _mask = 0xFFFFFFFF;
}

/// The four words of the state of the hash.
typedef _State = (int, int, int, int);
