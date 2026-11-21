/// A fake [EventPublisher] that keeps each published event in memory.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// An [EventPublisher] that keeps each event, for the tests of `EffectRoute.publish`.
///
/// Set [failure] to make each call give a `Fail` with these issues. Then the relay tries the effect again. Set it
/// to `null` to take the events again.
final class FakeEventPublisher implements EventPublisher {
  /// Makes the publisher with no events.
  FakeEventPublisher();

  /// The events that the publisher took, in sequence.
  final events = <CloudEvent>[];

  /// The issues that each call gives, or `null` to take the events.
  Issues? failure;

  /// The number of calls, also the calls that failed.
  int calls = 0;

  /// The events on the [topic], in sequence.
  List<CloudEvent> on(String topic) => [
    for (final event in events)
      if (event.topic == topic) event,
  ];

  @override
  Future<Checked<void>> publish(CloudEvent event) async {
    calls++;
    if (failure case final issues?) return Fail(issues);
    events.add(event);
    return const Pass(null);
  }
}
