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

  Map<String, Object?> _schema(SchemaDescription d) {
    final c = Map<String, Object?>.of(d.constraints);
    final extra = <String, Object?>{};
    // Moves the constraint [from] into the schema as [to], if it is there.
    Map<String, Object?> take(Map<String, Object?> schema, String from, [String? to]) {
      if (c.remove(from) case final value?) schema[to ?? from] = _json(value);
      return schema;
    }

    final nullable = c.remove('nullable') == true;
    final schema = <String, Object?>{};
    switch (d.type) {
      case 'string':
        schema['type'] = 'string';
        for (final key in ['minLength', 'maxLength', 'pattern', 'enum']) {
          take(schema, key);
        }
        if (c.remove('format') case final String format) {
          schema['format'] = const {'timestamp': 'date-time'}[format] ?? format;
        }
      case 'integer' || 'number':
        schema['type'] = d.type;
        for (final key in ['minimum', 'maximum', 'multipleOf']) {
          take(schema, key);
        }
      case 'decimal':
        schema
          ..['type'] = 'string'
          ..['format'] = 'decimal';
      case 'boolean':
        schema['type'] = 'boolean';
      case 'bytes':
        schema
          ..['type'] = 'string'
          ..['contentEncoding'] = 'base64url';
      case 'file':
        schema
          ..['type'] = 'string'
          ..['format'] = 'binary';
      case 'list':
        schema['type'] = 'array';
        if (d.children['item'] case final item?) schema['items'] = this.schema(item);
        take(schema, 'minItems');
        take(schema, 'maxItems');
        if (c.remove('unique') == true) schema['uniqueItems'] = true;
      case 'map':
        schema['type'] = 'object';
        if (d.children['value'] case final value?) schema['additionalProperties'] = this.schema(value);
        if (d.children['key'] case final key?) schema['propertyNames'] = this.schema(key);
        take(schema, 'maxKeys', 'maxProperties');
      case 'object' || 'request':
        schema['type'] = 'object';
        if (d.children.isNotEmpty) {
          schema['properties'] = {
            for (final MapEntry(:key, :value) in d.children.entries) key: this.schema(value),
          };
        }
        take(schema, 'required');
        if (d.type == 'request') {
          // A request has the parts `path`, `query` and `body`. The constraint `body` is `required` or `optional`.
          if (c.remove('body') == 'required') schema['required'] = ['body'];
        } else if (c.remove('strict') != false) {
          schema['additionalProperties'] = false;
        }
        // The constraint `together` stays in the extension too, because JSON Schema cannot tell that the keys of a
        // group are all `null` or all with values.
        if (_dependentRequired(c['together']) case final dependent?) schema['dependentRequired'] = dependent;
      case 'union':
        final discriminator = c['discriminator'] as String?;
        schema['oneOf'] = [
          for (final MapEntry(:key, :value) in d.children.entries)
            discriminator == null ? this.schema(value) : _variant(discriminator, key, value),
        ];
      case 'ref':
        final name = '${c.remove('name') ?? 'null'}';
        if (d.children['shape'] case final shape?) _named(name, shape);
        schema[r'$ref'] = '$refPrefix$name';
      default:
        extra['type'] = d.type;
    }
    if (c.remove('default') case final fallback?) schema['default'] = _json(fallback);
    if (c.remove('deprecated') == true) schema['deprecated'] = true;
    extra.addAll({for (final MapEntry(:key, :value) in c.entries) key: _json(value)});
    final described = {
      ...schema,
      'description': ?d.description,
      if (d.examples.isNotEmpty) 'examples': _json(d.examples),
      if (extra.isNotEmpty) extension: extra,
    };
    if (!nullable) return described;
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
