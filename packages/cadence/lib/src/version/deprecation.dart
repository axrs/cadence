/// The uses of deprecated fields and versions, and the headers that tell a client about them.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/headers.dart';
import '../http/http_date.dart';

/// One use of a deprecated field or of a deprecated version in a request.
final class DeprecatedUse {
  /// Makes the use of the field at [field], or of the [version].
  const DeprecatedUse({this.field, this.fieldPattern, this.version, this.since, this.sunset, this.link});

  /// The pointer of the field that the request used, for example `/body/title`, or `null` for a version.
  final String? field;

  /// The pointer of the field in the schema, or `null` for a version.
  ///
  /// Each list index and each map key is `*`, for example `/body/tags/*/name`. The client chooses the indexes and
  /// the keys, so the metric `cadence.deprecated_used` uses this pointer, and not [field].
  final String? fieldPattern;

  /// The version that the request used, or `null` for a field.
  final ApiVersion? version;

  /// The time when the field or the version became deprecated, or `null` if it is not known.
  final DateTime? since;

  /// The time when the field or the version goes away, or `null` if it is not known.
  final DateTime? sunset;

  /// The page that tells how to go to a later version, or `null`.
  final Uri? link;

  /// The use as Data, for the trace note `deprecated_used`. The keys with no value are not there.
  Map<String, Object?> toData() => {
    'field': ?field,
    'fieldPattern': ?fieldPattern,
    if (version case final version?) 'version': '$version',
    'since': ?since?.toIso8601String(),
    'sunset': ?sunset?.toIso8601String(),
  };

  @override
  String toString() => 'DeprecatedUse(${field ?? version ?? 'null'})';
}

/// The sources of a request description, and the start of the pointer of each source.
const _sources = {
  'path': IssuePath.path,
  'query': IssuePath.query,
  'headers': IssuePath.header,
  'cookies': IssuePath.cookie,
  'body': IssuePath.body,
};

/// Whether [description], or a description in it, has the constraint `deprecated: true`.
bool hasDeprecatedField(SchemaDescription description) =>
    description.constraints['deprecated'] == true || description.children.values.any(hasDeprecatedField);

/// Finds each field of [description] with the constraint `deprecated: true` that [parts] has.
///
/// The search goes into objects, lists and maps. It does not go into a union, because the description does not
/// tell which variant the value is. A header name is in lower case.
List<DeprecatedUse> deprecatedFields(SchemaDescription description, RequestParts parts) {
  final values = {
    'path': parts.path,
    'query': parts.query,
    'headers': parts.headers,
    'cookies': parts.cookies,
    'body': parts.body?.data,
  };
  return [
    for (final MapEntry(key: source, value: start) in _sources.entries)
      if ((description.children[source], values[source]) case (final child?, final value?))
        ..._walk((at: start, pattern: start), child, value),
  ];
}

/// The place of a value: the `at` path has the indexes and the keys of the data. The `pattern` path has `*` in place
/// of each of them.
typedef _Where = ({IssuePath at, IssuePath pattern});

/// Gives each deprecated field of [data] at the place [where].
Iterable<DeprecatedUse> _walk(_Where where, SchemaDescription description, Object? data) sync* {
  final constraints = description.constraints;
  if (constraints['deprecated'] == true) {
    yield DeprecatedUse(
      field: where.at.pointer,
      fieldPattern: where.pattern.pointer,
      since: parseIsoDate(constraints['deprecatedSince']),
      sunset: parseIsoDate(constraints['sunset']),
    );
  }
  for (final (place, child, value) in _childrenOf(where, description, data)) {
    yield* _walk(place, child, value);
  }
}

/// Gives the place, the description and the data of each child of [data] that the [description] describes.
Iterable<(_Where, SchemaDescription, Object?)> _childrenOf(
  _Where where,
  SchemaDescription description,
  Object? data,
) sync* {
  switch ((description.type, data)) {
    case ('object', final Map<Object?, Object?> map):
      for (final MapEntry(:key, value: child) in description.children.entries) {
        final name = map.containsKey(key) ? key : key.toLowerCase();
        if (map.containsKey(name)) yield ((at: where.at / key, pattern: where.pattern / key), child, map[name]);
      }
    case ('list', final List<Object?> list):
      if (description.children['item'] case final item?) {
        for (final (index, value) in list.indexed) {
          yield ((at: where.at / index, pattern: where.pattern / '*'), item, value);
        }
      }
    case ('map', final Map<Object?, Object?> map):
      if (description.children['value'] case final value?) {
        for (final MapEntry(:key, value: child) in map.entries) {
          yield ((at: where.at / '${key ?? 'null'}', pattern: where.pattern / '*'), value, child);
        }
      }
  }
}

/// A year and a month, for example `2026-12`.
final _yearMonth = RegExp(r'^(\d{4})-(\d{2})$');

/// Parses an ISO 8601 date of a rule, for example `2027-06-01` or `2026-12`, as a time in UTC.
///
/// A year and a month give the first day of the month. A value that does not parse gives `null`.
DateTime? parseIsoDate(Object? text) {
  if (text is! String) return null;
  if (_yearMonth.firstMatch(text) case final match?) {
    return DateTime.utc(int.parse(match[1]!), int.parse(match[2]!));
  }
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  return parsed.isUtc ? parsed : DateTime.utc(parsed.year, parsed.month, parsed.day, parsed.hour, parsed.minute);
}

/// Adds the headers for the [uses] to [headers]: `Deprecation`, `Sunset` and `Link`.
///
/// - `Deprecation` (RFC 9745) gives the earliest `since` as `@` and the seconds since the epoch. A use with no
///   `since` gives the time [now].
/// - `Sunset` (RFC 8594) gives the earliest `sunset` as an HTTP date, if a use has one.
/// - `Link` gives each page of a use, with `rel="deprecation"`.
///
/// If [uses] is empty, gives [headers].
Headers deprecationHeaders(Headers headers, List<DeprecatedUse> uses, {required DateTime now}) {
  if (uses.isEmpty) return headers;
  DateTime earliest(Iterable<DateTime> times) => times.reduce((a, b) => a.isBefore(b) ? a : b);
  final since = earliest([for (final use in uses) use.since ?? now]);
  var result = headers.set('deprecation', '@${since.toUtc().millisecondsSinceEpoch ~/ 1000}');
  final sunsets = [for (final use in uses) ?use.sunset];
  if (sunsets.isNotEmpty) result = result.set('sunset', formatHttpDate(earliest(sunsets)));
  for (final link in {for (final use in uses) ?use.link}) {
    result = result.add('link', '<$link>; rel="deprecation"');
  }
  return result;
}
