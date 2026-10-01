/// The command `cadence routes`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// Runs `cadence routes` for the [config] of the service in [directory], and gives the exit code.
///
/// The command builds the app with the tooling root, and writes the listing of its routes to [out]: the
/// `RouteListing` of `App.describe`. The listing has the method, the path, the endpoint, the authentication, the
/// scopes and the idempotency of each route, and the warnings of the app.
///
/// - If [json] is `true`, writes the listing as JSON. Else writes it as a table.
/// - If [anonymous] is `true`, the listing has only the routes that an anonymous caller can call.
///
/// The exit code is:
///
/// - [exitOk] if the app builds.
/// - [exitProblem] if the build has issues, or the runner gives no result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> routes(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  bool json = false,
  bool anonymous = false,
}) async {
  final (result, code) = await runRunner(
    'routes',
    routesRunnerSource(config, anonymous: anonymous),
    config,
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  final issues = objectsOf(result['issues']);
  if (issues.isNotEmpty) {
    err.writeln('App.build found ${issues.length} issue(s), so there is no listing of the routes:');
    writeIssues(err, issues);
    return exitProblem;
  }
  if (json) {
    out.writeln(const JsonEncoder.withIndent('  ').convert(result['listing']));
  } else {
    out.writeln(result['text']);
  }
  return exitOk;
}
