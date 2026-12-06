/// The bytes of a `StreamedPayload`: NDJSON, the sequence of a codec, CSV, or Server-Sent Events.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/codec.dart';
import '../http/media_type.dart';
import 'payload.dart';
import 'sse_writer.dart';

/// Writes the items of one stream in one form. A writer can keep state, so use a new writer for each stream.
abstract interface class ItemWriter {
  /// The media type of the stream.
  MediaType get mediaType;

  /// Gives the bytes of the item with the Data [data].
  ///
  /// If the writer cannot encode [data], gives a `Fail`.
  Checked<List<int>> item(Object? data);

  /// Gives the bytes of the problem that ends the stream. The [problem] is the Data of the problem.
  ///
  /// If the writer cannot encode the [problem], gives a `Fail`.
  Checked<List<int>> problem(Object? problem, {required String code, String? requestId});
}

/// Writes the items with the sequence of a [SequenceCodec].
final class SequenceWriter implements ItemWriter {
  /// Makes the writer for the [codec].
  const SequenceWriter(this.codec);

  /// The codec.
  final SequenceCodec codec;

  @override
  MediaType get mediaType => codec.sequenceType;

  @override
  Checked<List<int>> item(Object? data) => codec.encodeItem(data);

  @override
  Checked<List<int>> problem(Object? problem, {required String code, String? requestId}) =>
      codec.encodeProblemItem(problem);
}

/// Writes the items as CSV (RFC 4180), with a header row.
///
/// The keys of the first item are the columns. A later item that has no value for a column gives an empty cell. A
/// nested object or list goes in its cell as JSON. A decimal gives its text, and bytes give base64url, as in JSON.
/// An item that is not an object has the one column `value`. The problem row is `#error,<code>,<requestId>`. Each
/// row ends with CR LF.
final class CsvWriter implements ItemWriter {
  /// Makes the writer.
  CsvWriter();

  /// The media type `text/csv`.
  static const type = MediaType('text', 'csv');

  List<String>? _columns;

  @override
  MediaType get mediaType => type;

  @override
  Checked<List<int>> item(Object? data) {
    final values = data is Map<String, Object?> ? data : {'value': data};
    final text = StringBuffer();
    final columns = _columns ??= () {
      final keys = values.keys.toList();
      text.write(_row([for (final key in keys) _neutral(key)]));
      return keys;
    }();
    text.write(_row([for (final column in columns) _cell(values[column])]));
    return Pass(utf8.encode(text.toString()));
  }

  @override
  Checked<List<int>> problem(Object? problem, {required String code, String? requestId}) =>
      Pass(utf8.encode(_row(['#error', code, requestId ?? ''])));

  static String _row(List<String> cells) => '${cells.map(_quote).join(',')}\r\n';

  /// Puts a `'` before a [text] that starts with `=`, `+`, `-`, `@`, a tab or a carriage return. The full-width
  /// forms of `=`, `+`, `-` and `@` also get the `'`, because some spreadsheet programs read them as the ASCII forms.
  /// The cells of the header row also get the `'`, because a key can come from a client.
  ///
  /// A spreadsheet program reads such a cell as a formula, and a formula can send the values of the cells to another
  /// site (CSV injection). With the `'`, the program shows the text. A number keeps its sign, because a number cell
  /// is not a formula.
  static String _neutral(String text) => text.startsWith(_formulaStart) ? "'$text" : text;

  /// The first characters of a cell that a spreadsheet program reads as the start of a formula.
  static final _formulaStart = RegExp('[=+\\-@\t\r\uFF1D\uFF0B\uFF0D\uFF20]');

  /// Puts the [cell] in quotes if it has a comma, a quote or a line break. A quote in the cell becomes two quotes.
  static String _quote(String cell) => cell.contains(_quoted) ? '"${cell.replaceAll('"', '""')}"' : cell;

  /// The characters that put a cell in quotes.
  static final _quoted = RegExp('[,"\r\n]');

  static String _cell(Object? value) => switch (value) {
    null => '',
    String() => _neutral(value),
    Map<Object?, Object?>() || List<Object?>() => jsonEncode(_plain(value)),
    _ => '${_plain(value) ?? ''}',
  };

  /// Changes [value] into a value that `jsonEncode` accepts, as the JSON codec does: a decimal gives its text, and
  /// bytes give base64url. A value of another type gives its text. This function does not call [_cell], so it ends.
  static Object? _plain(Object? value) => switch (value) {
    Map<Object?, Object?>() => {for (final MapEntry(:key, :value) in value.entries) '${key ?? 'null'}': _plain(value)},
    List<Object?>() => [for (final item in value) _plain(item)],
    null || String() || bool() || int() => value,
    double(isFinite: true) => value,
    DataTimestamp(:final value) => value.toUtc().toIso8601String(),
    DataDecimal(:final text) => text,
    DataBytes(:final bytes) => base64Url.encode(bytes),
    _ => '$value',
  };
}

/// Gives the bytes of the items of [payload] with the [writer].
///
/// The function checks each item with the contract of the payload. An item can be a `Fail` or not agree with
/// the contract, or the stream can give an error. Then the function sends the problem item of [problem] and stops. It then
/// calls [failed] with the issues. The function does not throw.
Stream<List<int>> streamBody<T>(
  ItemWriter writer,
  StreamedPayload<T> payload, {
  required Object? Function(Issues issues) problem,
  String? requestId,
  void Function(Issues issues)? failed,
}) async* {
  Issues? issues;
  try {
    await for (final item in payload.items) {
      switch (_written(writer, payload, item)) {
        case Pass(:final value):
          yield value;
        case Fail(issues: final found):
          issues = found;
      }
      if (issues != null) break;
    }
  } on Object catch (error, stackTrace) {
    issues = Issues.single(Unexpected(error, stackTrace));
  }
  if (issues == null) return;
  failed?.call(issues);
  // The client sees only the public form of an internal issue.
  final code = issues.publicCode;
  if (writer.problem(problem(issues), code: code, requestId: requestId) case Pass(:final value)) yield value;
}

/// Gives the bytes of one [item] of the [payload]: its Data, written with the [writer]. An item of Server-Sent
/// Events also gives its value to the writer.
Checked<List<int>> _written<T>(ItemWriter writer, StreamedPayload<T> payload, Checked<T> item) => item.andThen(
  (value) =>
      payload.item.encode(value).andThen((data) => writer is SseWriter ? writer.event(data, value) : writer.item(data)),
);

/// Gives the bytes of [body], and the bytes of [beat] each time that [body] gives no bytes for the time [every].
///
/// The function stops the heartbeat when [body] ends, and when the client cancels the stream. While the client
/// pauses the stream, the function sends no heartbeat.
Stream<List<int>> withHeartbeat(Duration every, List<int> beat, Stream<List<int>> body) =>
    _Heartbeat(every, beat, body).stream;

/// A stream of the bytes of a body, with a heartbeat while the body gives no bytes.
final class _Heartbeat {
  _Heartbeat(this.every, this.beat, this.body) {
    _out
      ..onListen = _listen
      ..onPause = _pause
      ..onResume = _resume
      ..onCancel = _cancel;
  }

  final Duration every;
  final List<int> beat;
  final Stream<List<int>> body;

  final StreamController<List<int>> _out = StreamController();

  /// The subscription to the body, after the client listens.
  final List<StreamSubscription<List<int>>> _source = [];

  /// The timer of the next heartbeat, if there is one.
  final List<Timer> _timer = [];

  /// The bytes of the body and the heartbeats.
  Stream<List<int>> get stream => _out.stream;

  /// Starts the time again. If the time passes, sends a heartbeat.
  void _schedule() {
    _stopTimer();
    _timer.add(
      Timer(every, () {
        _out.add(beat);
        _schedule();
      }),
    );
  }

  void _stopTimer() {
    for (final timer in _timer) {
      timer.cancel();
    }
    _timer.clear();
  }

  void _listen() {
    _schedule();
    final source = body.listen(
      (chunk) {
        _out.add(chunk);
        _schedule();
      },
      onError: _out.addError,
      onDone: () {
        _stopTimer();
        unawaited(_out.close());
      },
    );
    _source.add(source);
  }

  void _pause() {
    _stopTimer();
    for (final source in _source) {
      source.pause();
    }
  }

  void _resume() {
    for (final source in _source) {
      source.resume();
    }
    _schedule();
  }

  /// Stops the heartbeat and cancels the body. Do not wait for the cancel of the body. A generator stops only at
  /// its next item, and a quiet stream can have no next item for a long time.
  void _cancel() {
    _stopTimer();
    for (final source in _source) {
      unawaited(source.cancel());
    }
  }
}
