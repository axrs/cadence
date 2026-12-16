/// Publishers of the events of an app to EventBridge, SNS and SQS.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'event_clients.dart';
import 'sqs_client.dart';

/// The largest id of deduplication and of a group in a FIFO topic or queue.
const _fifoLimit = 128;

/// Publishes each event to an event bus of EventBridge with `PutEvents`.
///
/// The topic of the route is the name or the ARN of the bus. The entry has the source of the event as `Source`, its
/// type as `DetailType`, and the whole CloudEvent as `Detail`. Thus a rule can match `detail.id` or `detail.data`.
/// EventBridge gives each entry its own id; a consumer drops a duplicate with `detail.id`, the id of the effect.
///
/// The role must allow `events:PutEvents` on the bus.
final class EventBridgePublisher implements EventPublisher {
  /// Makes the publisher with the [client].
  const EventBridgePublisher(this.client);

  /// The client of EventBridge.
  final EventBridgeClient client;

  @override
  Future<Checked<void>> publish(CloudEvent event) async => switch (_textOf(event)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final detail) => await _put(event, detail),
  };

  /// Sends the [event] with its JSON [detail] to the bus.
  Future<Checked<void>> _put(CloudEvent event, String detail) async {
    final entry = {
      'EventBusName': event.topic,
      'Source': event.source,
      'DetailType': event.type,
      'Detail': detail,
      'Time': event.time.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond,
    };
    return switch (await client('PutEvents', {
      'Entries': [entry],
    })) {
      Fail(:final issues) => Fail(issues),
      Pass(value: {'FailedEntryCount': final int failed, 'Entries': [final Map<String, Object?> result, ...]})
          when failed > 0 =>
        Fail(Issues.single(UpstreamFailed('events', cause: _causeOf(result)))),
      Pass() => const Pass(null),
    };
  }

  /// Gives the code and the message of the failed [entry] of `PutEvents`.
  static String _causeOf(Map<String, Object?> entry) =>
      '${entry['ErrorCode'] ?? 'no code'}: ${entry['ErrorMessage'] ?? 'no message'}';
}

/// Publishes each event to a topic of SNS with `Publish`.
///
/// The topic of the route is the ARN of the topic. The message is the CloudEvent as JSON. A FIFO topic has an ARN
/// that ends with `.fifo`. For such a topic, the group is the ordering key of the event, or its type. The
/// deduplication id is the id of the effect. Then SNS drops a second attempt of one effect for 5 minutes.
///
/// The role must allow `sns:Publish` on the topic.
final class SnsPublisher implements EventPublisher {
  /// Makes the publisher with the [client].
  const SnsPublisher(this.client);

  /// The client of SNS.
  final SnsClient client;

  @override
  Future<Checked<void>> publish(CloudEvent event) async => switch (_textOf(event)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final message) => (await client('Publish', {
      'TopicArn': event.topic,
      'Message': message,
      if (event.topic.endsWith('.fifo')) ..._fifo('MessageGroupId', 'MessageDeduplicationId', event),
    })).map((_) {}),
  };
}

/// Publishes each event to a queue of SQS with `SendMessage`.
///
/// The topic of the route is the URL of the queue. The body is the CloudEvent as JSON. A FIFO queue has a URL that
/// ends with `.fifo`. For such a queue, the group is the ordering key of the event, or its type. The deduplication id
/// is the id of the effect.
///
/// The role must allow `sqs:SendMessage` on the queue.
final class SqsPublisher implements EventPublisher {
  /// Makes the publisher with the [client].
  const SqsPublisher(this.client);

  /// The client of SQS.
  final SqsClient client;

  @override
  Future<Checked<void>> publish(CloudEvent event) async => switch (_textOf(event)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final body) => (await client('SendMessage', {
      'QueueUrl': event.topic,
      'MessageBody': body,
      if (event.topic.endsWith('.fifo')) ..._fifo('MessageGroupId', 'MessageDeduplicationId', event),
    })).map((_) {}),
  };
}

/// Gives the CloudEvent [event] as JSON text, written with the JSON codec of cadence.
///
/// A timestamp, bytes and a decimal of the data become text, as in a JSON response. If the codec cannot write a
/// value, gives the `Fail` of the codec. Then the publisher sends nothing.
Checked<String> _textOf(CloudEvent event) => StoredData.toText(event.toData());

/// Gives the group and the deduplication id of an [event] in a FIFO topic or queue.
///
/// A key that is longer than the limit of 128 characters gives its SHA-256 in hex: the key stays the same for each
/// attempt.
Map<String, String> _fifo(String group, String deduplication, CloudEvent event) => {
  group: _short(event.orderingKey ?? event.type),
  deduplication: _short(event.id),
};

String _short(String key) => key.length <= _fifoLimit ? key : '${sha256.convert(utf8.encode(key))}';
