/// The rules for flags, times, bytes and the built-in text formats.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../checked.dart';
import '../data_values.dart';
import '../date.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// Returns a `Fail` with `InvalidFormat(format)`. The issue records [data] as the received value.
Fail<T> _invalid<T>(Format format, Object? data) =>
    .new(Issues.of(Issue(InvalidFormat(format), received: Recorded(data))));

/// A rule for a `bool`.
///
/// Under `Coercion.fromText`, the rule also reads the texts `true` and `false`. It does not read other texts, for
/// example `1` or `yes`.
final class Flag extends Schema<bool> {
  /// Makes a rule for a flag.
  const Flag({this.description});

  /// A description for people, or `null`.
  final String? description;

  @override
  Checked<bool> check(ParseContext context, Object? data) => switch ((data, context.coercion)) {
    (final bool b, _) => Pass(b),
    ('true', Coercion.fromText) => const Pass(true),
    ('false', Coercion.fromText) => const Pass(false),
    _ => mismatch(.boolean, data),
  };

  @override
  SchemaDescription describe() => .new('boolean', description: description);
}

/// A rule for a point in time. The result is in UTC.
///
/// The rule accepts a `DataTimestamp` or an RFC 3339 text with a time zone, for example `2026-12-07T09:30:00Z`.
/// JSON writes a timestamp as a text, so the rule reads a text under every coercion. Under `Coercion.store`, it also
/// accepts a `DateTime`. A fraction of a second with more than six digits is cut to microseconds.
///
/// RFC 3339 allows the second 60 for a leap second. `DateTime` has no leap second, so the rule gives the last
/// microsecond of the second 59: `23:59:60Z` becomes `23:59:59.999999Z`. The order of the times stays correct.
///
/// RFC 3339 has the years from 0000 to 9999 only. If the year in UTC is not in this range, the rule gives a `Fail`. Thus
/// the rule can always read the text that a codec writes for its result.
final class Timestamp extends Schema<DateTime> {
  /// Makes a rule for a timestamp.
  const Timestamp({this.description, this.examples = const []});

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values, as RFC 3339 texts.
  final List<String> examples;

  static final _pattern = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[Tt](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(?:([Zz])|([+-])(\d{2}):(\d{2}))$',
  );

  @override
  Checked<DateTime> check(ParseContext context, Object? data) => switch ((data, context.coercion)) {
    (DataTimestamp(:final value), _) => _writable(value, data),
    (final DateTime value, Coercion.store) => _writable(value.toUtc(), data),
    (final String text, _) => _parse(text),
    _ => mismatch(.string, data),
  };

  /// Gives the [utc] time of the [data], or a `Fail` if RFC 3339 cannot write its year.
  static Checked<DateTime> _writable(DateTime utc, Object? data) =>
      utc.year >= 0 && utc.year <= 9999 ? Pass(utc) : _invalid(.timestamp, data);

  static Checked<DateTime> _parse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null) return _invalid(.timestamp, text);
    int part(int group) => int.parse(match[group]!);
    final (year, month, day, hour, minute, parsed) = (part(1), part(2), part(3), part(4), part(5), part(6));
    // A leap second is the second 60 of the minute 59. With a time zone offset, the hour is not always 23.
    final leap = parsed == 60 && minute == 59;
    final second = leap ? 59 : parsed;
    final local = DateTime.utc(year, month, day, hour, minute, second);
    final valid =
        Date(year, month, day).isValid && local.hour == hour && local.minute == minute && local.second == second;
    final offsetHours = match[10] == null ? 0 : part(10);
    final offsetMinutes = match[11] == null ? 0 : part(11);
    if (!valid || offsetHours > 23 || offsetMinutes > 59) return _invalid(.timestamp, text);
    final fraction = leap ? '999999' : (match[7] ?? '').padRight(6, '0').substring(0, 6);
    final offset = Duration(hours: offsetHours, minutes: offsetMinutes) * (match[9] == '-' ? -1 : 1);
    return _writable(local.add(Duration(microseconds: int.parse(fraction))).subtract(offset), text);
  }

  @override
  SchemaDescription describe() => .new(
    'string',
    constraints: const {'format': 'timestamp'},
    description: description,
    examples: examples,
  );
}

/// A rule for a calendar date in the form `YYYY-MM-DD`.
///
/// Under `Coercion.store`, the rule also accepts a `Date` and a `DateTime`. It takes the date of a `DateTime` in
/// the time zone of the `DateTime`.
final class DateOnly extends Schema<Date> {
  /// Makes a rule for a date.
  const DateOnly({this.description, this.examples = const []});

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values, as `YYYY-MM-DD` texts.
  final List<String> examples;

  @override
  Checked<Date> check(ParseContext context, Object? data) => switch ((data, context.coercion)) {
    (final String text, _) => Date.parse(text),
    (final Date date, Coercion.store) => Pass(date),
    (final DateTime value, Coercion.store) => Pass(Date.of(value)),
    _ => mismatch(.string, data),
  };

  @override
  SchemaDescription describe() =>
      .new('string', constraints: const {'format': 'date'}, description: description, examples: examples);
}

/// A rule for a sequence of bytes. The result cannot be changed.
///
/// The rule accepts `DataBytes` or a base64url text, with or without the `=` padding. JSON writes bytes as base64url,
/// so the rule reads a text under every coercion. Under `Coercion.store`, it also accepts a `List<int>`.
final class Bytes extends Schema<Uint8List> {
  /// Makes a rule for bytes, with a minimum of [minLength] and a maximum of [maxLength] bytes.
  const Bytes({this.minLength, this.maxLength, this.description});

  /// The minimum number of bytes, or `null` for no minimum.
  final int? minLength;

  /// The maximum number of bytes, or `null` for no maximum.
  final int? maxLength;

  /// A description for people, or `null`.
  final String? description;

  static final _pattern = RegExp(r'^[A-Za-z0-9_-]*={0,2}$');

  @override
  Checked<Uint8List> check(ParseContext context, Object? data) => switch (_bytesOf(context, data)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final bytes) => passOrFail(_lengthIssues(bytes.length), () => bytes),
  };

  /// Gives the bytes of the [data], or a `Fail` if the [data] is not bytes under the coercion of the [context].
  static Checked<Uint8List> _bytesOf(ParseContext context, Object? data) => switch ((data, context.coercion)) {
    (DataBytes(bytes: final value), _) => Pass(value),
    (final String text, _) => switch (_decode(text)) {
      final decoded? => Pass(decoded),
      null => _invalid(.base64url, text),
    },
    (final List<int> list, Coercion.store) => Pass(Uint8List.fromList(list).asUnmodifiableView()),
    _ => mismatch(.bytes, data),
  };

  /// Gives the issues of [minLength] and [maxLength] for bytes with the [length].
  List<Issue> _lengthIssues(int length) => [
    if (minLength case final min? when length < min) Issue(TooSmall(Bound(measure: .bytes, limit: min))),
    if (maxLength case final max? when length > max) Issue(TooLarge(Bound(measure: .bytes, limit: max))),
  ];

  static Uint8List? _decode(String text) {
    if (!_pattern.hasMatch(text)) return null;
    final unpadded = text.replaceAll('=', '');
    if (unpadded.length % 4 == 1) return null;
    final padded = unpadded.padRight((unpadded.length + 3) ~/ 4 * 4, '=');
    if (text.contains('=') && text != padded) return null;
    try {
      return base64Url.decode(padded).asUnmodifiableView();
    } on FormatException {
      return null;
    }
  }

  @override
  SchemaDescription describe() => .new(
    'bytes',
    constraints: withoutNulls({'minLength': minLength, 'maxLength': maxLength}),
    description: description,
  );
}

/// A rule for a UUID text, for example `0b6e3c1a-4f1e-4c4b-9d6e-2f1a3b4c5d6e`. The result is in lower case.
///
/// The rule accepts all versions, in upper case and in lower case.
final class Uuid extends Schema<String> {
  /// Makes a rule for a UUID.
  const Uuid({this.description, this.examples = const []});

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values.
  final List<String> examples;

  static final _pattern = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

  @override
  Checked<String> check(ParseContext context, Object? data) => switch (data) {
    final String text when _pattern.hasMatch(text) => Pass(text.toLowerCase()),
    final String text => _invalid(.uuid, text),
    _ => mismatch(.string, data),
  };

  @override
  SchemaDescription describe() =>
      .new('string', constraints: const {'format': 'uuid'}, description: description, examples: examples);
}

/// A rule for an email address.
///
/// The rule examines only the form: one `@`, no white space, and a dot in the domain. The maximum length is 254
/// characters. The rule does not change the text, and it does not examine whether the address exists.
final class Email extends Schema<String> {
  /// Makes a rule for an email address.
  const Email({this.description, this.examples = const []});

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values.
  final List<String> examples;

  // A control character is not in an address. A NUL character also makes some databases fail.
  /// The maximum length of an email address (RFC 5321).
  static const _maxEmailLength = 254;

  static final _pattern = RegExp(r'^[^\s@\x00-\x1f\x7f]+@[^\s@.\x00-\x1f\x7f]+(\.[^\s@.\x00-\x1f\x7f]+)+$');

  @override
  Checked<String> check(ParseContext context, Object? data) => switch (data) {
    final String text when text.length <= _maxEmailLength && _pattern.hasMatch(text) => Pass(text),
    final String text => _invalid(.email, text),
    _ => mismatch(.string, data),
  };

  @override
  SchemaDescription describe() => .new(
    'string',
    constraints: const {'format': 'email'},
    description: description,
    examples: examples,
  );
}
