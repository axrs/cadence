/// The fingerprint of a request, and the scoped key of an idempotency key.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import '../auth/identity.dart';
import 'idempotency_store.dart';

/// Gives the scoped key of the idempotency [key] of a request to the [endpoint].
///
/// The subject comes from the scope of the declaration. `IdempotencyScope.by` gives it from the [parts] of the
/// request. `IdempotencyScope.bySubject` uses the issuer, the tenant and the subject of the [identity], as the JSON
/// array `["<issuer>","<tenant>","<subject>"]`. Thus a caller does not get the stored response of a caller with
/// the same subject in another tenant. The same applies to a caller of another issuer. The endpoint part is
/// the name of the endpoint, not its path. Thus the key is the same in each API version.
///
/// The result is `null` if the scope uses the caller and the [identity] is `null`.
IdempotencyScopedKey? idempotencyScopedKeyOf(
  Endpoint<Object?> endpoint,
  RequestParts parts,
  String key, {
  Identity? identity,
}) => switch (endpoint.idempotency.scope.subjectOf(parts) ?? _callerOf(identity)) {
  final subject? => .new(subject: subject, endpoint: endpoint.name, key: key),
  null => null,
};

/// The scope of the caller [identity], or `null` if there is no caller.
String? _callerOf(Identity? identity) => switch (identity) {
  final caller? => jsonEncode([caller.issuer, caller.tenant, caller.subject]),
  null => null,
};

/// Gives the fingerprint of a request to the [endpoint], with the [parts] that the engine parsed.
///
/// The fingerprint is the SHA-256 of a canonical form of these values, as 64 hexadecimal characters:
///
/// - The method and the name of the endpoint.
/// - The [version] of the API, or `null`.
/// - The path parameters.
/// - The query parameters that the incoming contract reads.
/// - The headers that the incoming contract reads, but not the header of the idempotency key.
/// - The body as decoded Data.
///
/// Two requests have the same fingerprint if their Data is the same. Thus these do not change the fingerprint:
///
/// - The sequence of the keys in a map.
/// - The spaces in the JSON text.
/// - The format of the body (JSON or CBOR).
/// - The spelling of a number (`1.0` or `1`).
/// - A header or a query parameter that the contract does not read.
// #docregion steps
String idempotencyFingerprint(Endpoint<Object?> endpoint, RequestParts parts, {String? version}) {
  final text = StringBuffer();
  _write(text, _canonicalData(endpoint, parts, version: version));
  return sha256.convert(utf8.encode(text.toString())).toString();
}
// #enddocregion steps

/// Gives the Data of the fingerprint of a request to the [endpoint], with only the parts that the contract reads.
Map<String, Object?> _canonicalData(Endpoint<Object?> endpoint, RequestParts parts, {String? version}) {
  final (:queries, :headers) = _readsOf(endpoint);
  final key = _keyHeaderOf(endpoint);
  return {
    'method': endpoint.method.value,
    'endpoint': endpoint.name,
    'version': version,
    'path': parts.path,
    'query': {
      for (final MapEntry(:key, :value) in parts.query.entries)
        if (queries.contains(key)) key: value,
    },
    'headers': {
      for (final MapEntry(key: name, :value) in parts.headers.entries)
        if (name.toLowerCase() != key && headers.contains(name.toLowerCase())) name.toLowerCase(): value,
    },
    'body': parts.body?.data,
  };
}

/// Gives the lower-case name of the header of the idempotency key, or `null` for a key in the body.
///
/// A header key is not part of the fingerprint. A body key is part of the body, so the body gives it.
String? _keyHeaderOf(Endpoint<Object?> endpoint) => switch (endpoint.idempotency.key) {
  HeaderKeySource(:final name) => name.toLowerCase(),
  BodyKeySource() => null,
};

/// The names of the query parameters and the headers that the incoming contract of an endpoint reads.
typedef _Reads = ({Set<String> queries, Set<String> headers});

/// The reads of each incoming contract. The description of a contract does not change, so the engine reads it once.
final _reads = Expando<_Reads>('idempotency reads');

_Reads _readsOf(Endpoint<Object?> endpoint) {
  final contract = endpoint.incoming;
  if (_reads[contract] case final reads?) return reads;
  final children = contract.describe().children;
  Set<String> names(String part) => {...?children[part]?.children.keys};
  return _reads[contract] = (queries: names('query'), headers: names('headers'));
}

/// Writes the canonical form of the Data [value] to [out].
///
/// Each value starts with a letter for its type, so the text `"1"` and the number `1` are different. Each text and
/// each list has its length first, so two different values cannot give the same form. The keys of a map are in
/// sorted order. A number with no fraction is an integer.
void _write(StringBuffer out, Object? value) {
  switch (value) {
    case null:
      out.write('n');
    case bool():
      out.write(value ? 't' : 'f');
    case int() || BigInt():
      out.write('i$value;');
    case double() when value.isFinite && value == value.truncateToDouble():
      out.write('i${BigInt.from(value)};');
    case double():
      out.write('d$value;');
    case String():
      _text(out, 's', value);
    case DataDecimal():
      _text(out, 'm', _decimal(value));
    case DataTimestamp():
      _text(out, 'z', value.value.toUtc().toIso8601String());
    case DataBytes():
      _text(out, 'b', base64.encode(value.bytes));
    case DataFile():
      _writeFile(out, value);
    case List<Object?>():
      _writeList(out, value);
    case Map<String, Object?>():
      _writeMap(out, value);
    default:
      // The engine gives only Data. Write the type, so that the form is still the same on each run.
      _text(out, '?', '${value.runtimeType}');
  }
}

/// Writes the canonical form of the [file]: its name, its declared type, its length and its bytes.
void _writeFile(StringBuffer out, DataFile file) {
  out.write('F');
  _write(out, file.filename);
  _write(out, file.declaredType);
  _write(out, file.length);
  _write(out, file.bytes == null ? null : DataBytes(file.bytes!));
}

/// Writes the canonical form of the [list]: its length, then each item.
void _writeList(StringBuffer out, List<Object?> list) {
  out.write('l${list.length}:');
  for (final item in list) {
    _write(out, item);
  }
}

/// Writes the canonical form of the [map]: its length, then each key and its value, in the sorted order of the keys.
void _writeMap(StringBuffer out, Map<String, Object?> map) {
  final keys = map.keys.toList()..sort();
  out.write('o${keys.length}:');
  for (final key in keys) {
    _text(out, 's', key);
    _write(out, map[key]);
  }
}

void _text(StringBuffer out, String type, String text) => out
  ..write(type)
  ..write(text.length)
  ..write(':')
  ..write(text);

/// The text of [decimal] with no zeros at the end of the fraction. Thus `1.50` and `1.5` are the same.
String _decimal(DataDecimal decimal) {
  var unscaled = decimal.unscaled;
  var scale = decimal.scale;
  while (scale > 0 && unscaled.remainder(BigInt.from(10)) == .zero) {
    unscaled ~/= BigInt.from(10);
    scale--;
  }
  return '${unscaled}e-$scale';
}
