/// The export of schema descriptions as JSON Schema 2020-12.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

/// The URI of the dialect of JSON Schema that [JsonSchemaWriter] writes.
const jsonSchemaDialect = 'https://json-schema.org/draft/2020-12/schema';

/// Changes the description of a schema into JSON Schema 2020-12, as JSON values.
///
/// A description with a name, for example a contract, goes into the definitions one time. Each use of it is a
/// `$ref` to `#/$defs/<name>`. A `Lazy` rule gives a `$ref` to the name that it has. The first reference has the
/// shape, and the shape goes into the definitions with the name of the `Lazy` rule.
///
/// JSON Schema has no form for some constraints of cadence, for example `trim` or the scale of a decimal. They go
/// into the keyword `x-cadence`, so the export loses no information. A validator ignores this keyword.
///
/// ```dart
/// final writer = JsonSchemaWriter();
/// final document = writer.document(OutgoingProduct.contract.describe());
/// ```
final class JsonSchemaWriter {
  /// Makes a writer with no definitions.
  ///
  /// The constraints that JSON Schema does not have go into the key [extension]. The default is `x-cadence`. Give
  /// `x-<namespace>` for the namespace of the app.
  JsonSchemaWriter({this.refPrefix = r'#/$defs/', this.extension = 'x-cadence'});

  /// The key of the constraints that JSON Schema does not have, for example `x-cadence`.
  final String extension;

  /// The start of each `$ref`. OpenAPI uses `#/components/schemas/`.
  final String refPrefix;

  final Map<String, Map<String, Object?>> _definitions = {};

  /// The schemas of the descriptions with a name, by name, in the sequence of their first use.
  Map<String, Map<String, Object?>> get definitions => .unmodifiable(_definitions);

  /// Gives a JSON Schema document for [description], with `$schema` and the definitions that it uses.
  ///
  /// If [description] has a name, the document has it as `title`, and the schema is in the document, not in the
  /// definitions.
  Map<String, Object?> document(SchemaDescription description) {
    var root = _schema(description);
    // A `Lazy` rule can use the name of the root. The root is not in the definitions, so the `$ref` is `#`.
    if (description.name case final name?) root = _rootRefs(root, '$refPrefix$name') as Map<String, Object?>;
    final definitions = {
      for (final MapEntry(:key, :value) in _definitions.entries)
        if (key != description.name) key: value,
    };
    return {
      r'$schema': jsonSchemaDialect,
      'title': ?description.name,
      ...root,
      if (definitions.isNotEmpty) r'$defs': definitions,
    };
  }

  /// Gives the schema of [description]. If the description has a name, the result is a `$ref`, and the schema goes
  /// into [definitions].
  Map<String, Object?> schema(SchemaDescription description) => switch (description.name) {
    final name? => _named(name, description),
    null => _schema(description),
  };

  /// Gives the keyword `dependentRequired` of the groups of the constraint `together`, or `null` if there is no group.
  ///
  /// Each key of a group requires the other keys of the group, so a client that sends one key must send all of them.
  static Map<String, Object?>? _dependentRequired(Object? groups) {
    final dependent = <String, Set<String>>{};
    for (final group in groups is List<Object?> ? groups : const <Object?>[]) {
      final keys = group is List<Object?> ? group.whereType<String>().toList() : const <String>[];
      for (final key in keys) {
        (dependent[key] ??= {}).addAll(keys.where((other) => other != key));
      }
    }
    if (dependent.isEmpty) return null;
    return {for (final MapEntry(:key, :value) in dependent.entries) key: value.toList()};
  }

  Map<String, Object?> _named(String name, SchemaDescription description) {
    if (!_definitions.containsKey(name)) {
      // Reserve the name before the children, so a child that uses the name again does not loop.
      _definitions[name] = const {};
      _definitions[name] = _schema(description);
    }
    return {r'$ref': '$refPrefix$name'};
  }

  Map<String, Object?> _schema(SchemaDescription description) {
    final keywords = _Keywords(description.constraints);
    final nullable = keywords.remove('nullable') == true;
    _typeKeywords(description, keywords);
    keywords
      ..take('default')
      ..flag('deprecated', to: 'deprecated');
    final extra = {
      if (!_knownTypes.contains(description.type)) 'type': description.type,
      for (final MapEntry(:key, :value) in keywords.rest.entries) key: _json(value),
    };
    final described = {
      ...keywords.schema,
      'description': ?description.description,
      if (description.examples.isNotEmpty) 'examples': _json(description.examples),
      if (extra.isNotEmpty) extension: extra,
    };
    return nullable ? _nullable(described) : described;
  }

  /// Adds the keywords of the type of [description] to the [keywords].
  void _typeKeywords(SchemaDescription description, _Keywords keywords) {
    if (_fixedTypes[description.type] case final fixed?) return keywords.schema.addAll(fixed);
    switch (description.type) {
      case 'string':
        _stringKeywords(keywords);
      case 'integer' || 'number':
        keywords.schema['type'] = description.type;
        keywords.takeAll(const ['minimum', 'maximum', 'multipleOf']);
      case 'list':
        _listKeywords(description, keywords);
      case 'map':
        _mapKeywords(description, keywords);
      case 'object' || 'request':
        _objectKeywords(description, keywords);
      case 'union':
        _unionKeywords(description, keywords);
      case 'ref':
        _refKeywords(description, keywords);
    }
  }

  /// Adds the `$ref` of a reference, and puts its shape into the definitions.
  void _refKeywords(SchemaDescription description, _Keywords keywords) {
    final name = '${keywords.remove('name') ?? 'null'}';
    if (description.children['shape'] case final shape?) _named(name, shape);
    keywords.schema[r'$ref'] = '$refPrefix$name';
  }

  /// Adds the keywords of a string. The format `timestamp` is `date-time` in JSON Schema.
  static void _stringKeywords(_Keywords keywords) {
    keywords
      ..schema['type'] = 'string'
      ..takeAll(const ['minLength', 'maxLength', 'pattern', 'enum']);
    if (keywords.remove('format') case final String format) {
      keywords.schema['format'] = const {'timestamp': 'date-time'}[format] ?? format;
    }
  }

  void _listKeywords(SchemaDescription description, _Keywords keywords) {
    keywords.schema['type'] = 'array';
    if (description.children['item'] case final item?) keywords.schema['items'] = schema(item);
    keywords
      ..takeAll(const ['minItems', 'maxItems'])
      ..flag('unique', to: 'uniqueItems');
  }

  void _mapKeywords(SchemaDescription description, _Keywords keywords) {
    keywords.schema['type'] = 'object';
    if (description.children['value'] case final value?) keywords.schema['additionalProperties'] = schema(value);
    if (description.children['key'] case final key?) keywords.schema['propertyNames'] = schema(key);
    keywords.take('maxKeys', to: 'maxProperties');
  }

  /// Adds the keywords of an object or of a request.
  ///
  /// A request has the parts `path`, `query` and `body`. Its constraint `body` is `required` or `optional`. The
  /// constraint `together` stays in the extension too. JSON Schema cannot tell that the keys of a group are all
  /// `null` or all with values.
  void _objectKeywords(SchemaDescription description, _Keywords keywords) {
    final schema = keywords.schema..['type'] = 'object';
    if (description.children.isNotEmpty) {
      schema['properties'] = {
        for (final MapEntry(:key, :value) in description.children.entries) key: this.schema(value),
      };
    }
    keywords.take('required');
    if (description.type == 'request') {
      if (keywords.remove('body') == 'required') schema['required'] = ['body'];
    } else if (keywords.remove('strict') != false) {
      schema['additionalProperties'] = false;
    }
    if (_dependentRequired(keywords.rest['together']) case final dependent?) schema['dependentRequired'] = dependent;
  }

  void _unionKeywords(SchemaDescription description, _Keywords keywords) {
    final discriminator = keywords.rest['discriminator'] as String?;
    keywords.schema['oneOf'] = [
      for (final MapEntry(:key, :value) in description.children.entries)
        discriminator == null ? schema(value) : _variant(discriminator, key, value),
    ];
  }

  /// Gives the [described] schema that also accepts `null`.
  static Map<String, Object?> _nullable(Map<String, Object?> described) {
    if (described['type'] case final String type) {
      return {
        ...described,
        'type': [type, 'null'],
      };
    }
    return {
      'anyOf': [
        described,
        {'type': 'null'},
      ],
    };
  }

  /// The schema of the [variant] of a union, with the [discriminator] as a `const` of the [key].
  Map<String, Object?> _variant(String discriminator, String key, SchemaDescription variant) {
    final inner = _schema(variant);
    final properties = inner['properties'] as Map<String, Object?>? ?? const {};
    final required = inner['required'] as List<Object?>? ?? const [];
    return {
      ...inner,
      'title': variant.name ?? key,
      'properties': {
        discriminator: {'const': key},
        ...properties,
      },
      'required': [discriminator, ...required],
    };
  }
}

/// Changes each `$ref` to [target] in [value] into a `$ref` to the root, `#`.
Object? _rootRefs(Object? value, String target) => switch (value) {
  Map<String, Object?>() => {
    for (final MapEntry(:key, :value) in value.entries)
      key: key == r'$ref' && value == target ? '#' : _rootRefs(value, target),
  },
  List<Object?>() => [for (final item in value) _rootRefs(item, target)],
  _ => value,
};

/// Changes Data into a JSON value, as `JsonCodec` writes it.
Object? _json(Object? value) => switch (value) {
  null || bool() || String() || int() || double() => value,
  BigInt() => value.toString(),
  DataTimestamp(:final value) => value.toIso8601String(),
  DataBytes(:final bytes) => base64Url.encode(bytes),
  DataDecimal(:final text) => text,
  List<Object?>() => [for (final item in value) _json(item)],
  Map<String, Object?>() => {for (final MapEntry(:key, :value) in value.entries) key: _json(value)},
  _ => '$value',
};

/// The keywords of the types that have no constraints.
const _fixedTypes = <String, Map<String, Object?>>{
  'decimal': {'type': 'string', 'format': 'decimal'},
  'boolean': {'type': 'boolean'},
  'bytes': {'type': 'string', 'contentEncoding': 'base64url'},
  'file': {'type': 'string', 'format': 'binary'},
};

/// The types that have keywords in JSON Schema. Another type goes into the extension.
final _knownTypes = {
  ..._fixedTypes.keys,
  'string',
  'integer',
  'number',
  'list',
  'map',
  'object',
  'request',
  'union',
  'ref',
};

/// The keywords of one schema, and the constraints of the description that are not keywords yet.
final class _Keywords {
  _Keywords(Map<String, Object?> constraints) : rest = Map.of(constraints);

  /// The constraints that are not keywords yet. They go into the extension.
  final Map<String, Object?> rest;

  /// The keywords of the schema.
  final Map<String, Object?> schema = {};

  /// Removes the constraint [key], and gives its value.
  Object? remove(String key) => rest.remove(key);

  /// Moves the constraint [from] into the schema as [to], if it is there.
  void take(String from, {String? to}) {
    if (rest.remove(from) case final value?) schema[to ?? from] = _json(value);
  }

  /// Moves each constraint of [keys] into the schema.
  void takeAll(List<String> keys) {
    for (final key in keys) {
      take(key);
    }
  }

  /// If the constraint [from] is `true`, sets the keyword [to] to `true`.
  void flag(String from, {required String to}) {
    if (rest.remove(from) == true) schema[to] = true;
  }
}
