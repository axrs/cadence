/// The change of Data into the values that `jsonEncode` accepts.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

/// Changes [value] into a value that `jsonEncode` accepts. This function does not throw.
///
/// A timestamp becomes an RFC 3339 text, bytes become base64url, and a decimal becomes its text. A `BigInt` becomes a
/// number if it is safe, and a text if it is not. A number that is not finite becomes its text. A value that is not
/// Data becomes its debug form.
Object? jsonValueOf(Object? value) => switch (value) {
  null || bool() || String() => value,
  double(isFinite: false) => value.toString(),
  num() => value,
  BigInt(isValidInt: true) when value.abs() <= BigInt.from(9007199254740991) => value.toInt(),
  BigInt() => value.toString(),
  DataTimestamp(:final value) => value.toIso8601String(),
  DataBytes(:final bytes) => base64Url.encode(bytes),
  DataDecimal(:final text) => text,
  List<Object?>() => [for (final item in value) jsonValueOf(item)],
  Map<Object?, Object?>() => {
    for (final MapEntry(:key, :value) in value.entries) '${key ?? 'null'}': jsonValueOf(value),
  },
  _ => Data.debug(value),
};
