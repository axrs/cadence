part of 'cbor_codec.dart';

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
