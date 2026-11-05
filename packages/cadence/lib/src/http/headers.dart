/// The headers of a request or a response.
library;

import 'dart:convert';

/// An immutable set of HTTP headers.
///
/// A header name can have more than one value. The set keeps the names as the caller wrote them, and the comparison
/// of names ignores letter case. Each change returns a new instance.
///
/// This class has the same members and semantics as the `Headers` of treble, and also [byteLength].
final class Headers {
  /// Makes a set that has no headers.
  const Headers.empty() : _entries = const [];

  const Headers._(this._entries);

  /// Makes a set from [values].
  ///
  /// If a value is an [Iterable], each item becomes one header value. Each other value becomes text with `toString`.
  factory Headers.of(Map<String, Object> values) {
    final entries = <MapEntry<String, String>>[];
    for (final MapEntry(:key, :value) in values.entries) {
      if (value is Iterable<Object?>) {
        entries.addAll(value.map((item) => MapEntry(key, '${item ?? 'null'}')));
      } else {
        entries.add(MapEntry(key, '$value'));
      }
    }
    return Headers._(List.unmodifiable(entries));
  }

  final List<MapEntry<String, String>> _entries;

  /// The name and value pairs, in the sequence that the caller added them.
  List<MapEntry<String, String>> get entries => _entries;

  /// Whether the set has no headers.
  bool get isEmpty => _entries.isEmpty;

  /// The size of the headers on the wire, in bytes.
  ///
  /// Each header counts the UTF-8 bytes of its name and its value, and 4 bytes for `: ` and the line end. The
  /// engine compares this size with the limit of the header size, and gives 431 if the headers are too large.
  int get byteLength => _entries.fold(
    0,
    (sum, entry) => sum + utf8.encode(entry.key).length + utf8.encode(entry.value).length + 4,
  );

  /// Returns all values of the header [name].
  ///
  /// The list is empty if the header is not in the set.
  List<String> values(String name) => [
    for (final entry in _entries)
      if (_same(entry.key, name)) entry.value,
  ];

  /// Returns the first value of the header [name], or `null`. The same as [first].
  ///
  /// The name is not case-sensitive, so `headers['content-type']` also finds `Content-Type`.
  String? operator [](String name) => first(name);

  /// Returns the first value of the header [name], or `null`.
  String? first(String name) {
    for (final entry in _entries) {
      if (_same(entry.key, name)) return entry.value;
    }
    return null;
  }

  /// Whether the set has the header [name].
  bool contains(String name) => first(name) != null;

  /// Returns a copy that has one more [value] for the header [name].
  Headers add(String name, Object value) => ._(List.unmodifiable([..._entries, MapEntry(name, '$value')]));

  /// Returns a copy in which [value] is the only value of the header [name]. The header goes to the end.
  Headers set(String name, Object value) => reset(name).add(name, value);

  /// Returns a copy that does not have the header [name].
  Headers reset(String name) => ._(List.unmodifiable(_entries.where((entry) => !_same(entry.key, name))));

  /// Returns a copy that also has all headers of [other], after the headers of this set.
  Headers addAll(Headers other) => ._(List.unmodifiable([..._entries, ...other._entries]));

  /// Returns the headers as a map from each name to its values.
  ///
  /// The names are in lower case.
  Map<String, List<String>> toMap() {
    final map = <String, List<String>>{};
    for (final entry in _entries) {
      map.putIfAbsent(entry.key.toLowerCase(), () => []).add(entry.value);
    }
    return map;
  }

  static bool _same(String left, String right) => left.toLowerCase() == right.toLowerCase();

  /// Two sets are equal when they have the same headers in the same sequence. The case of the names is not
  /// important.
  @override
  bool operator ==(Object other) {
    if (other is! Headers || other._entries.length != _entries.length) return false;
    for (var i = 0; i < _entries.length; i++) {
      if (!_same(_entries[i].key, other._entries[i].key) || _entries[i].value != other._entries[i].value) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_entries.map((e) => Object.hash(e.key.toLowerCase(), e.value)));

  @override
  String toString() => _entries.map((entry) => '${entry.key}: ${entry.value}').join('\n');
}
