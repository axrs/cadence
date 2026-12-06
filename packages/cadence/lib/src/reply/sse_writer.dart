/// The items of a `StreamedPayload` as Server-Sent Events.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/codec.dart';
import '../codec/json_codec.dart';
import '../http/media_type.dart';
import 'stream_body.dart';

/// Writes the items as Server-Sent Events (`text/event-stream`), so a browser can read them with `EventSource`.
///
/// Each item is one event. Its `data:` line is the JSON of the item. If the item implements [SseEvent], the event
/// also has its `id:`, `event:` and `retry:` lines. The problem that ends a stream is the event `error`, with the
/// JSON of the problem. Each line ends with LF, and a blank line ends each event.
final class SseWriter implements ItemWriter {
  /// Makes the writer. The [json] codec writes the Data of each event.
  const SseWriter({this.json = const JsonCodec()});

  /// The media type `text/event-stream`.
  static const type = MediaType('text', 'event-stream');

  /// The bytes of a heartbeat: an empty comment line. A browser does not give it to the page.
  static const heartbeatBytes = [0x3A, 0x0A, 0x0A];

  /// The codec that writes the JSON of the `data:` lines.
  final Codec json;

  @override
  MediaType get mediaType => type;

  @override
  Checked<List<int>> item(Object? data) => event(data, null);

  /// Gives the bytes of the event of the item [value], with the Data [data].
  ///
  /// If [value] implements [SseEvent], the event has its id, its name and its retry time.
  ///
  /// If [data] cannot be JSON, gives a `Fail`.
  Checked<List<int>> event(Object? data, Object? value) => _json(data).map((text) {
    final lines = StringBuffer();
    if (value case final SseEvent meta) {
      if (meta.eventId case final id?) lines.write('id: ${_field(id)}\n');
      if (meta.eventType case final name?) lines.write('event: ${_field(name)}\n');
      if (meta.retry case final retry?) lines.write('retry: ${retry.inMilliseconds}\n');
    }
    lines.write('data: $text\n\n');
    return utf8.encode(lines.toString());
  });

  @override
  Checked<List<int>> problem(Object? problem, {required String code, String? requestId}) =>
      _json(problem).map((text) => utf8.encode('event: error\ndata: $text\n\n'));

  Checked<String> _json(Object? data) => json.encode(data).map((body) => utf8.decode(body.bytes ?? const []));

  /// Removes each line break from the value of a field. A line break would start a new field.
  static String _field(String value) => value.replaceAll(_lineBreak, ' ');

  static final _lineBreak = RegExp('[\r\n]');
}
