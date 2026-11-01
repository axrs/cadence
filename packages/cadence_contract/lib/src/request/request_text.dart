/// The texts of the parts of a request that a client sends.
library;

import 'dart:convert';

import '../data_values.dart';

/// Changes Data into the texts of a path parameter, a query parameter, a header or a cookie.
///
/// A `toRequest` function uses these functions to make `ClientRequestParts`. The generated `toRequest` uses them,
/// and a hand-written `toRequest` can use them too. Each text is the text that the request reader parses again.
abstract final class RequestText {
  /// Gives the text of one value of Data, or `null` if [data] is `null` or is not one value.
  ///
  /// A text stays the same. A number and a flag give their Dart text. A timestamp gives its RFC 3339 text in UTC,
  /// bytes give base64url, and a decimal gives its text.
  static String? of(Object? data) => switch (data) {
    final String text => text,
    final num number => '$number',
    final bool flag => '$flag',
    final BigInt number => '$number',
    DataTimestamp(:final value) => value.toUtc().toIso8601String(),
    DataDecimal(:final text) => text,
    DataBytes(:final bytes) => base64Url.encode(bytes),
    _ => null,
  };

  /// Gives the value of a query parameter, or `null` if the client must not send the parameter.
  ///
  /// A list gives a list of texts, one parameter for each item. If [csv] is `true`, a list gives one text with a
  /// comma between the items. An empty list gives `null`, so the parameter is absent.
  static Object? query(Object? data, {bool csv = false}) => switch (data) {
    List<Object?>(isEmpty: true) => null,
    // The case with `when` must come before the case of each list.
    // ignore: prefer-specific-cases-first
    final List<Object?> items when csv => items.map(of).join(','),
    final List<Object?> items => [for (final item in items) of(item) ?? ''],
    _ => of(data),
  };

  /// Gives the value of the header `Cookie` for the [cookies], or `null` if no cookie has a value.
  static String? cookies(Map<String, Object?> cookies) {
    final parts = [
      for (final MapEntry(:key, :value) in cookies.entries)
        if (of(value) case final text?) '$key=$text',
    ];
    return parts.isEmpty ? null : parts.join('; ');
  }
}
