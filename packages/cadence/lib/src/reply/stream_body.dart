/// The bytes of a `StreamedPayload`: NDJSON, the sequence of a codec, CSV, or Server-Sent Events.
library;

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
  Checked<List<int>> item(Object? data);

  /// Gives the bytes of the problem that ends the stream. The [problem] is the Data of the problem.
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
/// nested object or list goes in its cell as JSON. An item that is not an object has the one column `value`. The
/// problem row is `#error,<code>,<requestId>`. Each row ends with CR LF.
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
      text.write(_row(keys));
      return keys;
    }();
    text.write(_row([for (final column in columns) _cell(values[column])]));
    return Pass(utf8.encode(text.toString()));
  }

  @override
  Checked<List<int>> problem(Object? problem, {required String code, String? requestId}) =>
      Pass(utf8.encode(_row(['#error', code, requestId ?? ''])));

  static String _row(List<String> cells) => '${cells.map(_quote).join(',')}\r\n';

  /// Puts the [cell] in quotes if it has a comma, a quote or a line break. A quote in the cell becomes two quotes.
  static String _quote(String cell) => cell.contains(RegExp('[,"\r\n]')) ? '"${cell.replaceAll('"', '""')}"' : cell;

  static String _cell(Object? value) => switch (value) {
    null => '',
    String() => value,
    num() || bool() => '$value',
    DataTimestamp(:final value) => value.toUtc().toIso8601String(),
    DataDecimal() => '$value',
    _ => jsonEncode(_plain(value)),
  };

  static Object? _plain(Object? value) => switch (value) {
    Map<Object?, Object?>() => {for (final MapEntry(:key, :value) in value.entries) '$key': _plain(value)},
    List<Object?>() => [for (final item in value) _plain(item)],
    null || String() || num() || bool() => value,
    _ => _cell(value),
  };
}

/// Gives the bytes of the items of [payload] with the [writer].
///
/// The function checks each item with the contract of the payload. If an item is a `Fail`, does not agree with
/// the contract, or the stream gives an error, the function sends the problem item of [problem] and stops. It then
/// calls [failed] with the issues. The function does not throw.
Stream<List<int>> streamBody<T>(
  StreamedPayload<T> payload,
  ItemWriter writer, {
  required Object? Function(Issues issues) problem,
  String? requestId,
  void Function(Issues issues)? failed,
}) async* {
  Issues? issues;
  try {
    await for (final item in payload.items) {
      final written = item.andThen(
        (value) => payload.item
            .encode(value)
            .andThen((data) => writer is SseWriter ? writer.event(data, value) : writer.item(data)),
      );
      switch (written) {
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
  if (issues case final issues?) {
    failed?.call(issues);
    // The client sees only the public form of an internal issue.
    final code = issues.public.first.kind.descriptor.code;
    if (writer.problem(problem(issues), code: code, requestId: requestId) case Pass(:final value)) yield value;
  }
}
