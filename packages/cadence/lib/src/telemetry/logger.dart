/// The logger of an app: one JSON object on each line.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import 'redaction.dart';

/// Writes one line of text. The default is `print`, which writes to the standard output.
typedef LineWriter = void Function(String line);

/// The level of a log record: the six severities of the OpenTelemetry log model, from the lowest to the highest.
enum LogLevel {
  /// Very small steps, for example each call to a store.
  trace,

  /// Details for a developer.
  debug,

  /// A usual event, for example the summary of a request that passed.
  info,

  /// An event that is not usual, but that the app can continue after.
  warn,

  /// A failure, for example a request with a `5xx` status.
  error,

  /// A failure after which the app cannot continue.
  fatal,
}

/// A logger that writes each record as one JSON object on one line.
///
/// Each record has the keys `time`, `level` and `message`, then the [context] of the logger, then the fields of the
/// record. The `time` is RFC 3339 in UTC, with milliseconds. A field cannot replace `time`, `level`, `message` or a
/// key of the [context]. If a field has one of these names, the record has it as `fields.<name>`.
///
/// Before the logger writes a record, the [redaction] pass applies to all of the record. A log line does not
/// contain a secret, and each text in it is bounded. A value that is not Data shows as its debug form. The logger
/// never throws. If the writer throws, the logger drops the record.
///
/// ```dart
/// ctx.logger.info('product.read', {'productId': id});
/// ```
final class Logger {
  /// Makes a logger that writes with [write].
  ///
  /// The [context] is in each record, for example `requestId` and `traceId`. The [clock] gives the time of each
  /// record. The default clock is the current UTC time. The [redaction] applies to each record.
  Logger({
    LineWriter write = print,
    Map<String, Object?> context = const {},
    DateTime Function()? clock,
    this.redaction = const Redaction.standard(),
  }) : _write = write,
       context = Map.unmodifiable(context),
       _clock = clock ?? DateTime.now;

  /// Makes a logger that drops each record, for example for a unit test of a handler.
  Logger.none() : this(write: _drop);

  static void _drop(String line) {}

  final LineWriter _write;
  final DateTime Function() _clock;

  /// The values in each record of this logger.
  final Map<String, Object?> context;

  /// The rule that removes secrets from each record, and bounds each text.
  final Redaction redaction;

  /// Returns a logger with the same writer, clock and redaction, and with [fields] added to the [context].
  ///
  /// A key of [fields] replaces the value of the same key in the [context].
  Logger child(Map<String, Object?> fields) =>
      Logger(write: _write, context: {...context, ...fields}, clock: _clock, redaction: redaction);

  /// Writes a record at the [level], with the [message] and the [fields].
  void log(LogLevel level, String message, [Map<String, Object?> fields = const {}]) {
    try {
      final record = <String, Object?>{
        'time': _rfc3339Millis(_clock()),
        'level': level.name,
        'message': message,
        ...context,
        for (final MapEntry(:key, :value) in fields.entries) _isFixed(key) ? 'fields.$key' : key: value,
      };
      _write(jsonEncode(_json(redaction.apply(record))));
    } on Object {
      // Drop the record. A log must not stop the request.
    }
  }

  bool _isFixed(String key) => key == 'time' || key == 'level' || key == 'message' || context.containsKey(key);

  /// Writes a record at the level [LogLevel.trace].
  void trace(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.trace, message, fields);

  /// Writes a record at the level [LogLevel.debug].
  void debug(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.debug, message, fields);

  /// Writes a record at the level [LogLevel.info].
  void info(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.info, message, fields);

  /// Writes a record at the level [LogLevel.warn].
  void warn(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.warn, message, fields);

  /// Writes a record at the level [LogLevel.error].
  void error(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.error, message, fields);

  /// Writes a record at the level [LogLevel.fatal].
  void fatal(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.fatal, message, fields);

  /// Changes [value] into a value that `jsonEncode` accepts.
  ///
  /// A timestamp becomes an RFC 3339 text, bytes become base64, and a decimal becomes its text. A `BigInt` becomes a
  /// number if it is safe, and a text if it is not. A value that is not Data becomes its debug form.
  static Object? _json(Object? value) => switch (value) {
    null || bool() || String() => value,
    double(isFinite: false) => value.toString(),
    num() => value,
    BigInt(isValidInt: true) when value.abs() <= BigInt.from(9007199254740991) => value.toInt(),
    BigInt() => value.toString(),
    DataTimestamp(:final value) => value.toIso8601String(),
    DataBytes(:final bytes) => base64.encode(bytes),
    DataDecimal(:final text) => text,
    List<Object?>() => [for (final item in value) _json(item)],
    Map<String, Object?>() => {for (final MapEntry(:key, :value) in value.entries) key: _json(value)},
    _ => Data.debug(value),
  };
}

/// Gives [time] in RFC 3339, in UTC, with milliseconds, for example `2026-12-08T10:15:00.123Z`.
String _rfc3339Millis(DateTime time) {
  final utc = time.toUtc();
  return DateTime.utc(
    utc.year,
    utc.month,
    utc.day,
    utc.hour,
    utc.minute,
    utc.second,
    utc.millisecond,
  ).toIso8601String();
}
