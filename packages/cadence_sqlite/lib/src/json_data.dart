/// Data as JSON text, for a `TEXT` column.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Changes the [data] into JSON text, with the JSON codec of the engine.
///
/// A timestamp, bytes and a decimal become text, the same as in a JSON response. If the [data] is not Data, the
/// result is a `Fail`.
Checked<String> jsonText(Object? data) => switch (const JsonCodec().encode(data)) {
  Fail(:final issues) => Fail(issues),
  Pass(:final value) => Pass(utf8.decode(value.bytes ?? const [])),
};

/// Reads the JSON [text] of a column. A `null` column gives `null`.
Object? fromJsonText(Object? text) => switch (text) {
  final String json => jsonDecode(json) as Object?,
  _ => null,
};
