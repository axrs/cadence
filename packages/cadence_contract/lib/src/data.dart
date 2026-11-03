/// The neutral value tree between the codecs and the schemas.
library;

import 'data_values.dart';

/// The operations on Data, the neutral value tree.
///
/// Data is a plain Dart value. A codec decodes bytes into Data, and a schema parses Data into a typed value. These
/// values are Data:
///
/// * `null`, a [bool], an [int], a [BigInt], a [double] and a [String].
/// * A [List] of Data.
/// * A [Map] with [String] keys and Data values.
/// * A [DataTimestamp], a [DataBytes], a [DataDecimal] and, only in a request, a [DataFile].
///
/// A number is equal to a number of a different type when the two values are equal. For example, `1`, `1.0` and
/// `BigInt.one` are equal. The web platform cannot tell `1` from `1.0`, so Data does not tell them apart.
abstract final class Data {
  /// The largest integer that a [double] and the web platform keep without a loss.
  static const _safeInteger = 9007199254740991;

  /// Whether [value] and all values in it are Data.
  static bool isData(Object? value) => switch (value) {
    null ||
    bool() ||
    num() ||
    BigInt() ||
    String() ||
    DataTimestamp() ||
    DataBytes() ||
    DataDecimal() ||
    DataFile() => true,
    List<Object?>() => value.every(isData),
    Map<String, Object?>() => value.values.every(isData),
    _ => false,
  };

  /// Whether [a] and [b] are equal Data.
  ///
  /// The order of the keys in a map is not important. The order of the items in a list is important. Numbers are
  /// equal when their values are equal.
  static bool equals(Object? a, Object? b) {
    final (x, y) = (_number(a), _number(b));
    if (x != null || y != null) return x == y;
    return switch ((a, b)) {
      (final List<Object?> l, final List<Object?> r) =>
        // The check above keeps the index in the range of the list.
        // ignore: avoid-unsafe-collection-methods
        l.length == r.length && Iterable<int>.generate(l.length).every((i) => equals(l[i], r[i])),
      (final Map<String, Object?> l, final Map<String, Object?> r) =>
        l.length == r.length && l.keys.every((k) => r.containsKey(k) && equals(l[k], r[k])),
      (List<Object?>() || Map<String, Object?>(), _) || (_, List<Object?>() || Map<String, Object?>()) => false,
      _ => a == b,
    };
  }

  /// A hash code for [value] that agrees with [equals].
  static int hash(Object? value) => switch (value) {
    List<Object?>() => Object.hashAll(value.map(hash)),
    Map<String, Object?>() => Object.hashAllUnordered(value.entries.map((e) => Object.hash(e.key, hash(e.value)))),
    _ => _number(value)?.hashCode ?? value.hashCode,
  };

  /// A text form of [value] that does not change between runs and platforms.
  ///
  /// The keys of a map are in sorted order, and a text is in double quotes. A value that is not Data shows its
  /// type, for example `<not data: DateTime>`. Use this form in test messages and logs. It is not JSON.
  static String debug(Object? value) => switch (value) {
    null => 'null',
    String() => '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"',
    bool() => '$value',
    num() || BigInt() => _debugNumber(value),
    DataTimestamp() || DataBytes() || DataDecimal() || DataFile() => '$value',
    List<Object?>() => '[${value.map(debug).join(', ')}]',
    Map<String, Object?>() => '{${_sortedKeys(value).map((k) => '${debug(k)}: ${debug(value[k])}').join(', ')}}',
    _ => '<not data: ${value.runtimeType}>',
  };

  /// Returns a copy of [value] in the canonical form.
  ///
  /// In the canonical form, the keys of each map are in sorted order, and the lists and maps cannot be changed.
  /// The copy is [equals] to [value], and it has the same [debug] form.
  static Object? canonical(Object? value) => switch (value) {
    List<Object?>() => List<Object?>.unmodifiable(value.map(canonical)),
    Map<String, Object?>() => Map<String, Object?>.unmodifiable({
      for (final key in _sortedKeys(value)) key: canonical(value[key]),
    }),
    _ => value,
  };

  static List<String> _sortedKeys(Map<String, Object?> map) => map.keys.toList()..sort();

  /// The value of a number in one form, or `null` if [value] is not a number.
  ///
  /// A whole number in the safe range gives an [int], and a larger whole number gives a [BigInt]. Other numbers give
  /// a [double]. The web platform keeps an [int] as a [double], so this form is the same on all platforms.
  static Object? _number(Object? value) => switch (value) {
    BigInt() => value.abs() <= _safeBig ? value.toInt() : value,
    int() => value.abs() <= _safeInteger ? value : BigInt.from(value),
    double() when value.isFinite && value == value.truncateToDouble() =>
      value.abs() <= _safeInteger ? value.toInt() : BigInt.from(value),
    double() => value,
    _ => null,
  };

  static final _safeBig = BigInt.from(_safeInteger);

  static String _debugNumber(Object value) => '${_number(value) ?? value}';
}
