/// The contract snapshot of an app: a file that keeps the description of each endpoint.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

/// The name of the environment variable that writes the snapshot again. Set it to `1`.
const updateSnapshotsVariable = 'CADENCE_UPDATE_SNAPSHOTS';

/// Checks the description of each endpoint of the [routes] against the snapshot file in [dir].
///
/// The snapshot is the file `v1.snapshot.json`. For each endpoint, it keeps the method, the path, the
/// description of the incoming request, and the responses by status. The endpoints are in the sequence of
/// their names.
///
/// The check does these steps:
///
/// 1. If [update] is `true`, write the snapshot and pass.
/// 2. If the file is not there, write it and fail. Examine the new file, and then commit it.
/// 3. If the file is different from the description, fail. The message lists each change with its pointer.
///
/// If [update] is `null`, the check reads the environment variable `CADENCE_UPDATE_SNAPSHOTS`. The value `1`
/// is the same as `true`.
void expectContractSnapshots(
  Iterable<Route<Object?, Object?>> routes, {
  String dir = 'test/contracts',
  bool? update,
}) {
  final file = File('$dir/v1.snapshot.json');
  final text = contractSnapshot(routes);
  if (update ?? Platform.environment[updateSnapshotsVariable] == '1') {
    _write(file, text);
    return;
  }
  if (!file.existsSync()) {
    _write(file, text);
    fail(
      'expectContractSnapshots: there was no snapshot, so the check wrote ${file.path}. '
      'Examine the file, and then commit it.',
    );
  }
  final kept = file.readAsStringSync().replaceAll('\r\n', '\n');
  if (kept == text) return;
  final changes = <String>[];
  _diff(jsonDecode(kept), jsonDecode(text), '', changes);
  if (changes.isEmpty) changes.add('the text changed, but the Data is the same');
  fail(
    'expectContractSnapshots: ${changes.length} change(s) from ${file.path}:\n'
    '${changes.map((change) => '  - $change').join('\n')}\n'
    'If the changes are correct, run the tests again with $updateSnapshotsVariable=1.',
  );
}

/// Returns the text of the contract snapshot of the [routes], as JSON with an indent of two spaces.
String contractSnapshot(Iterable<Route<Object?, Object?>> routes) {
  final endpoints = [for (final route in routes) route.endpoint]..sort((a, b) => a.name.compareTo(b.name));
  final data = {for (final endpoint in endpoints) endpoint.name: _describe(endpoint)};
  return '${const JsonEncoder.withIndent('  ').convert(_json(data))}\n';
}

Map<String, Object?> _describe(Endpoint<Object?> endpoint) => {
  'method': endpoint.method.value,
  'path': endpoint.path,
  'incoming': endpoint.incoming.describe().toData(),
  'responses': {
    for (final MapEntry(:key, :value) in endpoint.responses.entries) '$key': _response(value),
  },
};

Map<String, Object?> _response(ResponseSpec spec) => {
  if (spec.contract case final contract?) 'body': contract.describe().toData(),
  if (spec.isProblem) 'problem': [for (final info in spec.issues) info.code]..sort(),
  if (spec.headers.isNotEmpty) 'headers': [...spec.headers]..sort(),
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

void _write(File file, String text) {
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(text);
}

/// Adds to [changes] each difference between [kept] and [now], with the pointer [at].
void _diff(Object? kept, Object? now, String at, List<String> changes) {
  switch ((kept, now)) {
    case (final Map<String, Object?> kept, final Map<String, Object?> now):
      for (final MapEntry(:key, :value) in kept.entries) {
        final pointer = '$at/${_escape(key)}';
        if (now.containsKey(key)) {
          _diff(value, now[key], pointer, changes);
        } else {
          changes.add('removed $pointer');
        }
      }
      changes.addAll([
        for (final key in now.keys)
          if (!kept.containsKey(key)) 'added $at/${_escape(key)}',
      ]);
    case (final List<Object?> kept, final List<Object?> now) when kept.length == now.length:
      for (final (index, item) in kept.indexed) {
        _diff(item, now[index], '$at/$index', changes);
      }
    case _ when jsonEncode(kept) != jsonEncode(now):
      changes.add('changed ${at.isEmpty ? '/' : at}: ${jsonEncode(kept)} became ${jsonEncode(now)}');
  }
}

String _escape(String key) => key.replaceAll('~', '~0').replaceAll('/', '~1');
