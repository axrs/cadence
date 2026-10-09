/// The AsyncAPI 3.0 document of the events of an app.
library;

import 'package:cadence/cadence.dart' show JsonSchemaWriter, descriptionOf;

/// Gives the AsyncAPI 3.0 document of the [events] of an app, as JSON values.
///
/// Each event comes from the runner of `cadence openapi`: its `name`, its `delivery` (`outbox` or `afterCommit`),
/// whether it is an `analytics` event, and the description of its `schema`. The document has these parts:
///
/// - One channel for each event, with the name of the event as its address.
/// - One `send` operation for each event: the app sends the event.
/// - One message for each event, with its payload as JSON Schema in `components.schemas`.
///
/// Each message has `x-cadence-delivery` and `x-cadence-analytics`. A personal field keeps `personal: true` in
/// `x-cadence`, so a reader can see that the analytics route drops it or changes it into a pseudonym.
Map<String, Object?> asyncApiDocument(
  List<Map<String, Object?>> events, {
  required String title,
  required String version,
}) {
  final writer = JsonSchemaWriter(refPrefix: '#/components/schemas/');
  final sorted = [...events]..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
  final messages = <String, Object?>{};
  final channels = <String, Object?>{};
  final operations = <String, Object?>{};
  for (final event in sorted) {
    final name = '${event['name']}';
    final payload = writer.schema(descriptionOf(event['schema']));
    messages[name] = {
      'name': name,
      'contentType': 'application/json',
      'payload': payload,
      'x-cadence-delivery': event['delivery'],
      'x-cadence-analytics': event['analytics'] == true,
    };
    channels[name] = {
      'address': name,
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
