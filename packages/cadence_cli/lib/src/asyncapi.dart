/// The AsyncAPI 3.0 document of the events of an app.
library;

import 'package:cadence/cadence.dart' show JsonSchemaWriter, descriptionOf;
import 'package:cadence_contract/cadence_contract.dart' show Problem;

/// Gives the AsyncAPI 3.0 document of the [events] of an app, as JSON values.
///
/// Each event comes from the runner of `cadence openapi`. It has a `name` and a `delivery` (`outbox` or
/// `afterCommit`). It also tells if it is an `analytics` event, and it has the description of its `schema`.
///
/// The document has these parts:
///
/// - One channel for each event. The address is the topic of the broker, or the name of the event if the route has
///   no topic.
/// - One `send` operation for each event: the app sends the event.
/// - One message for each event, with its payload as JSON Schema in `components.schemas`.
///
/// Each message has `x-cadence-delivery` and `x-cadence-analytics`. A personal field keeps `personal: true` in
/// `x-cadence`, so a reader can see that the analytics route drops it or changes it into a pseudonym. With a
/// [namespace], the keys are `x-<namespace>-delivery`, `x-<namespace>-analytics` and `x-<namespace>`.
Map<String, Object?> asyncApiDocument(
  List<Map<String, Object?>> events, {
  required String title,
  required String version,
  String namespace = Problem.defaultNamespace,
}) {
  final writer = JsonSchemaWriter(refPrefix: '#/components/schemas/', extension: 'x-$namespace');
  final sorted = [...events]..sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}'));
  final messages = <String, Object?>{};
  final channels = <String, Object?>{};
  final operations = <String, Object?>{};
  for (final event in sorted) {
    final name = '${event['name'] ?? ''}';
    final payload = writer.schema(descriptionOf(event['schema']));
    messages[name] = {
      'name': name,
      'contentType': 'application/json',
      'payload': payload,
      'x-$namespace-delivery': event['delivery'],
      'x-$namespace-analytics': event['analytics'] == true,
    };
    channels[name] = {
      'address': event['topic'] ?? name,
      'messages': {
        name: {r'$ref': '#/components/messages/$name'},
      },
    };
    operations['send$name'] = {
      'action': 'send',
      'channel': {r'$ref': '#/channels/$name'},
      'messages': [
        {r'$ref': '#/channels/$name/messages/$name'},
      ],
    };
  }
  return {
    'asyncapi': '3.0.0',
    'info': {'title': title, 'version': version},
    'channels': channels,
    'operations': operations,
    'components': {'messages': messages, 'schemas': writer.definitions},
  };
}
