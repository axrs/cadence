part of 'json_schema.dart';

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
