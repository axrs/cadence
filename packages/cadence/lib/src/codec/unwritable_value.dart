/// The parts of an encode that the codecs share.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

/// Gives the text of a Data scalar that has no form of its own in a text format, or `null` for other values.
///
/// * A `DataTimestamp` gives an RFC 3339 text in UTC.
/// * A `DataBytes` gives a base64url text.
/// * A `DataDecimal` gives its text, for example `"19.90"`.
///
/// The JSON codec and the XML codec use this function, so that the two formats give the same text.
String? dataText(Object? value) => switch (value) {
  DataTimestamp(:final value) => value.toIso8601String(),
  DataBytes(:final bytes) => base64Url.encode(bytes),
  DataDecimal(:final text) => text,
  _ => null,
};

/// The location of a value in the walk of an encoder: a stack of list indexes and map keys.
///
/// The walk adds a segment before it writes a child, and removes the segment after. An encoder makes the JSON
/// pointer only when it cannot write a value. Thus a response with no error does not make a pointer for each value.
final class ValuePath {
  final _segments = <Object>[];

  /// Adds the list index or the map key [segment] at the end of the path.
  void enter(Object segment) => _segments.add(segment);

  /// Removes the last segment of the path.
  void leave() => _segments.removeLast();

  /// The JSON pointer of the location, for example `/items/0/a~1b`. The root gives an empty text.
  String get pointer => _segments.map(_pointerSegment).join();

  static String _pointerSegment(Object segment) => switch (segment) {
    final String key => '/${FieldKey(key).escaped}',
    _ => '/$segment',
  };
}

/// A value that a codec cannot write. The message gives the location and the type, but not the value.
///
/// The walk of a codec throws it, and [guard] catches it in the `encode` method. It does not leave the codec.
final class UnwritableValue implements Exception {
  /// Makes the error for [value] at the JSON pointer [at], in the [format], for example `JSON`.
  ///
  /// A `double` is a number that is not finite. Each other value is a type that the format cannot write.
  UnwritableValue(Object? value, {required String at, required String format})
    : message = value is double
          ? 'The number at "$at" is not finite. $format cannot write it.'
          : 'The value at "$at" is a ${value.runtimeType}. $format cannot write it.';

  /// The text of the error, with the JSON pointer of the value.
  final String message;

  /// Calls [write], and gives its result.
  ///
  /// If [write] throws an [UnwritableValue], returns a `Fail` with `Unexpected` and an `ArgumentError` of the
  /// [message]. If [write] throws a different error, returns a `Fail` with `Unexpected` and that error. This method
  /// does not throw.
  static Checked<T> guard<T>(T Function() write) {
    try {
      return Pass(write());
    } on UnwritableValue catch (error) {
      return Fail(Issues.single(Unexpected(ArgumentError(error.message))));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  @override
  String toString() => 'UnwritableValue: $message';
}
