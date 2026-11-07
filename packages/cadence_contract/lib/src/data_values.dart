/// The Data values that a plain Dart value cannot hold: timestamps, bytes, decimals and files.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'checked.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issues.dart';

/// A point in time in Data.
///
/// JSON writes it as an RFC 3339 text, and CBOR uses tag 0 or tag 1.
final class DataTimestamp {
  /// Makes a timestamp for [value].
  DataTimestamp(DateTime value) : value = value.toUtc();

  /// The point in time, in UTC.
  final DateTime value;

  /// Two timestamps are equal when they are the same point in time.
  @override
  bool operator ==(Object other) => other is DataTimestamp && other.value.isAtSameMomentAs(value);

  @override
  int get hashCode => value.microsecondsSinceEpoch.hashCode;

  /// The RFC 3339 text in UTC, for example `timestamp(2026-01-31T09:30:00.000Z)`.
  @override
  String toString() => 'timestamp(${value.toIso8601String()})';
}

/// A sequence of bytes in Data.
///
/// JSON writes it as a base64url text, and CBOR uses a byte string.
final class DataBytes {
  /// Makes the Data value for [bytes]. The value keeps a copy, so a later change to [bytes] does not change it.
  DataBytes(List<int> bytes) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  /// The bytes. This list cannot be changed.
  final Uint8List bytes;

  /// Two values are equal when they have the same bytes in the same order.
  @override
  bool operator ==(Object other) =>
      other is DataBytes &&
      other.bytes.length == bytes.length &&
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      Iterable<int>.generate(bytes.length).every((i) => other.bytes[i] == bytes[i]);

  @override
  int get hashCode => Object.hashAll(bytes);

  /// The bytes in base64url, for example `bytes(AQID)`.
  @override
  String toString() => 'bytes(${base64Url.encode(bytes)})';
}

/// An exact decimal number in Data, for example an amount of money.
///
/// The value is [unscaled] × 10^-[scale]. The scale is a part of the value, so `19.90` and `19.9` are not equal.
/// Use a decimal where a [double] can lose precision.
final class DataDecimal {
  /// Makes the decimal [unscaled] × 10^-[scale].
  ///
  /// If [scale] is less than 0, the decimal has the scale 0 and the same value.
  factory DataDecimal(BigInt unscaled, int scale) =>
      scale < 0 ? DataDecimal._(unscaled * BigInt.from(10).pow(-scale), 0) : DataDecimal._(unscaled, scale);

  const DataDecimal._(this.unscaled, this.scale);

  /// The largest number of characters in the text of a decimal that [parse] reads.
  ///
  /// The parse of a long number takes a time that grows with the square of its length. Thus a longer text is
  /// refused before the parse.
  static const maxTextLength = 1000;

  /// Reads a decimal from [text], for example `19.95` or `-0.5`.
  ///
  /// If [text] is not a decimal, returns a [Fail] with an `InvalidFormat` issue. If [text] is longer than
  /// [maxTextLength], returns a [Fail] with `TooLarge` of the length. This function does not throw.
  static Checked<DataDecimal> parse(String text) {
    if (text.length > maxTextLength) {
      return Fail(
        Issues.of(
          Issue(
            const TooLarge(Bound(measure: .length, limit: maxTextLength)),
            received: Recorded(text),
          ),
        ),
      );
    }
    final match = _pattern.firstMatch(text);
    if (match == null) {
      return Fail(Issues.of(Issue(const InvalidFormat(.decimal), received: Recorded(text))));
    }
    final fraction = match.group(3) ?? '';
    final unscaled = BigInt.parse('${match.group(1) ?? ''}${match.group(2) ?? ''}$fraction');
    return Pass(DataDecimal._(unscaled, fraction.length));
  }

  static final _pattern = RegExp(r'^([+-]?)(\d+)(?:\.(\d+))?$');

  /// The digits of the decimal without the decimal point.
  final BigInt unscaled;

  /// The number of digits after the decimal point. It is 0 or more.
  final int scale;

  /// The decimal as a text, for example `19.95`. [parse] reads this text again.
  String get text {
    final digits = unscaled.abs().toString().padLeft(scale + 1, '0');
    final sign = unscaled.isNegative ? '-' : '';
    if (scale == 0) return '$sign$digits';
    return '$sign${digits.substring(0, digits.length - scale)}.${digits.substring(digits.length - scale)}';
  }

  @override
  bool operator ==(Object other) => other is DataDecimal && other.unscaled == unscaled && other.scale == scale;

  @override
  int get hashCode => Object.hash(unscaled, scale);

  /// The decimal as a text, for example `decimal(19.95)`.
  @override
  String toString() => 'decimal($text)';
}

/// A file part of a multipart request. Only a request has this Data value.
///
/// A file has its bytes in memory, or it has a stream of bytes that you can read one time.
final class DataFile {
  /// Makes a file with its [bytes] in memory.
  DataFile.bytes(List<int> bytes, {this.filename, this.declaredType})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
      stream = null,
      length = bytes.length;

  /// Makes a file with a [stream] of bytes. [length] is the number of bytes, if the request tells it.
  const DataFile.stream(Stream<List<int>> this.stream, {this.filename, this.declaredType, this.length}) : bytes = null;

  /// The name of the file that the client sent, or `null`. Do not use it as a path. The client controls it.
  final String? filename;

  /// The media type that the client declared, or `null`. Do not trust it. The client controls it.
  final String? declaredType;

  /// The number of bytes, or `null` if it is not known.
  final int? length;

  /// The bytes of the file, or `null` if the file has a [stream].
  final Uint8List? bytes;

  /// The stream of the bytes of the file, or `null` if the file has its [bytes].
  final Stream<List<int>>? stream;

  /// Two files are equal when they have the same name, type and bytes. A file with a stream is equal only to
  /// itself, because the stream can be read only one time.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DataFile &&
          other.filename == filename &&
          other.declaredType == declaredType &&
          bytes != null &&
          other.bytes != null &&
          DataBytes(bytes!) == DataBytes(other.bytes!);

  @override
  int get hashCode =>
      bytes == null ? identityHashCode(this) : Object.hash(filename, declaredType, Object.hashAll(bytes!));

  /// The name, the type and the length, for example `file("a.png", image/png, 3 bytes)`.
  @override
  String toString() =>
      'file(${filename == null ? 'no name' : '"$filename"'}, ${declaredType ?? 'no type'}, '
      '${length == null ? 'unknown length' : '$length bytes'}${stream == null ? '' : ', stream'})';
}
