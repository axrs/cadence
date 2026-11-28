/// A logger for tests that keeps each line as a record, and the matcher `hasLog`.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:matcher/matcher.dart';

/// One line of a log, as a record.
final class LogRecord {
  /// Reads the record from one JSON [line]. If the line is not a JSON object, the record has only the [line].
  factory LogRecord.parse(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return LogRecord._(line);
    }
    if (decoded case final Map<String, Object?> map) {
      final level = LogLevel.values.where((level) => level.name == map['level']).firstOrNull;
      return LogRecord._(
        line,
        level: level,
        message: '${map['message'] ?? ''}',
        time: '${map['time'] ?? ''}',
        fields: {
          for (final MapEntry(:key, :value) in map.entries)
            if (key != 'time' && key != 'level' && key != 'message') key: value,
        },
      );
    }
    return LogRecord._(line);
  }

  const LogRecord._(this.line, {this.level, this.message = '', this.time = '', this.fields = const {}});

  /// The line as the logger wrote it.
  final String line;

  /// The level, or `null` if the line has no known level.
  final LogLevel? level;

  /// The message, for example `product.read`.
  final String message;

  /// The time, in RFC 3339.
  final String time;

  /// Each other key of the line: the fields of the request and the fields of the line.
  final Map<String, Object?> fields;

  /// The value of the field [key], or `null`.
  Object? operator [](String key) => fields[key];

  @override
  String toString() => line;
}

/// A logger for a unit test that keeps each line as a [LogRecord] in [records]. It keeps each level.
///
/// ```dart
/// final logs = MkLogger();
/// final ctx = RequestContext(requestId: 'req_1', endpoint: getProduct, logger: logs.logger);
/// await handler.handle('prd_1', ctx);
/// expect(logs.records, contains(hasLog(level: LogLevel.info, message: 'product.read')));
/// ```
final class MkLogger {
  /// Makes the logger. Each record has the [context]. The [clock] gives the time of each record.
  MkLogger({Map<String, Object?> context = const {}, DateTime Function()? clock}) : _context = context, _clock = clock;

  final Map<String, Object?> _context;
  final DateTime Function()? _clock;

  /// The records, in the sequence that the logger wrote them.
  final List<LogRecord> records = [];

  /// The output that adds each line to [records], at each level.
  late final LogOutput output = LogOutput(write: _add, minLevel: .trace);

  /// The logger to give to the code under test.
  late final Logger logger = Logger.to([output], context: _context, clock: _clock);

  void _add(String line) => records.add(LogRecord.parse(line));
}

/// Matches a [LogRecord] with the [level], the [message] and each of the [fields].
///
/// Each argument is a value or a matcher. A field that you do not give can have any value.
///
/// ```dart
/// expect(app.logs, contains(hasLog(level: LogLevel.info, message: 'product.read', fields: {'productId': 'prd_1'})));
/// ```
Matcher hasLog({Object? level, Object? message, Map<String, Object?> fields = const {}}) =>
    _HasLog(level == null ? null : wrapMatcher(level), message == null ? null : wrapMatcher(message), {
      for (final MapEntry(:key, :value) in fields.entries) key: wrapMatcher(value),
    });

final class _HasLog extends Matcher {
  const _HasLog(this.level, this.message, this.fields);

  final Matcher? level;
  final Matcher? message;
  final Map<String, Matcher> fields;

  @override
  bool matches(Object? item, Map<dynamic, dynamic> matchState) =>
      item is LogRecord &&
      (level?.matches(item.level, matchState) ?? true) &&
      (message?.matches(item.message, matchState) ?? true) &&
      fields.entries.every((field) => item.fields.containsKey(field.key) && field.value.matches(item[field.key], {}));

  @override
  Description describe(Description description) {
    final parts = [
      // A `StringDescription` gives the text of its description.
      // ignore: avoid-default-tostring
      if (level case final level?) StringDescription('level ').addDescriptionOf(level).toString(),
      // A `StringDescription` gives the text of its description.
      // ignore: avoid-default-tostring
      if (message case final message?) StringDescription('message ').addDescriptionOf(message).toString(),
      for (final MapEntry(:key, :value) in fields.entries)
        // A `StringDescription` gives the text of its description.
        // ignore: avoid-default-tostring
        StringDescription('$key ').addDescriptionOf(value).toString(),
    ];
    return description.add('a log record with ${parts.isEmpty ? 'any value' : parts.join(', ')}');
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<dynamic, dynamic> matchState,
    bool verbose,
  ) => item is LogRecord
      ? mismatchDescription.add('is the line ${item.line}')
      : mismatchDescription.add('is not a LogRecord');
}
