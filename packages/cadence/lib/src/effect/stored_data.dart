/// The form of Data that a store keeps: plain JSON values, or JSON text.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/json_codec.dart';

/// The codec of the Data that a store keeps as JSON.
///
/// Each store that keeps Data uses this codec, with the JSON codec of the engine. Thus a timestamp, bytes and a
/// decimal become text, the same as in a JSON response. A replay thus gives the same Data from each store.
abstract final class StoredData {
  /// Changes the [data] into plain JSON values, for example for a `jsonb` column.
  ///
  /// If the [data] is not Data, the result is a `Fail`. This method does not throw.
  static Checked<Object?> toJson(Object? data) => toText(data).map<Object?>(jsonDecode);

  /// Changes the [data] into JSON text, for example for a `TEXT` column.
  ///
  /// If the [data] is not Data, the result is a `Fail`. This method does not throw.
  static Checked<String> toText(Object? data) => switch (const JsonCodec().encode(data)) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => Pass(utf8.decode(value.bytes ?? const [])),
  };

  /// Reads the JSON [text] that [toText] gave.
  ///
  /// If the [text] is not a string, or if it is not JSON, the result is `null`. This method does not throw.
  static Object? fromText(Object? text) {
    if (text is! String) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}
