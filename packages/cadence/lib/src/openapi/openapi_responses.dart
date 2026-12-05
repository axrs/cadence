part of 'openapi.dart';

/// Gives the statuses that the engine can answer for the endpoint, before its handler.
Set<int> _engineStatuses(Map<String, Object?>? route, SchemaDescription incoming, Map<String, Object?> endpoint) {
  final authentication = route?['authentication'];
  return {
    if (incoming.children.isNotEmpty || _fields(endpoint) != null) 400,
    if (authentication == 'required' || authentication == 'optional') 401,
    if ((route?['scopes'] as List<Object?>?)?.isNotEmpty ?? false) 403,
    if (incoming.children.containsKey('body')) 415,
  };
}

/// Gives the responses of the endpoint, a problem for each status of the [engine], and the default problem.
Map<String, Object?> _responses(_OpenApiContext ctx, Map<String, Object?> endpoint, {required Set<int> engine}) {
  final responses = endpoint['responses']! as Map<String, Object?>;
  final problem = _problemContent(ctx.mediaTypes);
  return {
    for (final MapEntry(:key, :value) in responses.entries)
      key: _response(ctx, int.parse(key), value! as Map<String, Object?>),
    for (final status in engine)
      if (!responses.containsKey('$status')) '$status': {'description': _reason(status), 'content': problem},
    'default': {'description': 'A problem of the request or of the server', 'content': problem},
  };
}

/// Gives the OpenAPI response for the [status], from the entry [response] of the snapshot.
Map<String, Object?> _response(_OpenApiContext ctx, int status, Map<String, Object?> response) {
  final _OpenApiContext(:writer, :mediaTypes) = ctx;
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
      'content': _problemContent(mediaTypes)
    else if (body != null)
      'content': {
        for (final type in mediaTypes) type: {'schema': writer.schema(descriptionOf(body))},
      },
    if (codes.isNotEmpty) 'x-${writer.extension.substring(2)}-issues': codes,
  };
}

/// Gives the content of a problem body for each media type of [mediaTypes].
Map<String, Object?> _problemContent(List<String> mediaTypes) => {
  for (final type in mediaTypes)
    _problemType(type): {
      'schema': {r'$ref': '#/components/schemas/Problem'},
    },
};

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
