/// Data as plain JSON values, for a `jsonb` column.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Changes the [data] into plain JSON values, with the JSON codec of the engine.
///
/// A timestamp, bytes and a decimal become text, the same as in a JSON response. If the [data] is not Data, the
/// result is a `Fail`.
Checked<Object?> jsonData(Object? data) => switch (const JsonCodec().encode(data)) {
  Fail(:final issues) => Fail(issues),
  Pass(:final value) => Pass(jsonDecode(utf8.decode(value.bytes ?? const []))),
};
