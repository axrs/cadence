/// The Data of a contract snapshot: the description of each endpoint of an app in one version.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effect_registry.dart';
import '../route/route.dart';

/// The key of the event contracts in a contract snapshot. An endpoint name cannot start with `@`.
const contractEventsKey = '@events';

/// Gives the contract snapshot of the [routes] and the [effects] in the [version], as JSON values.
///
/// The snapshot keeps only the endpoints that serve the [version], in the sequence of their names. It does not keep a
/// hidden route. For each endpoint,
/// it keeps the method, the path, the description of the incoming request, and the responses by status. If you give
/// the [effects], the snapshot also keeps the contract of each outbox route, by its name, in [contractEventsKey].
///
/// The documented codes of a problem response are in the [namespace], as the client sees them.
///
/// `openApiDocument` makes the OpenAPI document of a version from this Data. The Data values that JSON does not
/// have become texts, as in `JsonCodec`.
Map<String, Object?> contractSnapshotData(
  Iterable<Route<Object?, Object?>> routes, {
  ApiVersion version = const ApiVersion.major(1),
  EffectRegistry<Object?>? effects,
  String namespace = Problem.defaultNamespace,
}) {
  final endpoints = [
    for (final route in routes)
      if (!route.hidden && route.endpoint.versions.contains(version)) route.endpoint,
  ]..sort((a, b) => a.name.compareTo(b.name));
  final events = [
    for (final route in effects?.routes ?? const <EffectRoute<Object?>>[])
      if (route.describe() case final description?) (route.name, description),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final data = {
    for (final endpoint in endpoints) endpoint.name: _describe(endpoint, version, namespace),
    if (events.isNotEmpty) contractEventsKey: {for (final (name, description) in events) name: description.toData()},
  };
  return _json(data)! as Map<String, Object?>;
}

Map<String, Object?> _describe(Endpoint<Object?> endpoint, ApiVersion version, String namespace) => {
  'method': endpoint.method.value,
  'path': endpoint.path,
  'incoming': endpoint.incoming.describe().toData(),
  if (endpoint.consumes case final types?) 'consumes': [...types]..sort(),
  if (endpoint.fields.isAllowed) 'fields': [...endpoint.fields.paths]..sort(),
  'responses': {
    for (final MapEntry(:key, :value) in endpoint.responses.entries) '$key': _response(value, version, namespace),
  },
  if (endpoint.rateLimits.isNotEmpty) 'rateLimits': [for (final limit in endpoint.rateLimits) limit.toData()],
};

Map<String, Object?> _response(ResponseSpec spec, ApiVersion version, String namespace) => {
  if (spec.contractFor(version) case final contract?) 'body': contract.describe().toData(),
  if (spec.isProblem)
    'problem': [for (final info in spec.issues) Problem.publicCode(info.code, namespace: namespace)]..sort(),
  if (spec.headers.isNotEmpty) 'headers': [...spec.headers]..sort(),
  if (spec.streams) 'stream': true,
};

/// Changes the Data values that JSON does not have into texts, as `JsonCodec` does.
Object? _json(Object? data) => switch (data) {
  Map<Object?, Object?>() => {for (final MapEntry(:key, :value) in data.entries) '$key': _json(value)},
  List<Object?>() => [for (final item in data) _json(item)],
  DataTimestamp(:final value) => value.toIso8601String(),
  DataBytes(:final bytes) => base64Url.encode(bytes),
  DataDecimal(:final text) => text,
  null || String() || num() || bool() => data,
  _ => Data.debug(data),
};
