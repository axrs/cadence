/// The CBOR codec.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The codec for `application/cbor` (RFC 8949).
///
/// The [encode] method writes the Data values in this form:
///
/// * A `DataTimestamp` becomes tag 0 with an RFC 3339 text in UTC.
/// * A `DataBytes` becomes a byte string.
/// * A `DataDecimal` becomes tag 4, a decimal fraction.
/// * A `BigInt` becomes an integer if it is in the 64-bit range of CBOR. If it is not, it becomes tag 2 or tag 3.
/// * A `double` becomes a float of 64 bits.
///
/// The [decode] method also reads tag 1 (a time in seconds from the epoch), floats of 16 and 32 bits, and
/// indefinite lengths. It gives the content of an unknown tag. A map key must be a text, and each key must be
/// unique. A map with more than [maxKeysPerObject] keys gives `TooLarge`, and the decoder does not read its keys.
///
/// A problem has the shape of RFC 9457, with the same members as `application/problem+json`. Thus a client
/// can compare a problem in CBOR with a problem in JSON.
final class CborCodec implements SequenceCodec {
  /// Makes the codec. A problem response has the media type [problemType].
  ///
  /// The default is [problemCbor]. Give `application/cbor` if a client must see one media type for each body. The
  /// problem keeps the shape of RFC 9457. This codec does not write the shape of RFC 9290.
  ///
  /// The decoder reads a maximum of [maxNodes] items in one body, and a maximum of [maxKeysPerObject] keys in one
  /// map.
  const CborCodec({
    this.problemType = problemCbor,
    this.maxNodes = defaultMaxNodes,
    this.maxKeysPerObject = defaultMaxKeysPerObject,
  });

  /// The default of [maxNodes].
  static const defaultMaxNodes = Codec.defaultMaxNodes;

  /// The default of [maxKeysPerObject].
  static const defaultMaxKeysPerObject = Codec.defaultMaxKeysPerObject;

  /// The maximum number of items in one body: each array, map, key and scalar counts as one item.
  ///
  /// The decoder makes an object for each item before a rule examines the limits of a list or a map. Thus a small
  /// body of many empty items can use much memory. Above the limit, [decode] gives `TooLarge`. Make the limit larger
  /// if the app reads large bodies of many items.
  final int maxNodes;

  /// The maximum number of keys in one map.
  ///
  /// The hash of a `String` has no seed in the Dart VM. The decoder uses `SeededHash` for the keys of a map, and
  /// this limit keeps each map small. Above it, [decode] gives `TooLarge`. If you make `RequestLimits.keysPerObject`
  /// larger, make this limit larger too.
  final int maxKeysPerObject;

  /// `application/problem+cbor`, the default media type of a problem. IANA does not register it.
  static const problemCbor = MediaType('application', 'problem+cbor');

  /// The maximum depth of arrays and maps that [decode] reads.
  static const maxDepth = Codec.maxDepth;

  static const _cbor = MediaType('application', 'cbor');

  @override
  MediaType get mediaType => _cbor;

  @override
  Set<MediaType> get accepts => _accepts;

  static final _accepts = Set.unmodifiable({_cbor, const MediaType('application', '*+cbor')});

  /// The media type of a problem response. A problem has the shape of RFC 9457.
  @override
  final MediaType problemType;

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => true;

  /// Always `false`. CBOR has numbers and booleans.
  @override
  bool get textOnly => false;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) {
    final reader = _Reader(bytes, maxNodes, maxKeysPerObject);
    try {
      final value = reader.item(0);
      if (reader.offset != bytes.length) throw _Malformed(reader.offset);
      return Pass(value);
    } on _Malformed catch (error) {
      return Fail(Issues.single(Malformed('cbor', offset: error.offset)));
    } on _TooManyNodes {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxNodes))));
    } on _TooManyKeys {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxKeysPerObject))));
    } on _Break catch (error) {
      return Fail(Issues.single(Malformed('cbor', offset: error.offset)));
    } on FormatException {
      // A text string with bytes that are not UTF-8.
      return Fail(Issues.single(Malformed('cbor', offset: reader.offset)));
    } on Object {
      // A value out of range, for example a date that `DateTime` cannot hold, is an error of the client.
      return Fail(Issues.single(Malformed('cbor', offset: reader.offset)));
    }
  }

  @override
  Checked<EncodedBody> encode(Object? data) => UnwritableValue.guard(
    () => (_Writer()..value(data)).bytes.takeBytes(),
  ).map((bytes) => EncodedBody.bytes(bytes, contentType: '$mediaType', fixesMediaType: true));

  /// A CBOR sequence (RFC 8742): the items one after the other, with no separator.
  @override
  MediaType get sequenceType => const .new('application', 'cbor-seq');

  @override
  Checked<List<int>> encodeItem(Object? data) => encode(data).map((body) => body.bytes!);

  /// Writes the map `{"$problem": {…}}`, the same as the last line of NDJSON.
  @override
  Checked<List<int>> encodeProblemItem(Object? data) => encodeItem({SequenceCodec.problemKey: data});
}

// The major types of an item (RFC 8949, section 3.1).
const _unsigned = 0;
const _negative = 1;
const _byteString = 2;
const _textString = 3;
const _array = 4;
const _mapType = 5;
const _tagged = 6;
const _simpleOrFloat = 7;

// The head of an item: the major type in the high 3 bits, and the additional information in the low 5 bits (section 3).
const _majorShift = 5;
const _infoMask = 0x1F;
const _oneByte = 24;
const _twoBytes = 25;
const _fourBytes = 26;
const _eightBytes = 27;
const _indefinite = 31;

// The simple values of the major type 7 (section 3.3).
const _falseValue = 20;
const _trueValue = 21;
const _nullValue = 22;
const _undefinedValue = 23;

// The bytes of the major type 7 that the writer writes, and the break code.
const _falseByte = 0xF4;
const _trueByte = 0xF5;
const _nullByte = 0xF6;
const _float64Byte = 0xFB;
const _breakByte = 0xFF;

// The tags that the codec reads and writes (section 3.4).
const _timeText = 0;
const _epochTime = 1;
const _positiveBignum = 2;
const _negativeBignum = 3;
const _decimalFraction = 4;

/// The low 8 bits of an integer.
const _byteMask = 0xFF;

final _maxInt = BigInt.from(0x7FFFFFFFFFFFFFFF);

/// Writes Data as CBOR.
final class _Writer {
  final bytes = BytesBuilder(copy: false);

  /// The location of the value that the writer writes now, for the message of an error.
  final path = ValuePath();

  /// Writes the head of an item. The [argument] is from 0 to 2^63 − 1.
  void head(int major, int argument) {
    final type = major << _majorShift;
    if (argument < _oneByte) return bytes.addByte(type | argument);
    final (info, size) = switch (argument) {
      <= 0xFF => (_oneByte, 1),
      <= 0xFFFF => (_twoBytes, 2),
      <= 0xFFFFFFFF => (_fourBytes, 4),
      _ => (_eightBytes, 8),
    };
    bytes.addByte(type | info);
    for (var i = size - 1; i >= 0; i--) {
      bytes.addByte((argument >> (8 * i)) & _byteMask);
    }
  }

  /// Writes the head of an item with an argument of 8 bytes. The [argument] is from 2^63 to 2^64 − 1.
  void headOf8Bytes(int major, BigInt argument) {
    bytes.addByte(major << _majorShift | _eightBytes);
    writeMagnitude(argument, 8);
  }

  /// Writes the [length] low bytes of [magnitude], the most significant byte first.
  void writeMagnitude(BigInt magnitude, int length) {
    for (var i = length - 1; i >= 0; i--) {
      bytes.addByte(((magnitude >> (8 * i)) & BigInt.from(_byteMask)).toInt());
    }
  }

  /// Writes an integer of the type `int`. Each `int` is in the 64-bit range of CBOR, so it needs no `BigInt`.
  void integer(int value) => value >= 0 ? head(_unsigned, value) : head(_negative, -1 - value);

  /// Writes an integer of the type `BigInt`: a CBOR integer if it is in the 64-bit range, or a bignum (tag 2 or 3).
  void bigInteger(BigInt value) {
    if (value.isValidInt) return integer(value.toInt());
    final negative = value.isNegative;
    final magnitude = negative ? -BigInt.one - value : value;
    if (magnitude.bitLength <= 64) return headOf8Bytes(negative ? _negative : _unsigned, magnitude);
    head(_tagged, negative ? _negativeBignum : _positiveBignum);
    final length = (magnitude.bitLength + 7) ~/ 8;
    head(_byteString, length);
    writeMagnitude(magnitude, length);
  }

  void text(String value) {
    final encoded = utf8.encode(value);
    head(_textString, encoded.length);
    bytes.add(encoded);
  }

  /// Writes [value]. The [path] is the location of [value], for the message of an error.
  void value(Object? value) {
    switch (value) {
      case null:
        bytes.addByte(_nullByte);
      case bool():
        bytes.addByte(value ? _trueByte : _falseByte);
      case int():
        integer(value);
      case BigInt():
        bigInteger(value);
      case double():
        bytes
          ..addByte(_float64Byte)
          ..add((ByteData(8)..setFloat64(0, value)).buffer.asUint8List());
      case String():
        text(value);
      default:
        tagged(value);
    }
  }

  /// Writes a [value] of the data model that CBOR writes with a tag: a time, bytes or a decimal.
  void tagged(Object value) {
    switch (value) {
      case DataTimestamp(:final value):
        head(_tagged, _timeText);
        text(value.toIso8601String());
      case DataBytes(:final bytes):
        head(_byteString, bytes.length);
        this.bytes.add(bytes);
      case DataDecimal(:final unscaled, :final scale):
        head(_tagged, _decimalFraction);
        head(_array, 2);
        integer(-scale);
        bigInteger(unscaled);
      default:
        collection(value);
    }
  }

  /// Writes a list or a map [value], with each child.
  ///
  /// If the [value] is not data, throws `UnwritableValue`.
  void collection(Object value) {
    switch (value) {
      case List<Object?>():
        head(_array, value.length);
        for (var i = 0; i < value.length; i++) {
          child(i, value[i]);
        }
      case Map<String, Object?>():
        head(_mapType, value.length);
        for (final MapEntry(:key, :value) in value.entries) {
          text(key);
          child(key, value);
        }
      default:
        throw UnwritableValue(value, at: path.pointer, format: 'CBOR');
    }
  }

  /// Writes the child [value] at the list index or map key [segment].
  void child(Object segment, Object? value) {
    path.enter(segment);
    this.value(value);
    path.leave();
  }
}

/// Reads CBOR as Data.
final class _Reader {
  _Reader(this.bytes, this.maxNodes, this.maxKeys);

  final Uint8List bytes;
  final int maxNodes;
  final int maxKeys;
  var offset = 0;
  var _nodes = 0;

  int byte() {
    if (offset >= bytes.length) throw _Malformed(offset);
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return bytes[offset++];
  }

  /// Reads the argument of a head with the additional information [info]. A `null` is an indefinite length.
  ///
  /// The argument has 64 bits. An argument from 2^63 to 2^64 − 1 gives a negative `int` with the same 64 bits.
  /// Thus the reader needs no `BigInt` for each head. [unsigned] gives the true value.
  int? argument(int info) {
    if (info < _oneByte) return info;
    if (info == _indefinite) return null;
    if (info > _eightBytes) throw _Malformed(offset - 1);
    var value = 0;
    for (var i = 0; i < 1 << (info - _oneByte); i++) {
      value = (value << 8) | byte();
    }
    return value;
  }

  /// Gives the true value of the 64 bits of an [argument].
  static BigInt unsigned(int argument) => .from(argument).toUnsigned(64);

  /// Gives the integer of the major type 0 or 1 with the 64 bits of [argument].
  ///
  /// The value is an `int` if it is from −(2^63 − 1) to 2^63 − 1. If it is not, the value is a `BigInt`.
  static Object integer(int major, int argument) => switch ((major, argument)) {
    (_unsigned, >= 0) => argument,
    (_unsigned, _) => unsigned(argument),
    (_, >= 0) when argument < 0x7FFFFFFFFFFFFFFF => -1 - argument,
    _ => -BigInt.one - unsigned(argument),
  };

  /// Reads a length. A length that is longer than the remaining bytes is not correct.
  int length(int value) {
    if (value < 0 || value > bytes.length - offset) throw _Malformed(offset);
    return value;
  }

  Uint8List take(int count) => .sublistView(bytes, offset, offset += count);

  Object? item(int depth) {
    if (depth > CborCodec.maxDepth) throw _Malformed(offset);
    if (++_nodes > maxNodes) throw const _TooManyNodes();
    final start = offset;
    final initial = byte();
    final (major, info) = (initial >> _majorShift, initial & _infoMask);
    if (major == _simpleOrFloat) return simple(info, start);
    final arg = argument(info);
    return switch (major) {
      _unsigned || _negative => integer(major, arg ?? (throw _Malformed(start))),
      _byteString => DataBytes(arg == null ? chunks(_byteString) : take(length(arg))),
      _textString => utf8.decode(arg == null ? chunks(_textString) : take(length(arg))),
      _array => list(arg, depth),
      _mapType => map(arg, depth),
      _ => tag(arg ?? (throw _Malformed(start)), item(depth + 1), start),
    };
  }

  /// Reads the items of an array of [arg] items at [depth]. If [arg] is `null`, the array ends with a break.
  List<Object?> list(int? arg, int depth) {
    if (arg != null) return [for (var i = length(arg); i > 0; i--) item(depth + 1)];
    return [for (Object? next; !identical(next = breakOr(depth), _breakMark);) next];
  }

  /// Reads the keys and values of a map of the length [arg], or of an indefinite map if [arg] is `null`.
  ///
  /// The map uses `SeededHash`, because the client chooses the keys. If the map has more than [maxKeys] keys, throws
  /// [_TooManyKeys]. For a map with a length, the check comes before the decoder reads a key.
  Map<String, Object?> map(int? arg, int depth) {
    final count = arg == null ? -1 : length(arg);
    if (count > maxKeys) throw const _TooManyKeys();
    final map = SeededHash.textMap<Object?>();
    for (var i = count; i != 0; i--) {
      final keyAt = offset;
      final key = arg == null ? breakOr(depth) : item(depth + 1);
      if (identical(key, _breakMark)) break;
      if (key is! String || map.containsKey(key)) throw _Malformed(keyAt);
      if (map.length == maxKeys) throw const _TooManyKeys();
      map[key] = item(depth + 1);
    }
    return map;
  }

  /// Reads an item of an indefinite array or map, or the break code.
  Object? breakOr(int depth) {
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    if (offset < bytes.length && bytes[offset] == _breakByte) {
      offset++;
      return _breakMark;
    }
    return item(depth + 1);
  }

  /// Reads the chunks of an indefinite string of the [major] type, up to the break code.
  Uint8List chunks(int major) {
    final all = BytesBuilder(copy: false);
    while (true) {
      final at = offset;
      final initial = byte();
      if (initial == _breakByte) return all.takeBytes();
      final arg = argument(initial & _infoMask);
      if (initial >> _majorShift != major || arg == null) throw _Malformed(at);
      all.add(take(length(arg)));
    }
  }

  Object? simple(int info, int start) => switch (info) {
    _falseValue => false,
    _trueValue => true,
    _nullValue || _undefinedValue => null,
    _twoBytes => half(take(length(2))),
    _fourBytes => ByteData.sublistView(take(length(4))).getFloat32(0),
    _eightBytes => ByteData.sublistView(take(length(8))).getFloat64(0),
    _indefinite => throw _Break(start),
    _ => throw _Malformed(start),
  };

  static double half(Uint8List two) {
    // The list has a fixed length, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    final bits = two[0] << 8 | two[1];
    final exponent = (bits >> 10) & 0x1F;
    final mantissa = bits & 0x3FF;
    final sign = bits & 0x8000 == 0 ? 1.0 : -1.0;
    return switch (exponent) {
      0 => sign * mantissa * 5.960464477539063e-8,
      // The operand of `*` has the context type `num`, so a dot shorthand is not valid here.
      // ignore: prefer-shorthands-with-static-fields
      31 => mantissa == 0 ? sign * double.infinity : double.nan,
      _ => sign * (1 + mantissa / 1024) * _pow2(exponent - 15),
    };
  }

  static double _pow2(int n) => n >= 0 ? (1 << n).toDouble() : 1 / (1 << -n);

  /// Gives the Data value of the tag [number] with the [content]. An unknown tag gives its content.
  ///
  /// A tag number from 2^63 to 2^64 − 1 is a negative [number]. It is an unknown tag.
  Object? tag(int number, Object? content, int start) => switch ((number, content)) {
    // Read the text with the RFC 3339 rule of `Timestamp`, which needs an offset. `DateTime.tryParse` reads a time
    // with no offset in the time zone of the server.
    (_timeText, final String text) => switch (const Timestamp().parse(text)) {
      Pass(:final value) => DataTimestamp(value),
      Fail() => throw _Malformed(start),
    },
    // Check the range before the multiply, so that a large time does not overflow to a wrong date.
    (_epochTime, final num seconds) when seconds.isFinite && seconds.abs() <= maxEpochSeconds => DataTimestamp(
      DateTime.fromMicrosecondsSinceEpoch((seconds * 1000000).round(), isUtc: true),
    ),
    // A bignum of more than [maxBignumBytes] is refused, so a large body does not make slow work.
    (_positiveBignum || _negativeBignum, final DataBytes magnitude) when magnitude.bytes.length <= maxBignumBytes =>
      bignum(number, magnitude),
    // The exponent of a decimal fraction makes a power of 10. A large exponent makes slow work, so it is refused.
    (_decimalFraction, [final int exponent, final Object mantissa])
        when (mantissa is int || mantissa is BigInt) && exponent.abs() <= maxDecimalExponent =>
      DataDecimal(mantissa is int ? BigInt.from(mantissa) : mantissa as BigInt, -exponent),
    (>= _timeText && <= _decimalFraction, _) => throw _Malformed(start),
    _ => content,
  };

  /// Gives the integer of the bignum tag [number] with the [magnitude]. Tag 3 is a negative bignum.
  ///
  /// If the integer is in the range of an `int`, the result is an `int`.
  Object bignum(int number, DataBytes magnitude) {
    final hex = [for (final byte in magnitude.bytes) byte.toRadixString(16).padLeft(2, '0')].join();
    final value = hex.isEmpty ? BigInt.zero : BigInt.parse(hex, radix: 16);
    final result = number == _positiveBignum ? value : -BigInt.one - value;
    return result.abs() <= _maxInt ? result.toInt() : result;
  }
}

/// The largest time of tag 1, in seconds from the epoch: the range of a `DateTime`.
const maxEpochSeconds = 8640000000000;

/// The largest number of bytes of a bignum (tags 2 and 3). A larger bignum is `Malformed`.
const maxBignumBytes = 64;

/// The largest exponent of a decimal fraction (tag 4), positive or negative. A larger exponent is `Malformed`.
const maxDecimalExponent = 1000;

final _breakMark = Object();

/// The break code outside an indefinite length.
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _Break implements Exception {
  const _Break(this.offset);

  final int offset;

  @override
  String toString() => '_Break: a break code outside an indefinite length at the offset $offset';
}

/// Bytes that are not correct CBOR, at [offset].
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _Malformed implements Exception {
  const _Malformed(this.offset);

  final int offset;

  @override
  String toString() => '_Malformed: the CBOR is not correct at the offset $offset';
}

/// The body has more items than the limit of the codec.
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _TooManyNodes implements Exception {
  const _TooManyNodes();

  @override
  String toString() => '_TooManyNodes: the body has more items than the limit of the codec';
}

/// A map has more keys than the limit of the codec.
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _TooManyKeys implements Exception {
  const _TooManyKeys();

  @override
  String toString() => '_TooManyKeys: a map has more keys than the limit of the codec';
}
