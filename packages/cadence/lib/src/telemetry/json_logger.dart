/// JSON logs: one object on each line.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import 'redaction.dart';

/// Writes one line of text. The default is `print`, which writes to the standard output.
typedef LineWriter = void Function(String line);

/// The level of a log record.
enum LogLevel {
  /// Details for a developer.
  debug,

  /// A usual event, for example the summary of a request that passed.
  info,

  /// An event that is not usual, but that the app can continue after.
  warn,

  /// A failure, for example a request with a `5xx` status.
  error,
}

/// A logger that writes each record as one JSON object on one line.
///
/// Each record has the keys `time`, `level` and `message`, then the [context] of the logger, then the fields of the
/// record. A field of the record replaces a context value with the same key.
///
/// Before the logger writes a record, the [redaction] pass applies to all of the record. A log line does not
/// contain a secret, and each text in it is bounded. A value that is not Data shows as its debug form, so the
/// logger does not throw.
final class JsonLogger {
  /// Makes a logger that writes with [write].
  ///
  /// The [context] is in each record, for example `requestId` and `traceId`. The [clock] gives the time of each
  /// record. The default clock is the current UTC time. The [redaction] applies to each record.
  JsonLogger({
    LineWriter write = print,
    Map<String, Object?> context = const {},
    DateTime Function()? clock,
    this.redaction = const Redaction.standard(),
  }) : _write = write,
       context = Map.unmodifiable(context),
       _clock = clock ?? DateTime.now;

  final LineWriter _write;
  final DateTime Function() _clock;

  /// The values in each record of this logger.
  final Map<String, Object?> context;

  /// The rule that removes secrets from each record, and bounds each text.
  final Redaction redaction;

  /// Returns a logger with the same writer, clock and redaction, and with [fields] added to the [context].
  JsonLogger child(Map<String, Object?> fields) =>
      JsonLogger(write: _write, context: {...context, ...fields}, clock: _clock, redaction: redaction);

  /// Writes a record at the [level], with the [message] and the [fields].
  void log(LogLevel level, String message, [Map<String, Object?> fields = const {}]) {
    final record = <String, Object?>{
      'time': _clock().toUtc().toIso8601String(),
      'level': level.name,
      'message': message,
      ...context,
      ...fields,
    };
    _write(jsonEncode(_json(redaction.apply(record))));
  }

  /// Writes a record at the level [LogLevel.debug].
  void debug(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.debug, message, fields);

  /// Writes a record at the level [LogLevel.info].
  void info(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.info, message, fields);

  /// Writes a record at the level [LogLevel.warn].
  void warn(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.warn, message, fields);

  /// Writes a record at the level [LogLevel.error].
  void error(String message, [Map<String, Object?> fields = const {}]) => log(LogLevel.error, message, fields);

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
