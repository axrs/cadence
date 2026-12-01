/// The contract snapshot of an app: a file that keeps the description of each endpoint.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'contract_diff.dart';

/// The key of the event contracts in a snapshot. An endpoint name cannot start with `@`.
const eventsKey = contractEventsKey;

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
///
/// Give the [namespace] of `App.build`. The snapshot gives the codes of the framework in the namespace, as the
/// client sees them. If the snapshot differs only by the namespace of its codes, the failure says so. To read the
/// namespace, the versions and the effects from the app, use [expectAppSnapshots].
void expectContractSnapshots(
  Iterable<Route<Object?, Object?>> routes, {
  VersionPolicy versions = const VersionPolicy.single(),
  EffectRegistry<Object?>? effects,
  String dir = 'test/contracts',
  bool? acceptBreaking,
  DateTime? now,
  String namespace = Problem.defaultNamespace,
}) {
  final accept = acceptBreaking ?? (Platform.environment[acceptBreakingVariable] == '1');
  final time = now ?? DateTime.now();
  final failures = [
    for (final version in versions.known)
      ?_check(
        File('$dir/v$version.snapshot.json'),
        contractSnapshot(routes, version: version, effects: effects, namespace: namespace),
        version: version,
        namespace: namespace,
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
String? _check(
  File file,
  String text, {
  required ApiVersion version,
  required String namespace,
  required bool accept,
  required bool frozen,
}) {
  if (accept && !frozen) {
    _write(file, text);
    return null;
  }
  if (!file.existsSync()) return _firstSnapshot(file, text, accept: accept);
  final kept = file.readAsStringSync().replaceAll('\r\n', '\n');
  if (kept == text) return null;
  final diff = ContractDiff.of(jsonDecode(kept), jsonDecode(text));
  if (!diff.isBreaking) {
    _write(file, text);
    return null;
  }
  if (_otherNamespace(kept, namespace, text) case final other?) {
    return 'expectContractSnapshots: the snapshot ${file.path} has the codes of the namespace `$other`, but the '
        'check uses the namespace `$namespace`. Give the namespace of the app, or use expectAppSnapshots(app), which '
        'reads it from the app. cadence check uses the namespace of the app.';
  }
  return _breakingMessage(file, diff, version: version, frozen: frozen);
}

/// Writes the first snapshot [text] to the [file]. If the check does not [accept] changes, gives the message.
String? _firstSnapshot(File file, String text, {required bool accept}) {
  _write(file, text);
  if (accept) return null;
  return 'expectContractSnapshots: there was no snapshot, so the check wrote ${file.path}. '
      'Examine the file, and then commit it.';
}

/// Gives the message of the breaking changes of the [diff] from the snapshot [file] of the [version].
///
/// The message also lists the changes that are not breaking. It tells how to accept the breaking changes, or that
/// the snapshot of a released version is [frozen].
String _breakingMessage(File file, ContractDiff diff, {required ApiVersion version, required bool frozen}) {
  String lines(Iterable<ContractChange> changes) => changes.map((change) => '  - $change\n').join();
  return 'expectContractSnapshots: ${diff.breaking.length} breaking change(s) from ${file.path}:\n'
      '${lines(diff.breaking)}'
      '${diff.nonBreaking.isEmpty ? '' : 'Changes that are not breaking:\n${lines(diff.nonBreaking)}'}'
      '${frozen ? 'The version $version is released, so its snapshot is frozen. Add a version for a breaking change.' : 'If the breaking changes are correct, run the tests again with $acceptBreakingVariable=1.'}';
}

/// Gives the namespace of the codes in the [kept] snapshot, or `null`. The [kept] snapshot must be the [text] with
/// the codes of that namespace in place of the codes of [namespace].
String? _otherNamespace(String kept, String namespace, String text) {
  final prefix = '"$namespace.';
  for (final match in _codePrefix.allMatches(kept)) {
    final other = match[1]!;
    if (other == namespace) continue;
    if (kept.replaceAll('"$other.', prefix) == text) return other;
  }
  return null;
}

/// The start of a code in a snapshot, for example `"my_notes.` of `"my_notes.not_found"`.
final _codePrefix = RegExp(r'"([a-z][a-z0-9_]*)\.[a-z][a-z0-9_]*"');

/// Checks the contract snapshots of the built [app], the same as `cadence check`.
///
/// The check reads the routes, the versions, the effects and the namespace from the [app]. Thus the snapshot has
/// the codes that a client gets, and `cadence check` agrees with the test. See [expectContractSnapshots] for the
/// steps, [dir], [acceptBreaking] and [now].
///
/// ```dart
/// expectAppSnapshots(expectPass(buildMyNotesApp(toolingRoot())));
/// ```
void expectAppSnapshots(
  App<Object?, Object?> app, {
  String dir = 'test/contracts',
  bool? acceptBreaking,
  DateTime? now,
}) => expectContractSnapshots(
  app.routes,
  versions: app.versions,
  effects: app.effectRegistry,
  dir: dir,
  acceptBreaking: acceptBreaking,
  now: now,
  namespace: app.namespace,
);

/// Returns the text of the contract snapshot of the [routes] and the [effects] in the [version], as JSON with an
/// indent of two spaces.
///
/// The snapshot keeps only the endpoints that serve the [version]. The codes of the framework are in the
/// [namespace]. See `contractSnapshotData` for the Data.
String contractSnapshot(
  Iterable<Route<Object?, Object?>> routes, {
  ApiVersion version = const ApiVersion.major(1),
  EffectRegistry<Object?>? effects,
  String namespace = Problem.defaultNamespace,
}) {
  final data = contractSnapshotData(routes, version: version, effects: effects, namespace: namespace);
  return '${const JsonEncoder.withIndent('  ').convert(data)}\n';
}

void _write(File file, String text) {
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(text);
}
