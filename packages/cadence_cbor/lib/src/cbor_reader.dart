part of 'cbor_codec.dart';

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
    (_epochTime, final num seconds) when seconds >= minEpochSeconds && seconds < endEpochSeconds => DataTimestamp(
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
