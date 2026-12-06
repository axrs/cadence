/// The events that an app publishes to a broker, in the envelope of CloudEvents 1.0.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// One event in the envelope of [CloudEvents 1.0](https://cloudevents.io), and the topic of the broker.
///
/// `EffectRoute.publish` makes the event from an outbox effect. The [id] is the id of the effect, so each attempt of
/// one effect has the same id, and a consumer can drop a duplicate.
final class CloudEvent {
  /// Makes the event.
  const CloudEvent({
    required this.id,
    required this.type,
    required this.source,
    required this.time,
    required this.topic,
    required this.data,
    this.traceparent,
    this.orderingKey,
  });

  /// The id of the event: the id of the effect.
  final String id;

  /// The type of the event: the name of the contract.
  final String type;

  /// The source of the event, a URI reference, for example `/shop_service`.
  final String source;

  /// The time that the handler recorded the event.
  final DateTime time;

  /// The topic of the broker: for example the name of an event bus, the ARN of a topic, or the URL of a queue.
  final String topic;

  /// The Data of the event, from its contract.
  final Object? data;

  /// The W3C `traceparent` of the request that recorded the event, or `null`.
  final String? traceparent;

  /// The key of the sequence of the event, or `null`. A broker with groups, for example a FIFO queue, uses it.
  final String? orderingKey;

  /// The envelope as Data, in the JSON format of CloudEvents. The `traceparent` is an extension attribute.
  Map<String, Object?> toData() => {
    'specversion': '1.0',
    'id': id,
    'type': type,
    'source': source,
    'time': time.toUtc().toIso8601String(),
    'datacontenttype': 'application/json',
    'traceparent': ?traceparent,
    'data': data,
  };

  @override
  String toString() => 'CloudEvent($type, $id, $topic)';
}

/// Sends events to a broker, for example EventBridge, SNS, SQS or Kafka.
///
/// A publisher does not throw. If the broker does not take the event, give a `Fail`, for example with
/// `UpstreamFailed` or `Unavailable`. Then the relay tries the effect again.
abstract interface class EventPublisher {
  /// Sends the [event] to its topic.
  ///
  /// If the publisher cannot send the event, gives a `Fail`.
  Future<Checked<void>> publish(CloudEvent event);
}
