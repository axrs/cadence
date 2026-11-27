/// The headers of a request or a response.
library;

import 'package:cadence_contract/cadence_contract.dart' show SeededHash;

/// An immutable set of HTTP headers.
///
/// A header name can have more than one value. The set keeps the names as the caller wrote them, and the comparison
/// of names ignores letter case. Each change returns a new instance.
///
/// This class has the same members and semantics as the `Headers` of treble, and also [byteLength], [setAll] and
/// [resetAll].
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
  int get byteLength => _entries.fold(0, (sum, entry) => sum + _utf8Length(entry.key) + _utf8Length(entry.value) + 4);

  /// Returns all values of the header [name].
  ///
  /// The list is empty if the header is not in the set. The values are in the sequence that the caller added them.
  List<String> values(String name) {
    final lower = name.toLowerCase();
    if (_indexOrNull() case final index?) return [...?index[lower]];
    return [
      for (final entry in _entries)
        if (_matches(entry.key, lower)) entry.value,
    ];
  }

  /// Returns the first value of the header [name], or `null`. The same as [first].
  ///
  /// The name is not case-sensitive, so `headers['content-type']` also finds `Content-Type`.
  String? operator [](String name) => first(name);

  /// Returns the first value of the header [name], or `null`.
  String? first(String name) {
    final lower = name.toLowerCase();
    // The index has a list only for a name with one value or more.
    // ignore: avoid-unsafe-collection-methods
    if (_indexOrNull() case final index?) return index[lower]?.first;
    for (final entry in _entries) {
      if (_matches(entry.key, lower)) return entry.value;
    }
    return null;
  }

  /// Whether the set has the header [name].
  bool contains(String name) => first(name) != null;

  /// Returns a copy that has one more [value] for the header [name].
  Headers add(String name, Object value) => ._(List.unmodifiable([..._entries, MapEntry(name, '$value')]));

  /// Returns a copy in which [value] is the only value of the header [name]. The header goes to the end.
  Headers set(String name, Object value) => reset(name).add(name, value);

  /// Returns a copy in which each value of [values] is the only value of its header. The headers go to the end.
  ///
  /// The result is the same as a call of [set] for each entry of [values], in sequence. This method makes one copy.
  Headers setAll(Map<String, Object> values) {
    final latest = <String, MapEntry<String, String>>{};
    for (final MapEntry(:key, :value) in values.entries) {
      final lower = key.toLowerCase();
      latest
        ..remove(lower)
        ..[lower] = MapEntry(key, '$value');
    }
    return ._(List.unmodifiable([..._without(latest.keys.toSet()), ...latest.values]));
  }

  /// Returns a copy that does not have the header [name].
  Headers reset(String name) {
    final lower = name.toLowerCase();
    return ._(List.unmodifiable(_entries.where((entry) => !_matches(entry.key, lower))));
  }

  /// Returns a copy that does not have the headers [names]. This method makes one copy.
  Headers resetAll(Iterable<String> names) =>
      ._(List.unmodifiable(_without({for (final name in names) name.toLowerCase()})));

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

  /// The entries whose names are not in [lowerNames]. Each name of [lowerNames] is in lower case.
  Iterable<MapEntry<String, String>> _without(Set<String> lowerNames) =>
      _entries.where((entry) => !lowerNames.contains(entry.key.toLowerCase()));

  /// A set with more entries than this number gets an index on its first lookup. A smaller set compares each name.
  static const _scanLimit = 32;

  /// The index of each set with more than [_scanLimit] entries, from the lower-case name to the values.
  ///
  /// The class has `const` constructors, so it cannot have a `late` field. An `Expando` keeps the index of each
  /// set. The map uses `SeededHash`, because the client chooses the names of the request headers.
  static final _indexes = Expando<Map<String, List<String>>>('the index of the headers');

  /// Gives the index of this set, or `null` if the set has [_scanLimit] entries or fewer.
  ///
  /// The first call makes the index. Each later call gives the same index.
  Map<String, List<String>>? _indexOrNull() {
    if (_entries.length <= _scanLimit) return null;
    return _indexes[this] ??= _index(_entries);
  }

  /// Makes a map from the lower-case name of each of [entries] to its values, in sequence.
  static Map<String, List<String>> _index(List<MapEntry<String, String>> entries) {
    final index = SeededHash.textMap<List<String>>();
    for (final entry in entries) {
      (index[entry.key.toLowerCase()] ??= []).add(entry.value);
    }
    return index;
  }

  /// Whether [name] is the same as [lower] if the case of the letters is ignored. [lower] is in lower case.
  ///
  /// The result is the same as `name.toLowerCase() == lower`. An ASCII name makes no new string. If [name] has a
  /// character that is not ASCII, the method compares with `toLowerCase`.
  static bool _matches(String name, String lower) {
    if (name.length != lower.length) return !_isAscii(name) && name.toLowerCase() == lower;
    for (var i = 0; i < name.length; i++) {
      final unit = name.codeUnitAt(i);
      if (unit >= 0x80) return name.toLowerCase() == lower;
      if (_lowerAscii(unit) != lower.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// Gives the lower-case letter of the ASCII [unit], or [unit] if it is not a capital letter.
  static int _lowerAscii(int unit) => unit >= 0x41 && unit <= 0x5A ? unit | 0x20 : unit;

  /// Whether each character of [text] is ASCII.
  static bool _isAscii(String text) {
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) >= 0x80) return false;
    }
    return true;
  }

  /// Gives the number of UTF-8 bytes of [text], the same as `utf8.encode(text).length`, and makes no copy.
  ///
  /// A surrogate pair gives 4 bytes. A lone surrogate gives 3 bytes, because the encoder writes U+FFFD for it.
  static int _utf8Length(String text) {
    var length = 0;
    var i = 0;
    while (i < text.length) {
      final unit = text.codeUnitAt(i);
      final pair = unit >= 0xD800 && unit <= 0xDBFF && _isLowSurrogate(text, i + 1);
      length += pair ? 4 : _unitLength(unit);
      i += pair ? 2 : 1;
    }
    return length;
  }

  /// Gives the number of UTF-8 bytes of the code [unit], which is not part of a surrogate pair.
  static int _unitLength(int unit) => switch (unit) {
    < 0x80 => 1,
    < 0x800 => 2,
    _ => 3,
  };

  /// Whether [text] has a low surrogate at [index].
  static bool _isLowSurrogate(String text, int index) {
    if (index >= text.length) return false;
    final unit = text.codeUnitAt(index);
    return unit >= 0xDC00 && unit <= 0xDFFF;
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
