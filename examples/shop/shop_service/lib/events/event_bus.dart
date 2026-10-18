/// The bus that the shop publishes its events on.
///
/// Only the effect handlers of `shop_effects.dart` publish on the bus. A request handler records an event, and does
/// not publish it. Thus an event goes out only after its transaction commits.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

/// Publishes the events of the shop to the consumers.
///
/// A real bus sends the event to a broker. It does not throw. A failure is a `Fail`, for example `Unavailable`. The
/// relay then tries the event again.
abstract interface class EventBus {
  /// Publishes the [data] of an event on the [topic]. The [id] is the same on each try of one event.
  Future<Checked<void>> publish(String topic, Object? data, {required String id});
}

/// An [EventBus] that writes each event to the log, as one line of JSON. The shop uses it on a local machine.
///
/// The line has the same fields as a line of the app: `time`, `level` and `message`. It also has the `topic`, the
/// `eventId` and the `data` of the event.
final class LogEventBus implements EventBus {
  /// Makes the bus. It gives each line to [write]. The [now] gives the time of each line.
  LogEventBus({required void Function(String line) write, DateTime Function()? now})
    : _write = write,
      _now = now ?? DateTime.now;

  final void Function(String line) _write;
  final DateTime Function() _now;

  @override
  Future<Checked<void>> publish(String topic, Object? data, {required String id}) async {
    _write(
      jsonEncode({
        'time': _now().toUtc().toIso8601String(),
        'level': 'info',
        'message': 'Published an event.',
        'topic': topic,
        'eventId': id,
        'data': data,
      }),
    );
    return Checked.ok;
  }
}
