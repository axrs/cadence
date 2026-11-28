/// The JSON codec.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/encoded_body.dart';
import '../http/media_type.dart';
import 'codec.dart';
import 'unwritable_value.dart';

/// The codec for `application/json`.
///
/// The [encode] method writes the Data values in this form:
///
/// * A `DataTimestamp` becomes an RFC 3339 text in UTC.
/// * A `DataBytes` becomes a base64url text.
/// * A `DataDecimal` becomes its text, for example `"19.90"`.
/// * A `BigInt` becomes a number if it is in ±(2^53 − 1). If it is not, it becomes a text.
///
/// For plain JSON values, the bytes are the same as the bytes of `jsonEncode`.
///
/// The [decode] method refuses a body that has arrays and objects deeper than [maxDepth], as the CBOR and XML codecs
/// do. It also refuses an object with the same key two times, as the CBOR and XML codecs do. `jsonDecode` keeps the
/// last value, but a gateway can read the first value, and then the two do not agree about the body.
///
/// The [decode] method also refuses a body with more than [maxNodes] values, with `TooLarge`. The parse makes an
/// object for each value before a rule examines the limits of a list or a map. Thus a small body of many empty
/// values can use much memory. The scan counts the values before the parse.
///
/// The [decode] method also refuses an object with more than [maxKeysPerObject] keys, with `TooLarge`. The scan
/// counts the keys of each object before the parse builds a map.
final class JsonCodec implements SequenceCodec {
  /// Makes the codec. The decoder reads a maximum of [maxNodes] values in one body, and a maximum of
  /// [maxKeysPerObject] keys in one object.
  const JsonCodec({this.maxNodes = defaultMaxNodes, this.maxKeysPerObject = defaultMaxKeysPerObject});

  /// The default of [maxNodes].
  static const defaultMaxNodes = Codec.defaultMaxNodes;

  /// The default of [maxKeysPerObject].
  static const defaultMaxKeysPerObject = Codec.defaultMaxKeysPerObject;

  /// The maximum number of values in one body: each array, object, key and scalar counts as one value.
  ///
  /// Make it larger if the app reads large bodies of many values, for example an import of many rows.
  final int maxNodes;

  /// The maximum number of keys in one object.
  ///
  /// The hash of a `String` has no seed in the Dart VM. Thus a client can send many keys with one hash code, and the
  /// map of the parse becomes slow. This limit keeps each map small. Above it, [decode] gives `TooLarge`.
  ///
  /// If you make `RequestLimits.keysPerObject` larger, make this limit larger too. A large limit lets a client make
  /// the decode slow again.
  final int maxKeysPerObject;

  /// The maximum depth of arrays and objects that [decode] reads. A top-level array or object has the depth 1.
  static const maxDepth = Codec.maxDepth;

  static final _maxSafe = BigInt.from(9007199254740991);

  @override
  MediaType get mediaType => .json;

  @override
  Set<MediaType> get accepts => _accepts;

  static final _accepts = Set.unmodifiable({MediaType.json, const MediaType('application', '*+json')});

  @override
  MediaType get problemType => .problemJson;

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => true;

  /// Always `false`. JSON has numbers and booleans.
  @override
  bool get textOnly => false;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) {
    if (charset != null && !const {'utf-8', 'utf8'}.contains(charset.toLowerCase())) {
      return Fail(Issues.single(const Malformed('json')));
    }
    switch (_scan(bytes)) {
      case _TooManyNodes():
        return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxNodes))));
      case _TooManyKeys():
        return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxKeysPerObject))));
      case _BadAt(:final offset):
        return Fail(Issues.single(Malformed('json', offset: offset)));
      case null:
    }
    try {
      return Pass(jsonDecode(utf8.decode(bytes)));
    } on FormatException catch (error) {
      return Fail(Issues.single(Malformed('json', offset: error.offset)));
    } on Object {
      // A body with a very deep structure can stop the parser. It is an error of the client.
      return Fail(Issues.single(const Malformed('json')));
    }
  }

  @override
  Checked<EncodedBody> encode(Object? data) => UnwritableValue.guard(
    () => utf8.encode(jsonEncode(_json(ValuePath(), data))),
  ).map((bytes) => EncodedBody.bytes(bytes, contentType: mediaType.toString(), fixesMediaType: true));

  /// NDJSON: one JSON value on each line.
  @override
  MediaType get sequenceType => const .new('application', 'x-ndjson');

  @override
  Checked<List<int>> encodeItem(Object? data) => encode(data).map((body) => [...?body.bytes, 0x0A]);

  /// Writes the line `{"$problem": {…}}`.
  @override
  Checked<List<int>> encodeProblemItem(Object? data) => encodeItem({SequenceCodec.problemKey: data});

  /// Changes [value] into a value that `jsonEncode` accepts. The [path] is the location of [value], for an error.
  static Object? _json(ValuePath path, Object? value) => switch (value) {
    null || bool() || String() || int() => value,
    double(isFinite: true) => value,
    BigInt() when value.abs() <= _maxSafe => value.toInt(),
    BigInt() => value.toString(),
    List<Object?>() => [for (var i = 0; i < value.length; i++) _child(path, i, value[i])],
    Map<String, Object?>() => {for (final MapEntry(:key, :value) in value.entries) key: _child(path, key, value)},
    _ => dataText(value) ?? (throw UnwritableValue(value, at: path.pointer, format: 'JSON')),
  };

  /// Changes the child [value] at the list index or map key [segment] of [path].
  static Object? _child(ValuePath path, Object segment, Object? value) {
    path.enter(segment);
    final json = _json(path, value);
    path.leave();
    return json;
  }

  /// Gives the offset of the first array or object deeper than [maxDepth], or of the first key that occurs two times
  /// in one object. Gives [_TooManyNodes] if the body has more than [maxNodes] values, and [_TooManyKeys] if an
  /// object has more than [maxKeysPerObject] keys. Gives `null` if there is no problem.
  ///
  /// The scan counts the values: each `[`, `{`, `:` and `,` outside a string starts a new value. The count is a
  /// little larger than the true count for an empty array or object, but it is never smaller.
  ///
  /// The scan reads the bytes one time, before the parse. It ignores the brackets in a string. A byte of a UTF-8
  /// sequence is never a quote or a bracket, so the scan decodes only the keys. The scan compares the decoded keys,
  /// so `"n"` and `"\u006e"` are the same key. If the text is not correct JSON, the parse gives the issue.
  ///
  /// The set of the keys of each object uses `SeededHash`, because the client chooses the keys.
  _ScanProblem? _scan(Uint8List bytes) {
    // For each open array or object: the keys of an object, or `null` for an array.
    final open = <Set<String>?>[];
    var nodes = 1;
    var expectKey = false;
    for (var i = 0; i < bytes.length; i++) {
      final byte = bytes[i];
      if (byte == _quote) {
        final end = _stringEnd(bytes, i);
        if (expectKey && end < bytes.length) {
          if (_addKey(open.lastOrNull, _key(bytes, i, end), i) case final problem?) return problem;
        }
        (i, expectKey) = (end, false);
        continue;
      }
      if (byte == _openArray || byte == _openObject) {
        open.add(byte == _openObject ? SeededHash.textSet() : null);
        if (open.length > maxDepth) return _BadAt(i);
      } else if ((byte == _closeArray || byte == _closeObject) && open.isNotEmpty) {
        open.removeLast();
      }
      expectKey = _expectsKey(byte, open, expectKey: expectKey);
      if (_isNode(byte) && ++nodes > maxNodes) return const _TooManyNodes();
    }
    return null;
  }

  /// Adds the [key] at the offset [at] to the [keys] of an object. Gives the problem of a key that occurs two times,
  /// or of too many keys. Gives `null` for an array or a key that is not correct.
  _ScanProblem? _addKey(Set<String>? keys, String? key, int at) {
    if (keys == null || key == null) return null;
    if (!keys.add(key)) return _BadAt(at);
    return keys.length > maxKeysPerObject ? const _TooManyKeys() : null;
  }

  /// Decodes the JSON string from the quote at [start] to the quote at [end]. Gives `null` if it is not correct.
  static String? _key(Uint8List bytes, int start, int end) {
    try {
      return jsonDecode(utf8.decode(Uint8List.sublistView(bytes, start, end + 1))) as String?;
    } on Object {
      return null;
    }
  }
}

/// A problem that the scan of a JSON body found.
sealed class _ScanProblem {
  const _ScanProblem();
}

const _quote = 0x22;
const _backslash = 0x5C;
const _openArray = 0x5B;
const _closeArray = 0x5D;
const _openObject = 0x7B;
const _closeObject = 0x7D;
const _comma = 0x2C;
const _colon = 0x3A;

/// Gives the offset of the quote that ends the string that starts at [start]. If the string does not end, gives the
/// length of [bytes].
int _stringEnd(Uint8List bytes, int start) {
  for (var i = start + 1; i < bytes.length; i++) {
    if (bytes[i] == _backslash) {
      i++;
    } else if (bytes[i] == _quote) {
      return i;
    }
  }
  return bytes.length;
}

/// Whether the next string after [byte] is a key. Only an object has keys: after `{`, and after a `,` in an object.
///
/// If the scan has no open array or object, the next string is never a key.
bool _expectsKey(int byte, List<Set<String>?> open, {required bool expectKey}) => switch (byte) {
  _openObject => true,
  _openArray || _closeArray || _closeObject => false,
  _comma => open.lastOrNull != null,
  _ => expectKey,
};

/// Whether [byte] adds a node: an array, an object, an item or a member.
bool _isNode(int byte) => byte == _openArray || byte == _openObject || byte == _comma || byte == _colon;

/// The body is not correct JSON at the [offset].
final class _BadAt extends _ScanProblem {
  const _BadAt(this.offset);

  final int offset;
}

/// The body has more values than the limit.
final class _TooManyNodes extends _ScanProblem {
  const _TooManyNodes();
}

/// An object has more keys than the limit.
final class _TooManyKeys extends _ScanProblem {
  const _TooManyKeys();
}
