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
  ///
  /// A value with a space, a comma or a character that is not ASCII goes in double quotes, and the reader removes
  /// them. A value with `;`, `"`, `\` or a control character cannot be in a cookie. The text does not have that
  /// cookie, so the value cannot add a cookie that the caller did not give.
  static String? cookies(Map<String, Object?> cookies) {
    final parts = [
      for (final MapEntry(:key, :value) in cookies.entries)
        if (of(value) case final text? when !_notInCookie.hasMatch(text))
          _cookieOctets.hasMatch(text) ? '$key=$text' : '$key="$text"',
    ];
    return parts.isEmpty ? null : parts.join('; ');
  }

  /// The characters that a cookie value cannot have, also in double quotes.
  static final _notInCookie = RegExp(r'[;"\\\x00-\x1f\x7f]');

  /// A value of cookie octets only (RFC 6265, section 4.1.1). It needs no quotes.
  static final _cookieOctets = RegExp(r'^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]*$');
}
