/// The export of a contract snapshot as OpenAPI 3.1.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../version/version_policy.dart';
import 'json_schema.dart';

/// Gives the OpenAPI 3.1 document of one version of a service, as JSON values.
///
/// The [snapshot] is the contract snapshot of the version, as `contractSnapshot` gives it: the endpoints by name,
/// each with `method`, `path`, `incoming` and `responses`. The key `@events` is not an endpoint, so the document
/// does not have it.
///
/// * The path parameters and the query parameters come from the parts `path` and `query` of the request.
/// * The body of the request is in each media type of the `consumes` of its endpoint, or else in each of the
///   [mediaTypes]. The body of each response is in each of the [mediaTypes].
/// * A body with a name, for example `OutgoingProduct`, is a schema in `components`, and each use of it is a `$ref`.
/// * A problem response refers to the schema `Problem` in the problem types of the [mediaTypes]. The key
///   `x-<namespace>-issues` lists the documented issue codes, and the description of the response names them.
/// * A constraint that JSON Schema does not have is in the key `x-<namespace>` of its schema.
/// * The [namespace] is the namespace of the app. The default is `cadence`, so the keys are `x-cadence` and
///   `x-cadence-issues`. Give the same namespace to `contractSnapshotData`, so the codes agree with the keys.
/// * Each operation also has the problem responses that the engine can give. A request with parts can give 400, a
///   body can give 415, authentication can give 401, and scopes can give 403. The response `default` is a problem.
/// * The summary of an operation is the name of its endpoint in words, for example `Get product`.
/// * The [servers] are the base URLs of the API. The default `/` is the host of the document.
/// * The [versioning] tells how a client selects the version of the document. [openApiVersioning] gives it from the
///   version policy of the app. A path source adds its prefix to each server, for example `/v2`. A header or a
///   query source adds a parameter with the version to each operation. A deprecated version marks each operation
///   `deprecated`, with its sunset date in `x-sunset`. The default is empty: an app with one version.
///
/// The [routes] are the entries of `RouteListing.toData` by the name of the endpoint. If an endpoint has an entry,
/// its operation has `security`. A route with `Authentication.none` has an empty list, and a route with
/// `Authentication.optional` also accepts no authentication. The [securitySchemes] are the schemes of the app, and
/// each operation with authentication uses each scheme. The default is one scheme `bearer`, a bearer token.
Map<String, Object?> openApiDocument(
  Map<String, Object?> snapshot, {
  required String title,
  required String version,
  List<String> mediaTypes = const ['application/json'],
  Map<String, Map<String, Object?>> routes = const {},
  List<String> servers = const ['/'],
  Map<String, Object?> securitySchemes = const {
    'bearer': {'type': 'http', 'scheme': 'bearer'},
  },
  String namespace = Problem.defaultNamespace,
  Map<String, Object?> versioning = const {},
}) {
  final writer = JsonSchemaWriter(refPrefix: '#/components/schemas/', extension: 'x-$namespace');
  final _OpenApiContext ctx = (writer: writer, mediaTypes: mediaTypes, routes: routes, schemes: securitySchemes.keys);
  final paths = <String, Map<String, Object?>>{};
  final names = [...snapshot.keys.where((name) => !name.startsWith('@'))]..sort();
  for (final name in names) {
    final endpoint = snapshot[name]! as Map<String, Object?>;
    final (path, operation) = _operation(ctx, name, endpoint);
    (paths[path] ??= {})[(endpoint['method']! as String).toLowerCase()] = _versioned(operation, versioning);
  }
  return {
    'openapi': '3.1.0',
    'info': {'title': title, 'version': version},
    'jsonSchemaDialect': jsonSchemaDialect,
    'servers': _serversOf(versioning, servers),
    'paths': paths,
    'components': {
      'schemas': {...writer.definitions, ..._problemSchemas},
      if (routes.isNotEmpty && securitySchemes.isNotEmpty) 'securitySchemes': securitySchemes,
    },
  };
}

/// Gives the server objects of the [servers]. A path prefix of the [versioning] goes at the end of each URL.
List<Object?> _serversOf(Map<String, Object?> versioning, List<String> servers) {
  final prefix = switch (versioning['pathPrefix']) {
    final String prefix => prefix,
    _ => '',
  };
  return [
    for (final url in servers)
      {'url': prefix.isEmpty ? url : '${url.endsWith('/') ? url.substring(0, url.length - 1) : url}$prefix'},
  ];
}

/// Gives the data of the [version] of the [policy] for the `versioning` of [openApiDocument].
///
/// The keys are:
///
/// - `pathPrefix`: the first segment of a path source with the version, for example `/v2`.
/// - `header` and `query`: the name of a header source and of a query source.
/// - `required`: `true` if a request must give the version, and the policy has no path source.
/// - `value`: the text of the version, for example `2`.
/// - `deprecated` and `sunset`: the dates of the version, as RFC 3339 texts.
///
/// A policy with one version and no source gives an empty map. A media type source adds nothing.
Map<String, Object?> openApiVersioning(VersionPolicy policy, ApiVersion version) {
  if (policy.isSingle) return const {};
  final info = policy.infoOf(version);
  String? pathPrefix;
  String? header;
  String? query;
  for (final source in policy.sources) {
    switch (source) {
      case PathVersion(:final pattern):
        pathPrefix ??= pattern.replaceAll('{version}', '$version');
      case HeaderVersion(:final name):
        header ??= name;
      case QueryVersion(:final name):
        query ??= name;
      case MediaTypeParamVersion() || VendorMediaTypeVersion():
    }
  }
  return {
    'pathPrefix': ?pathPrefix,
    'header': ?header,
    'query': ?query,
    'required': pathPrefix == null && policy.whenMissing is RequireVersion,
    'value': '$version',
    'deprecated': ?info?.deprecated?.toUtc().toIso8601String(),
    'sunset': ?info?.sunset?.toUtc().toIso8601String(),
  };
}

/// Gives the [operation] with the version parameters and the deprecation of the [versioning].
Map<String, Object?> _versioned(Map<String, Object?> operation, Map<String, Object?> versioning) {
  if (versioning.isEmpty) return operation;
  final value = versioning['value'];
  Map<String, Object?> parameter(String name, String location) => {
    'name': name,
    'in': location,
    'required': versioning['required'] == true,
    'description': versioning['required'] == true
        ? 'The API version of this document. A request must give a version.'
        : 'The API version of this document. A request with no version gets the default version of the app.',
    'schema': {
      'type': 'string',
      'enum': [value],
    },
  };
  final parameters = [
    ...?operation['parameters'] as List<Object?>?,
    if (versioning['header'] case final String name) parameter(name, 'header'),
    if (versioning['query'] case final String name) parameter(name, 'query'),
  ];
  return {
    ...operation,
    if (parameters.isNotEmpty) 'parameters': parameters,
    if (versioning['deprecated'] != null) 'deprecated': true,
    if (versioning['sunset'] case final String sunset) 'x-sunset': sunset,
  };
}

/// The media types that the [endpoint] accepts in a request body, or `null` for the media types of the app.
List<String>? _consumes(Map<String, Object?> endpoint) => switch (endpoint['consumes']) {
  final List<Object?> types => [...types.whereType<String>()],
  _ => null,
};

/// The paths that a client can select with `?fields=`, or `null` if the [endpoint] allows no selection.
List<String>? _fields(Map<String, Object?> endpoint) => switch (endpoint['fields']) {
  final List<Object?> paths => [...paths.whereType<String>()],
  _ => null,
};

/// The query parameter `fields`: a list of the [paths], with a comma between them. A path with a `-` before it is
/// excluded.
Map<String, Object?> _fieldsParameter(List<String> paths) => {
  'name': FieldSelection.parameter,
  'in': 'query',
  'required': false,
  'description':
      'The fields of the response to keep, with a comma between them. A dot separates the keys of a path. A `-` '
      'before a path removes that field: the response keeps the other fields, or the included fields. In a page, '
      'the fields apply to each item. With no fields, the response is whole.',
  'schema': {
    'type': 'array',
    'items': {
      'type': 'string',
      'enum': [...paths, for (final path in paths) '${FieldSelection.excludePrefix}$path'],
    },
  },
  'style': 'form',
  'explode': false,
};

/// Gives the path and the operation of the endpoint [name], from its entry [endpoint] of the snapshot.
(String, Map<String, Object?>) _operation(_OpenApiContext ctx, String name, Map<String, Object?> endpoint) {
  final route = ctx.routes[name];
  final incoming = descriptionOf(endpoint['incoming']);
  final parameters = _parameters(ctx.writer, incoming, endpoint);
  final operation = {
    'operationId': name,
    'summary': _words(name),
    if (route != null && ctx.schemes.isNotEmpty) 'security': _security(ctx.schemes, route),
    if (parameters.isNotEmpty) 'parameters': parameters,
    if (incoming.children['body'] case final body?)
      'requestBody': {
        'required': incoming.constraints['body'] == 'required',
        'content': {
          for (final type in _consumes(endpoint) ?? ctx.mediaTypes) type: {'schema': ctx.writer.schema(body)},
        },
      },
    'responses': _responses(ctx, endpoint, engine: _engineStatuses(route, incoming, endpoint)),
  };
  // Only a whole segment that starts with `:` is a parameter. The path `/books:search` has no parameter.
  final path = (endpoint['path']! as String).replaceAllMapped(_parameter, (m) => '{${m[1] ?? ''}}');
  return (path, operation);
}

/// Gives the parameters of the path and of the query of the [incoming] description, and the parameter `fields`.
List<Map<String, Object?>> _parameters(
  JsonSchemaWriter writer,
  SchemaDescription incoming,
  Map<String, Object?> endpoint,
) => [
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
  if (_fields(endpoint) case final paths?) _fieldsParameter(paths),
];

/// Gives the security requirements of the [route]: each of the [schemes], with the scopes of the route.
List<Object?> _security(Iterable<String> schemes, Map<String, Object?> route) {
  final scopes = [for (final scope in route['scopes'] as List<Object?>? ?? const []) '$scope'];
  final requirement = {for (final scheme in schemes) scheme: scopes};
  return switch (route['authentication']) {
    'required' => [requirement],
    'optional' => [<String, Object?>{}, requirement],
    _ => <Object?>[],
  };
}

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

/// Gives the name of an endpoint in words, for example `Get product` for `GetProduct`.
String _words(String name) {
  final words = [for (final match in RegExp('[A-Z]+(?![a-z])|[A-Z]?[a-z0-9]+').allMatches(name)) match[0]!];
  if (words.isEmpty) return name;
  return [
    words.first,
    for (final word in words.skip(1)) word == word.toUpperCase() ? word : word.toLowerCase(),
  ].join(' ');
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

/// A segment of a path that is a parameter, for example `:id` in `/books/:id`.
final _parameter = RegExp(r'(?<=/):(\w+)(?=/|$)');

/// The values of a document that each step of the document reads.
///
/// - `writer`: the writer of the JSON Schemas.
/// - `mediaTypes`: the media types of the bodies of the app.
/// - `routes`: the entries of `RouteListing.toData`, by the name of the endpoint.
/// - `schemes`: the names of the security schemes of the app.
typedef _OpenApiContext = ({
  JsonSchemaWriter writer,
  List<String> mediaTypes,
  Map<String, Map<String, Object?>> routes,
  Iterable<String> schemes,
});
