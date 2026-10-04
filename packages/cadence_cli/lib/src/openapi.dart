/// The export of a contract snapshot as OpenAPI 3.1.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'json_schema.dart';

/// Gives the OpenAPI 3.1 document of one version of a service, as JSON values.
///
/// The [snapshot] is the contract snapshot of the version, as `contractSnapshot` gives it: the endpoints by name,
/// each with `method`, `path`, `incoming` and `responses`. The key `@events` is not an endpoint, so the document
/// does not have it.
///
/// * The path parameters and the query parameters come from the parts `path` and `query` of the request.
/// * The body of the request and of each response is in each of the [mediaTypes].
/// * A body with a name, for example `OutgoingProduct`, is a schema in `components`, and each use of it is a `$ref`.
/// * A problem response refers to the schema `Problem` in the problem types of the [mediaTypes]. The key
///   `x-cadence-issues` lists the documented issue codes, and the description of the response names them.
Map<String, Object?> openApiDocument(
  Map<String, Object?> snapshot, {
  required String title,
  required String version,
  List<String> mediaTypes = const ['application/json'],
}) {
  final writer = JsonSchemaWriter(refPrefix: '#/components/schemas/');
  final paths = <String, Map<String, Object?>>{};
  final names = [...snapshot.keys.where((name) => !name.startsWith('@'))]..sort();
  for (final name in names) {
    final endpoint = snapshot[name]! as Map<String, Object?>;
    final (path, operation) = _operation(name, endpoint, writer, mediaTypes);
    (paths[path] ??= {})[(endpoint['method']! as String).toLowerCase()] = operation;
  }
  return {
    'openapi': '3.1.0',
    'info': {'title': title, 'version': version},
    'jsonSchemaDialect': jsonSchemaDialect,
    'paths': paths,
    'components': {
      'schemas': {...writer.definitions, ..._problemSchemas},
    },
  };
}

(String, Map<String, Object?>) _operation(
  String name,
  Map<String, Object?> endpoint,
  JsonSchemaWriter writer,
  List<String> mediaTypes,
) {
  final incoming = descriptionOf(endpoint['incoming']);
  final parameters = [
    for (final source in ['path', 'query'])
      if (incoming.children[source] case final part?)
        for (final MapEntry(key: field, value: schema) in part.children.entries)
          {
            'name': field,
            'in': source,
            'required': source == 'path' || _required(part).contains(field),
            'schema': writer.schema(schema),
            if (schema.constraints['csv'] == true) ...{'style': 'form', 'explode': false},
          },
  ];
  final responses = endpoint['responses']! as Map<String, Object?>;
  final operation = {
    'operationId': name,
    if (parameters.isNotEmpty) 'parameters': parameters,
    if (incoming.children['body'] case final body?)
      'requestBody': {
        'required': incoming.constraints['body'] == 'required',
        'content': {
          for (final type in mediaTypes) type: {'schema': writer.schema(body)},
        },
      },
    'responses': {
      for (final MapEntry(:key, :value) in responses.entries)
        key: _response(int.parse(key), value! as Map<String, Object?>, writer, mediaTypes),
    },
  };
  final path = (endpoint['path']! as String).replaceAllMapped(RegExp(r':(\w+)'), (m) => '{${m[1]}}');
  return (path, operation);
}

Map<String, Object?> _response(
  int status,
  Map<String, Object?> response,
  JsonSchemaWriter writer,
  List<String> mediaTypes,
) {
  final codes = [for (final code in response['problem'] as List<Object?>? ?? const []) '$code'];
  final body = response['body'];
  final headers = [for (final header in response['headers'] as List<Object?>? ?? const []) '$header'];
  final problem = response.containsKey('problem');
  return {
    'description': problem && codes.isNotEmpty ? '${_reason(status)}: ${codes.join(', ')}' : _reason(status),
    if (headers.isNotEmpty)
      'headers': {
        for (final header in headers)
          header: {
            'schema': {'type': 'string'},
          },
      },
    if (problem)
      'content': {
        for (final type in mediaTypes)
          _problemType(type): {
            'schema': {r'$ref': '#/components/schemas/Problem'},
          },
      }
    else if (body != null)
      'content': {
        for (final type in mediaTypes) type: {'schema': writer.schema(descriptionOf(body))},
      },
    if (codes.isNotEmpty) 'x-cadence-issues': codes,
  };
}

/// Gives the `SchemaDescription` of [data], the form that `SchemaDescription.toData` gives.
SchemaDescription descriptionOf(Object? data) {
  final map = data! as Map<String, Object?>;
  return SchemaDescription(
    map['type']! as String,
    name: map['name'] as String?,
    constraints: {...?map['constraints'] as Map<String, Object?>?},
    children: {
      for (final MapEntry(:key, :value) in (map['children'] as Map<String, Object?>? ?? const {}).entries)
        key: descriptionOf(value),
    },
    description: map['description'] as String?,
    examples: [...?map['examples'] as List<Object?>?],
  );
}

List<Object?> _required(SchemaDescription part) => part.constraints['required'] as List<Object?>? ?? const [];

/// The problem type of the body type [type], for example `application/problem+json` for `application/json`.
String _problemType(String type) => switch (type.split('/')) {
  ['application', final subtype] => 'application/problem+${subtype.split('+').last}',
  _ => type,
};

String _reason(int status) => _reasons[status] ?? 'Status $status';

const _reasons = {
  200: 'OK',
  201: 'Created',
  202: 'Accepted',
  204: 'No Content',
  300: 'Multiple Choices',
  301: 'Moved Permanently',
  302: 'Found',
  303: 'See Other',
  304: 'Not Modified',
  307: 'Temporary Redirect',
  308: 'Permanent Redirect',
  400: 'Bad Request',
  401: 'Unauthorized',
  402: 'Payment Required',
  403: 'Forbidden',
  404: 'Not Found',
  405: 'Method Not Allowed',
  406: 'Not Acceptable',
  409: 'Conflict',
  410: 'Gone',
  412: 'Precondition Failed',
  413: 'Content Too Large',
  415: 'Unsupported Media Type',
  422: 'Unprocessable Content',
  428: 'Precondition Required',
  429: 'Too Many Requests',
  500: 'Internal Server Error',
  503: 'Service Unavailable',
  504: 'Gateway Timeout',
};

/// The schemas of a problem of RFC 9457, with the `issues` of cadence, as `Problem.toData` writes them.
const _problemSchemas = <String, Object?>{
  'Problem': {
    'type': 'object',
    'description': 'A problem of RFC 9457. The issues have every problem of the request.',
    'properties': {
      'type': {'type': 'string', 'format': 'uri-reference'},
      'title': {'type': 'string'},
      'status': {'type': 'integer'},
      'detail': {'type': 'string'},
      'instance': {'type': 'string'},
      'requestId': {'type': 'string'},
      'issues': {
        'type': 'array',
        'items': {r'$ref': '#/components/schemas/Issue'},
      },
    },
    'required': ['type', 'title', 'status', 'issues'],
  },
  'Issue': {
    'type': 'object',
    'properties': {
      'code': {'type': 'string'},
      'source': {'type': 'string'},
      'pointer': {'type': 'string'},
      'message': {'type': 'string'},
      'params': {'type': 'object'},
      'received': <String, Object?>{},
      'hint': {'type': 'object'},
      'severity': {'type': 'string'},
      'causes': {
        'type': 'array',
        'items': {r'$ref': '#/components/schemas/Issue'},
      },
    },
    'required': ['code', 'source'],
  },
};
