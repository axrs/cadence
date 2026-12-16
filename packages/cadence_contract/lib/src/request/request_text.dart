/// The texts of the parts of a request that a client sends.
library;

import 'dart:convert';

import '../data_values.dart';

/// A value of a query parameter that the client cannot send, with the [reason].
///
/// `RequestText.query` gives it. Put it in `ClientRequestParts.query` as it is: the client refuses the request.
final class UnsendableText {
  /// Makes the value with the [reason].
  const UnsendableText(this.reason);

  /// Why the client cannot send the value.
  final String reason;

  @override
  String toString() => 'UnsendableText($reason)';
}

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
  /// comma between the items. An item that has no text, for example `null`, is not in the result. A list with no
  /// text gives `null`, so the parameter is absent.
  ///
  /// The server splits a CSV list at each comma, and removes the spaces at the ends of each item. Thus if [csv] is
  /// `true` and an item has a comma or a space at an end, the result is an [UnsendableText]. The client refuses
  /// the request, and does not send a different list.
  static Object? query(Object? data, {bool csv = false}) => switch (data) {
    final List<Object?> items => switch ([for (final item in items) ?of(item)]) {
      [] => null,
      final texts when csv && texts.any(_changedByCsv) => const UnsendableText(
        'an item of a CSV list has a comma, or a space at an end. The server would read a different list.',
      ),
      final texts when csv => texts.join(','),
      final texts => texts,
    },
    _ => of(data),
  };

  /// Gives one text for the list [data], with a comma between the items, for a path parameter or a header.
  ///
  /// Gives `null` if the list has no text, or if an item has a comma or a space at an end. Then the client does not
  /// send a value that the server reads differently. A value that is not a list gives the text of [of].
  static String? csv(Object? data) => switch (query(data, csv: true)) {
    final String text => text,
    _ => null,
  };

  /// Gives `true` if the server reads the [text] differently in a CSV list.
  static bool _changedByCsv(String text) => text.contains(',') || text.trim() != text;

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
