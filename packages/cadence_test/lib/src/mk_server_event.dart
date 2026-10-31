/// One Server-Sent Event of a response, as a browser reads it.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// One event of a `text/event-stream` body: its [id], its [event] name, its [data] and its [retry] time.
final class MkServerEvent {
  /// Makes the event.
  const MkServerEvent({required this.data, this.id, this.event = 'message', this.retry});

  /// The value of the `id:` field, or `null` if the event has no id.
  final String? id;

  /// The value of the `event:` field. If the event has no name, it is `message`, as in a browser.
  final String event;

  /// The Data of the `data:` lines, decoded as JSON.
  final Object? data;

  /// The value of the `retry:` field, or `null`.
  final Duration? retry;

  /// Reads each event of the [text] of a `text/event-stream` body.
  ///
  /// A comment line, which starts with `:`, is not an event. If the data of an event is not JSON, returns a `Fail`.
  static Checked<List<MkServerEvent>> parse(String text) {
    final events = <MkServerEvent>[];
    for (final block in text.replaceAll('\r\n', '\n').split('\n\n')) {
      String? id;
      var event = 'message';
      Duration? retry;
      final data = <String>[];
      for (final line in const LineSplitter().convert(block)) {
        if (line.startsWith(':')) continue;
        final colon = line.indexOf(':');
        final name = colon < 0 ? line : line.substring(0, colon);
        final value = colon < 0 ? '' : line.substring(colon + 1).replaceFirst(RegExp('^ '), '');
        switch (name) {
          case 'id':
            id = value;
          case 'event':
            event = value;
          case 'data':
            data.add(value);
          case 'retry':
            if (int.tryParse(value) case final ms?) retry = Duration(milliseconds: ms);
        }
      }
      if (data.isEmpty) continue;
      switch (const JsonCodec().decode(utf8.encode(data.join('\n')))) {
        case Pass(:final value):
          events.add(MkServerEvent(data: value, id: id, event: event, retry: retry));
        case Fail(:final issues):
          return Fail(issues);
      }
    }
    return Pass(events);
  }

  @override
  String toString() => 'MkServerEvent(${id ?? '-'}, $event, ${Data.debug(data)})';
}
