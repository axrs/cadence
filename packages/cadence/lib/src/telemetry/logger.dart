/// The logger of an app, its outputs and the formats of its lines.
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

/// The format of the lines of a [LogOutput].
///
/// The same record in each format:
///
/// ```text
/// {"time":"2026-12-08T10:15:00.123Z","level":"info","message":"product.read","requestId":"req_7","productId":"prd_1"}
/// 2026-12-08T10:15:00.123Z INFO  req_7 GET /products/prd_1 product.read productId=prd_1
/// time=2026-12-08T10:15:00.123Z level=info message=product.read requestId=req_7 productId=prd_1
/// ```
enum LogFormat {
  /// One JSON object on each line. This is the default, for a collector.
  jsonl,

  /// One line for a person: the time, the level, the request id, the method, the path and the message, then each
  /// field of the line as `key=value`. The other values of the context of the logger are not in the line.
  text,

  /// The logfmt format: each key of the record as `key=value`, in the same sequence as in JSON.
  logfmt,
}

/// A place that gets the lines of the log, with its own [format] and minimum level.
///
/// ```dart
/// LogPolicy(outputs: [
///   LogOutput(write: collectorLine),
///   LogOutput(write: terminalLine, format: LogFormat.text, minLevel: LogLevel.warn),
/// ])
/// ```
final class LogOutput {
  /// Makes the output. The default writer is `print`, the default format is [LogFormat.jsonl], and the default
  /// [minLevel] is [LogLevel.info].
  const LogOutput({this.write = print, this.format = LogFormat.jsonl, this.minLevel = LogLevel.info});

  /// Writes one line.
  final LineWriter write;

  /// The format of each line.
  final LogFormat format;

  /// The lowest level that this output writes. The output drops a record with a lower level.
  final LogLevel minLevel;

  /// Whether this output writes a record at the [level].
  bool accepts(LogLevel level) => level.index >= minLevel.index;
}

/// A logger that writes each record to its [outputs], each output in its format.
///
/// Each record has the keys `time`, `level` and `message`, then the [context] of the logger, then the fields of the
/// record. The `time` is RFC 3339 in UTC, with milliseconds. A field cannot replace `time`, `level`, `message` or a
/// key of the [context]. If a field has one of these names, the record has it as `fields.<name>`.
///
/// Before an output gets a record, the [redaction] pass applies to all of the record. A log line does not contain
/// a secret, and each text in it is bounded. A value that is not Data shows as its debug form. The logger never
/// throws. If the writer of an output throws, that output drops the record, and the other outputs get it.
///
/// ```dart
/// ctx.logger.info('product.read', {'productId': id});
/// ```
final class Logger {
  /// Makes a logger that writes each record at each level as JSON, with [write].
  ///
  /// The [context] is in each record, for example `requestId` and `traceId`. The [clock] gives the time of each
  /// record. The default clock is the current UTC time. The [redaction] applies to each record.
  Logger({
    LineWriter write = print,
    Map<String, Object?> context = const {},
    DateTime Function()? clock,
    Redaction redaction = const Redaction.standard(),
  }) : this.to(
         [LogOutput(write: write, minLevel: LogLevel.trace)],
         context: context,
         clock: clock,
         redaction: redaction,
       );

  /// Makes a logger that writes to the [outputs]. The other parameters have the same meaning as in [Logger.new].
  Logger.to(
    List<LogOutput> outputs, {
    Map<String, Object?> context = const {},
    DateTime Function()? clock,
    this.redaction = const Redaction.standard(),
  }) : outputs = List.unmodifiable(outputs),
       context = Map.unmodifiable(context),
       _clock = clock ?? DateTime.now;

  /// Makes a logger that drops each record, for example for a unit test of a handler.
  Logger.none() : this.to(const []);

  final DateTime Function() _clock;

  /// The places that get the records.
  final List<LogOutput> outputs;

  /// The values in each record of this logger.
  final Map<String, Object?> context;

  /// The rule that removes secrets from each record, and bounds each text.
  final Redaction redaction;

  /// Returns a logger with the same writer, clock and redaction, and with [fields] added to the [context].
  ///
  /// A key of [fields] replaces the value of the same key in the [context].
  Logger child(Map<String, Object?> fields) =>
      Logger.to(outputs, context: {...context, ...fields}, clock: _clock, redaction: redaction);

  /// Writes a record at the [level], with the [message] and the [fields].
  void log(LogLevel level, String message, [Map<String, Object?> fields = const {}]) {
    if (!outputs.any((output) => output.accepts(level))) return;
    try {
      final record = <String, Object?>{
        'time': _rfc3339Millis(_clock()),
        'level': level.name,
        'message': message,
        ...context,
        for (final MapEntry(:key, :value) in fields.entries) _isFixed(key) ? 'fields.$key' : key: value,
      };
      final data = _json(redaction.apply(record))! as Map<String, Object?>;
      for (final output in outputs) {
        if (!output.accepts(level)) continue;
        try {
          output.write(switch (output.format) {
            LogFormat.jsonl => jsonEncode(data),
            LogFormat.text => _text(data),
            LogFormat.logfmt => [for (final MapEntry(:key, :value) in data.entries) '$key=${_value(value)}'].join(' '),
          });
        } on Object {
          // Drop the line of this output. A log must not stop the request.
        }
      }
    } on Object {
      // Drop the record. A log must not stop the request.
    }
  }

  /// The [data] as one line for a person. The head has the time, the level, the request id, the method, the path
  /// and the message. Each key that is not in the head and not in the [context] follows as `key=value`.
  String _text(Map<String, Object?> data) {
    const head = {'time', 'level', 'requestId', 'method', 'path', 'message'};
    return [
      data['time'],
      '${data['level']}'.toUpperCase().padRight(5),
      for (final key in ['requestId', 'method', 'path']) ?data[key],
      data['message'],
      for (final MapEntry(:key, :value) in data.entries)
        if (!head.contains(key) && !context.containsKey(key)) '$key=${_value(value)}',
    ].join(' ');
  }

  /// The text of [value] in a `key=value` pair. A text with a space, `=`, `"` or a backslash is in quotes, as in JSON.
  static String _value(Object? value) {
    final text = switch (value) {
      String() => value,
      null || num() || bool() => '$value',
      _ => jsonEncode(value),
    };
    return text.isEmpty || text.contains(RegExp(r'[\s="\\]')) ? jsonEncode(text) : text;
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
