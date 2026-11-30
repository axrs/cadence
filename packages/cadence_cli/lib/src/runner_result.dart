/// The parts of a command that run the app and read the result of the runner.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';

/// Runs the runner [source] of the [command], and gives its result.
///
/// If the runner gives no result, writes the reason to [err], and gives [exitProblem] with no result. If the result
/// has an `error`, writes it to [err], and gives [exitConfig] with no result. Else gives the result and [exitOk].
/// This method does not throw.
Future<(Map<String, Object?>?, int)> runRunner(
  CadenceConfig config,
  String command,
  String source, {
  required Directory directory,
  required AppRunner runner,
  required StringSink err,
}) async {
  switch (await runner.run(command, source, directory)) {
    case Fail(:final issues):
      err.writeln('cadence $command could not build the app.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return (null, exitProblem);
    case Pass(value: final result):
      if (result['error'] case final String error) {
        err
          ..writeln('cadence $command could not build the app with ${config.app} and ${config.tooling}.')
          ..writeln(error);
        return (null, exitConfig);
      }
      return (result, exitOk);
  }
}

/// Gives each object of the list [value]. If [value] is not a list, gives an empty list.
List<Map<String, Object?>> objectsOf(Object? value) => [
  if (value is List<Object?>)
    for (final item in value)
      if (item is Map<String, Object?>) item,
];

/// Gives each item of the list [value] as a text. A `null` item gives the empty text. If [value] is not a list, gives
/// an empty list.
List<String> textsOf(Object? value) => [
  if (value is List<Object?>)
    for (final item in value) '${item ?? ''}',
];

/// Gives whether `App.build` found issues in the [result] of a runner.
///
/// If it found issues, writes them to [err] after the text "App.build found N issue(s), so" and the [outcome].
bool buildFailed(StringSink err, Map<String, Object?> result, String outcome) {
  final issues = objectsOf(result['issues']);
  if (issues.isEmpty) return false;
  err.writeln('App.build found ${issues.length} issue(s), so $outcome:');
  writeIssues(err, issues);
  return true;
}

/// Writes the [issues] of a runner to [out], each on one line: the code, the pointer and the reason.
void writeIssues(StringSink out, List<Map<String, Object?>> issues) {
  for (final issue in issues) {
    out.writeln(
      [
        '  - ${issue['code'] ?? 'unknown'}',
        if (issue['pointer'] case final String pointer when pointer.isNotEmpty) ' at $pointer',
        if (issue['reason'] case final String reason) ': $reason',
      ].join(),
    );
  }
}

/// The data that the tools export from an app.
///
/// The export has these parts:
///
/// - the contract snapshots of the app;
/// - the media types of its codecs;
/// - its routes, by the name of the endpoint;
/// - its events: the outbox and analytics routes of its effects;
/// - the namespace of `App.build`.
///
/// The `versioning` has the data of `openApiVersioning` by the name of the version.
///
/// The [Export] comes from the runner of `exportRunnerSource`.
typedef Export = ({
  Map<String, Map<String, Object?>> versions,
  List<String> mediaTypes,
  Map<String, Map<String, Object?>> routes,
  List<Map<String, Object?>> events,
  String namespace,
  Map<String, Map<String, Object?>> versioning,
});

/// Runs the runner of `exportRunnerSource` for the [command], and gives the snapshots and the media types.
///
/// If the app does not build, writes each issue to [err], and gives [exitProblem] with no result. The other exit
/// codes are as [runRunner] gives them. This method does not throw.
Future<(Export?, int)> runExport(
  CadenceConfig config,
  String command, {
  required Directory directory,
  required AppRunner runner,
  required StringSink err,
}) async {
  final (result, code) = await runRunner(
    config,
    command,
    exportRunnerSource(config),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return (null, code);
  final issues = objectsOf(result['issues']);
  if (issues.isNotEmpty) {
    err.writeln('App.build found ${issues.length} issue(s), so there are no contracts:');
    writeIssues(err, issues);
    return (null, exitProblem);
  }
  final versions = <String, Map<String, Object?>>{
    if (result['versions'] case final Map<String, Object?> versions)
      for (final MapEntry(:key, :value) in versions.entries)
        if (value case final Map<String, Object?> snapshot) key: snapshot,
  };
  final mediaTypes = [
    if (result['mediaTypes'] case final List<Object?> types)
      for (final type in types)
        if (type case final String type) type,
  ];
  final routes = {
    for (final route in objectsOf(result['routes']))
      if (route['endpoint'] case final String endpoint) endpoint: route,
  };
  return (
    (
      versions: versions,
      mediaTypes: mediaTypes.isEmpty ? const ['application/json'] : mediaTypes,
      routes: routes,
      events: objectsOf(result['events']),
      namespace: switch (result['namespace']) {
        final String namespace => namespace,
        _ => Problem.defaultNamespace,
      },
      versioning: <String, Map<String, Object?>>{
        if (result['versioning'] case final Map<String, Object?> versioning)
          for (final MapEntry(:key, :value) in versioning.entries)
            if (value case final Map<String, Object?> data) key: data,
      },
    ),
    exitOk,
  );
}
