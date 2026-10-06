/// The contract snapshot of an app: a file that keeps the description of each endpoint.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'contract_diff.dart';

/// The key of the event contracts in a snapshot. An endpoint name cannot start with `@`.
const eventsKey = '@events';

/// The name of the environment variable that accepts breaking changes. Set it to `1`.
const acceptBreakingVariable = 'CADENCE_ACCEPT_BREAKING';

/// Checks the description of each endpoint of the [routes] against the snapshots in [dir].
///
/// There is one snapshot for each known version of [versions], in the file `v{version}.snapshot.json`, for
/// example `v1.snapshot.json`. The snapshot of a version keeps each endpoint that the version serves. For each
/// endpoint, it keeps the method, the path, the description of the incoming request, and the responses by status.
/// A response by version gives the contract of the version. The endpoints are in the sequence of their names.
///
/// If you give the [effects] of the app, each snapshot also keeps the contract of each outbox route, by its name, in
/// `@events`. An event goes out to consumers, and the relay parses the stored Data again. Thus a change of an
/// event is breaking if it is breaking for a request or for a response.
///
/// For each version, the check does these steps:
///
/// 1. If [acceptBreaking] is `true` and the version is not released, write the snapshot.
/// 2. If the file is not there, write it. If [acceptBreaking] is not `true`, fail. Examine the new file, and then
///    commit it.
/// 3. Sort the changes from the file with `ContractDiff`.
/// 4. If one or more changes are breaking, fail. The message lists each change with its pointer and its reason.
/// 5. If all changes are not breaking, write the snapshot. Commit the new file.
///
/// A version is released if its `released` date is on or before [now]. The snapshot of a released version is
/// frozen: a breaking change fails, also with [acceptBreaking]. To make a breaking change, add a version. The
/// default [now] is the time of the system.
///
/// If [acceptBreaking] is `null`, the check reads the environment variable `CADENCE_ACCEPT_BREAKING`. The value
/// `1` is the same as `true`. The check examines all versions, and then gives one failure for all of them.
void expectContractSnapshots(
  Iterable<Route<Object?, Object?>> routes, {
  VersionPolicy versions = const VersionPolicy.single(),
  EffectRegistry<Object?>? effects,
  String dir = 'test/contracts',
  bool? acceptBreaking,
  DateTime? now,
}) {
  final accept = acceptBreaking ?? Platform.environment[acceptBreakingVariable] == '1';
  final time = now ?? DateTime.now();
  final failures = [
    for (final version in versions.known)
      ?_check(
        File('$dir/v$version.snapshot.json'),
        contractSnapshot(routes, version: version, effects: effects),
        version: version,
        accept: accept,
        frozen: switch (versions.infoOf(version)) {
          final info? => !time.isBefore(info.released),
          null => false,
        },
      ),
  ];
  if (failures.isNotEmpty) fail(failures.join('\n'));
}

/// Checks the snapshot [text] of the [version] against the [file]. Returns the message of the failure, or `null`.
String? _check(File file, String text, {required ApiVersion version, required bool accept, required bool frozen}) {
  if (accept && !frozen) {
    _write(file, text);
    return null;
  }
  if (!file.existsSync()) {
    _write(file, text);
    if (accept) return null;
    return 'expectContractSnapshots: there was no snapshot, so the check wrote ${file.path}. '
        'Examine the file, and then commit it.';
  }
  final kept = file.readAsStringSync().replaceAll('\r\n', '\n');
  if (kept == text) return null;
  final diff = ContractDiff.of(jsonDecode(kept), jsonDecode(text));
  if (!diff.isBreaking) {
    _write(file, text);
    return null;
  }
  String lines(Iterable<ContractChange> changes) => changes.map((change) => '  - $change\n').join();
  return 'expectContractSnapshots: ${diff.breaking.length} breaking change(s) from ${file.path}:\n'
      '${lines(diff.breaking)}'
      '${diff.nonBreaking.isEmpty ? '' : 'Changes that are not breaking:\n${lines(diff.nonBreaking)}'}'
      '${frozen ? 'The version $version is released, so its snapshot is frozen. Add a version for a breaking change.' : 'If the breaking changes are correct, run the tests again with $acceptBreakingVariable=1.'}';
}

/// Returns the text of the contract snapshot of the [routes] and the [effects] in the [version], as JSON with an
/// indent of two spaces.
///
/// The snapshot keeps only the endpoints that serve the [version].
String contractSnapshot(
  Iterable<Route<Object?, Object?>> routes, {
  ApiVersion version = const ApiVersion.major(1),
  EffectRegistry<Object?>? effects,
}) {
  final endpoints = [
    for (final route in routes)
      if (route.endpoint.versions.contains(version)) route.endpoint,
  ]..sort((a, b) => a.name.compareTo(b.name));
  final events = [
    for (final route in effects?.routes ?? const <EffectRoute<Object?>>[])
      if (route.describe() case final description?) (route.name, description),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final data = {
    for (final endpoint in endpoints) endpoint.name: _describe(endpoint, version),
    if (events.isNotEmpty) eventsKey: {for (final (name, description) in events) name: description.toData()},
  };
  return '${const JsonEncoder.withIndent('  ').convert(_json(data))}\n';
}

Map<String, Object?> _describe(Endpoint<Object?> endpoint, ApiVersion version) => {
  'method': endpoint.method.value,
  'path': endpoint.path,
  'incoming': endpoint.incoming.describe().toData(),
  'responses': {
    for (final MapEntry(:key, :value) in endpoint.responses.entries) '$key': _response(value, version),
  },
  if (endpoint.rateLimits.isNotEmpty) 'rateLimits': [for (final limit in endpoint.rateLimits) limit.toData()],
};

Map<String, Object?> _response(ResponseSpec spec, ApiVersion version) => {
  if (spec.contractFor(version) case final contract?) 'body': contract.describe().toData(),
  if (spec.isProblem) 'problem': [for (final info in spec.issues) info.code]..sort(),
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

void _write(File file, String text) {
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(text);
}
