/// The command `cadence diff`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// Gives the text of each contract snapshot file at the git reference [ref], by the name of the version.
///
/// The files are `test/contracts/v<version>.snapshot.json` in [directory]. If there are no files, gives an empty
/// map. If git cannot read the reference, gives `Fail` with `Unavailable`. A function of this type does not throw.
typedef SnapshotReader = Future<Checked<Map<String, String>>> Function(Directory directory, String ref);

/// The folder of the old snapshots, relative to the package of the service.
const _folder = '.dart_tool/cadence/diff';

final _snapshotFile = RegExp(r'^test/contracts/v([^/]+)\.snapshot\.json$');

/// A [SnapshotReader] that reads the files with `git ls-tree` and `git show` in [directory].
///
/// If [ref] starts with `-`, gives `Fail`: it is not a reference. This method does not throw.
Future<Checked<Map<String, String>>> gitSnapshots(Directory directory, String ref) async {
  if (ref.isEmpty || ref.startsWith('-')) return _gitFailed('$ref is not a git reference');
  try {
    final list = await _git(directory, ['ls-tree', '--name-only', ref, '--', 'test/contracts/']);
    if (list.exitCode != 0) return _gitFailed('git ls-tree $ref: ${'${list.stderr}'.trim()}');
    final snapshots = <String, String>{};
    for (final name in '${list.stdout}'.split('\n').map((line) => line.trim())) {
      final version = _snapshotFile.firstMatch(name)?[1];
      if (version == null) continue;
      final show = await _git(directory, ['show', '$ref:./$name']);
      if (show.exitCode != 0) return _gitFailed('git show $ref:./$name: ${'${show.stderr}'.trim()}');
      snapshots[version] = '${show.stdout}';
    }
    return Pass(snapshots);
  } on Object catch (error) {
    return _gitFailed('git did not run: $error');
  }
}

/// Gives a `Fail` with the [reason] as the hint of its issue.
Checked<Map<String, String>> _gitFailed(String reason) =>
    Fail(Issues.of(Issue(const Unavailable(), hint: Because(reason))));

/// Runs git with the [arguments] in the [directory].
///
/// Git writes UTF-8. The default is the code page of the system, which changes each other character on Windows.
Future<ProcessResult> _git(Directory directory, List<String> arguments) => Process.run(
  'git',
  arguments,
  workingDirectory: directory.path,
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

/// Runs `cadence diff <ref>` for the [config] of the service in [directory], and gives the exit code.
///
/// The command reads the contract snapshot files at the git reference [ref] with [read]. It builds the app with
/// the tooling root, and compares the snapshot of each version with the old file (see `ContractDiff`). It writes
/// each change to [out], and marks each breaking change. A version that the app does not have now is a breaking
/// change.
///
/// The exit code is:
///
/// - [exitOk] if no change is breaking.
/// - [exitProblem] if a change is breaking, the build has issues, git cannot read [ref], or the runner gives no
///   result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> diff(
  CadenceConfig config,
  String ref, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  SnapshotReader read = gitSnapshots,
}) async {
  final old = await _oldSnapshots(read, directory, ref, err: err);
  if (old == null) return exitProblem;
  final folder = Directory('${directory.path}/$_folder');
  if (!await _writeOld(folder, old, err)) return exitProblem;
  final (result, code) = await runRunner(
    config,
    'diff',
    diffRunnerSource(config, folder: _folder),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  final issues = objectsOf(result['issues']);
  if (issues.isNotEmpty) {
    err.writeln('App.build found ${issues.length} issue(s), so there is no diff:');
    writeIssues(err, issues);
    return exitProblem;
  }
  return _report(out, ref, objectsOf(result['versions']));
}

/// Reads the contract snapshots at the git [ref] with [read]. If it fails, writes why to [err] and gives `null`.
Future<Map<String, String>?> _oldSnapshots(
  SnapshotReader read,
  Directory directory,
  String ref, {
  required StringSink err,
}) async {
  switch (await read(directory, ref)) {
    case Fail(:final issues):
      err.writeln('cadence diff could not read the contract snapshots at $ref.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return null;
    case Pass(:final value):
      return value;
  }
}

/// Writes the [old] snapshots to a new, empty [folder]. If a write fails, writes why to [err] and gives `false`.
Future<bool> _writeOld(Directory folder, Map<String, String> old, StringSink err) async {
  try {
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);
    for (final MapEntry(key: version, value: text) in old.entries) {
      await File('${folder.path}/v$version.snapshot.json').writeAsString(text);
    }
    return true;
  } on Object catch (error) {
    err.writeln('cadence diff did not write the old snapshots to ${folder.path}: $error');
    return false;
  }
}

/// Writes the changes of each of the [versions] since the [ref], and gives the exit code.
int _report(StringSink out, String ref, List<Map<String, Object?>> versions) {
  var breakingCount = 0;
  var otherCount = 0;
  for (final version in versions) {
    final (breaking, other) = _writeVersion(out, ref, version);
    breakingCount += breaking;
    otherCount += other;
  }
  if (breakingCount == 0) {
    out.writeln('cadence diff: no breaking changes since $ref. Changes that are not breaking: $otherCount.');
    return exitOk;
  }
  out.writeln('cadence diff: $breakingCount breaking change(s) since $ref.');
  return exitProblem;
}

/// Writes the changes of the [version] since the [ref]. Gives the numbers of the breaking and of the other changes.
(int, int) _writeVersion(StringSink out, String ref, Map<String, Object?> version) {
  final breaking = textsOf(version['breaking']);
  final nonBreaking = textsOf(version['nonBreaking']);
  final name = 'Contract v${version['version'] ?? '?'}';
  out.writeln(switch (version['state']) {
    'same' => '$name: no changes since $ref.',
    'added' => '$name: added since $ref.',
    'removed' => '$name: removed since $ref.',
    _ =>
      '$name: changed since $ref. Breaking changes: ${breaking.length}. '
          'Changes that are not breaking: ${nonBreaking.length}.',
  });
  for (final change in breaking) {
    out.writeln('  - breaking: $change');
  }
  for (final change in nonBreaking) {
    out.writeln('  - $change');
  }
  return (breaking.length, nonBreaking.length);
}
