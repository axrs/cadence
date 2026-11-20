/// The JSON codec.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/encoded_body.dart';
import '../http/media_type.dart';
import 'codec.dart';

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
final class JsonCodec implements SequenceCodec {
  /// Makes the codec. The decoder reads a maximum of [maxNodes] values in one body.
  const JsonCodec({this.maxNodes = defaultMaxNodes});

  /// The default of [maxNodes].
  static const defaultMaxNodes = 100000;

  /// The maximum number of values in one body: each array, object, key and scalar counts as one value.
  ///
  /// Make it larger if the app reads large bodies of many values, for example an import of many rows.
  final int maxNodes;

  /// The maximum depth of arrays and objects that [decode] reads. A top-level array or object has the depth 1.
  static const maxDepth = 512;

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
    switch (_scan(bytes, maxNodes)) {
      case _TooManyNodes():
        return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxNodes))));
      case _BadAt(:final offset):
        return Fail(Issues.single(Malformed('json', offset)));
      case null:
    }
    try {
      return Pass(jsonDecode(utf8.decode(bytes)));
    } on FormatException catch (error) {
      return Fail(Issues.single(Malformed('json', error.offset)));
    } on Object {
      // A body with a very deep structure can stop the parser. It is an error of the client.
      return Fail(Issues.single(const Malformed('json')));
    }
  }

  @override
  Checked<EncodedBody> encode(Object? data) {
    final List<int> bytes;
    try {
      bytes = utf8.encode(jsonEncode(_json(data, '')));
    } on _NotJson catch (error) {
      return Fail(Issues.single(Unexpected(ArgumentError(error.message))));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    return Pass(EncodedBody.bytes(bytes, contentType: mediaType.toString(), fixesMediaType: true));
  }

  /// NDJSON: one JSON value on each line.
  @override
  MediaType get sequenceType => const .new('application', 'x-ndjson');

  @override
  Checked<List<int>> encodeItem(Object? data) => encode(data).map((body) => [...?body.bytes, 0x0A]);

  /// Writes the line `{"$problem": {…}}`.
  @override
  Checked<List<int>> encodeProblemItem(Object? data) => encodeItem({r'$problem': data});

  /// Changes [value] into a value that `jsonEncode` accepts. The [at] is the JSON pointer of [value].
  static Object? _json(Object? value, String at) => switch (value) {
    null || bool() || String() || int() => value,
    double(isFinite: true) => value,
    double() => throw _NotJson('The number at "$at" is not finite. JSON cannot write it.'),
    BigInt() when value.abs() <= _maxSafe => value.toInt(),
    BigInt() => value.toString(),
    DataTimestamp(:final value) => value.toIso8601String(),
    DataBytes(:final bytes) => base64Url.encode(bytes),
    DataDecimal(:final text) => text,
    List<Object?>() => [for (var i = 0; i < value.length; i++) _json(value[i], '$at/$i')],
    Map<String, Object?>() => {
      for (final MapEntry(:key, :value) in value.entries) key: _json(value, '$at/${_escape(key)}'),
    },
    _ => throw _NotJson('The value at "$at" is a ${value.runtimeType}. JSON cannot write it.'),
  };

  /// Gives the offset of the first array or object deeper than [maxDepth], or of the first key that occurs two times
  /// in one object. Gives [_TooManyNodes] if the body has more than [maxNodes] values. Gives `null` if there is no
  /// problem.
  ///
  /// The scan counts the values: each `[`, `{`, `:` and `,` outside a string starts a new value. The count is a
  /// little larger than the true count for an empty array or object, but it is never smaller.
  ///
  /// The scan reads the bytes one time, before the parse. It ignores the brackets in a string. A byte of a UTF-8
  /// sequence is never a quote or a bracket, so the scan decodes only the keys. The scan compares the decoded keys,
  /// so `"n"` and `"\u006e"` are the same key. If the text is not correct JSON, the parse gives the issue.
  static _ScanProblem? _scan(Uint8List bytes, int maxNodes) {
    var nodes = 1;
    // For each open array or object: the keys of an object, or `null` for an array.
    final open = <Set<String>?>[];
    var inString = false;
    var expectKey = false;
    int? keyStart;
    for (var i = 0; i < bytes.length; i++) {
      final byte = bytes[i];
      if (inString) {
        if (byte == 0x5C) {
          i++;
        } else if (byte == 0x22) {
          inString = false;
          if (keyStart case final start?) {
            keyStart = null;
            final key = _key(bytes, start, i);
            if (key != null && open.lastOrNull?.add(key) == false) return _BadAt(start);
          }
        }
      } else if (byte == 0x22) {
        inString = true;
        if (expectKey) keyStart = i;
        expectKey = false;
      } else if (byte == 0x5B || byte == 0x7B) {
        open.add(byte == 0x7B ? <String>{} : null);
        if (open.length > maxDepth) return _BadAt(i);
        if (++nodes > maxNodes) return const _TooManyNodes();
        expectKey = byte == 0x7B;
      } else if ((byte == 0x5D || byte == 0x7D) && open.isNotEmpty) {
        open.removeLast();
        expectKey = false;
      } else if (byte == 0x2C) {
        expectKey = open.isNotEmpty && open.last != null;
        if (++nodes > maxNodes) return const _TooManyNodes();
      } else if (byte == 0x3A) {
        if (++nodes > maxNodes) return const _TooManyNodes();
      }
    }
    return null;
  }

  /// Decodes the JSON string from the quote at [start] to the quote at [end]. Gives `null` if it is not correct.
  static String? _key(Uint8List bytes, int start, int end) {
    try {
      return jsonDecode(utf8.decode(Uint8List.sublistView(bytes, start, end + 1))) as String?;
    } on Object {
      return null;
    }
  }

  static String _escape(String key) => key.replaceAll('~', '~0').replaceAll('/', '~1');
}

/// A value that JSON cannot write. The message gives the location, but not the value.
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _NotJson implements Exception {
  const _NotJson(this.message);

  final String message;

  @override
  String toString() => '_NotJson: $message';
}

/// A problem that the scan of a JSON body found.
sealed class _ScanProblem {
  const _ScanProblem();
}

/// The body is not correct JSON at the [offset].
final class _BadAt extends _ScanProblem {
  const _BadAt(this.offset);

  final int offset;
}

/// The body has more values than the limit.
final class _TooManyNodes extends _ScanProblem {
  const _TooManyNodes();
}
