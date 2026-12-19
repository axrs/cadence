/// The entry point of the `cadence` command.
library;

import 'dart:io';

import 'package:cadence/cadence.dart' show TraceStore;
import 'package:cadence_aws/cadence_aws.dart' show SqsClient;
import 'package:cadence_contract/cadence_contract.dart';

import 'add_command.dart';
import 'app_runner.dart';
import 'build_command.dart';
import 'cadence_config.dart';
import 'check_command.dart';
import 'config_command.dart';
import 'contracts_command.dart';
import 'create_command.dart';
import 'dev_command.dart';
import 'diff_command.dart';
import 'env_command.dart';
import 'exit_codes.dart';
import 'infra_command.dart';
import 'invoke_command.dart';
import 'job_enqueue_command.dart';
import 'job_env_command.dart';
import 'jobs_command.dart';
import 'lints.dart';
import 'messages_command.dart';
import 'mock_command.dart';
import 'openapi_command.dart';
import 'outbox_env_command.dart';
import 'recorded_namespace.dart';
import 'routes_command.dart';
import 'suggest_issues.dart';
import 'templates/deploy_policy.dart';
import 'templates/shelf_template.g.dart' show cliVersion;
import 'token_command.dart';
import 'trace_command.dart';
import 'upgrade_command.dart';
import 'webhook_command.dart';

part 'cli_help.dart';
part 'cli_spelling.dart';
part 'cli_serve_parsers.dart';
part 'cli_project_parsers.dart';
part 'cli_commands.dart';

/// Runs the `cadence` command with the [arguments] in the [directory], and gives the exit code.
///
/// The first argument is the command, and the other arguments are its options. If there is no command, writes
/// [usage] to [out] and gives [exitOk]. If the command or an option is unknown, writes [usage] to [err] and gives
/// [exitUsage]. An old spelling of a command or an option still works for one version, and writes a hint to [err].
/// Each option can occur one time only. The value of `--clock-speed` must be a number larger than 0.
///
/// The command reads `cadence.yaml` first. If the file has a problem, writes each issue to [err] and gives
/// [exitConfig]. The [runner] runs the app in the package of the service. The default is a [DartAppRunner].
/// The [read] function reads the contract snapshots at a git reference for `cadence diff`. The [post] function
/// sends the request of `cadence webhook send`. The [lints] function runs the rules of `cadence_lints` for
/// `cadence check`. The [finder] function finds the issue kinds of the handlers for `cadence check --suggest-issues`.
/// The [api] function calls the explorer of `cadence dev` for `cadence explain` and `cadence trace`.
/// These two commands, `cadence create` and `cadence add` do not read `cadence.yaml`. With `--env`, `cadence trace`
/// and `cadence explorer` read the environment from `cadence.yaml`, and the AWS variables from [environment] (the
/// default is the environment of the process). `cadence add` reads the name
/// of the package from `pubspec.yaml`.
/// This method does not throw.
Future<int> runCli(
  List<String> arguments, {
  Directory? directory,
  StringSink? out,
  StringSink? err,
  AppRunner runner = const DartAppRunner(),
  SnapshotReader read = gitSnapshots,
  WebhookPost post = httpPost,
  LintRunner lints = runLints,
  IssueFinder finder = findIssues,
  DevApi api = httpDevApi,
  Map<String, String>? environment,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  final current = _currentSpelling(errors, arguments);
  if (_answerAtOnce(current, out: output, err: errors, directory: directory) case final code?) return code;
  final command = current.first;
  final rest = current.skip(1).toList();
  final cli = _Cli(
    out: output,
    err: errors,
    given: directory,
    parts: (runner: runner, read: read, post: post, lints: lints, finder: finder, api: api),
    environment: environment,
  );
  if (_standalone(command, rest) case final run?) return run(cli, command, rest);
  final run = (_parsers[command] ?? _parseCheck)(cli, rest);
  if (run == null) return cli.wrong(command, rest);
  final config = await cli.config();
  if (config == null) return exitConfig;
  return run(config);
}

/// Gives the exit code of the arguments [current] that need no command: the help, the version, or a command
/// that is not known. Else gives `null`.
int? _answerAtOnce(List<String> current, {required StringSink out, required StringSink err, Directory? directory}) {
  final command = current.firstOrNull;
  if (command == null || command == 'help' || command == '--help' || command == '-h') {
    final topic = command == 'help' ? current.elementAtOrNull(1) : null;
    if (topic != null) return _helpOf(out, err, topic);
    out.writeln(usage);
    return exitOk;
  }
  if (command == '--version') {
    out.writeln(versionText(lockedVersions(directory ?? .current)));
    return exitOk;
  }
  if (!_commands.contains(command)) {
    err.writeln('cadence: there is no command $command. Run cadence --help to see the commands.');
    return exitUsage;
  }
  if (current.skip(1).any((argument) => argument == '--help' || argument == '-h')) return _helpOf(out, err, command);
  return null;
}

/// The context of one run of the CLI: the output, the folder of the service, and the parts that a test can replace.
final class _Cli {
  _Cli({
    required this.out,
    required this.err,
    required this.given,
    required this.parts,
    required this.environment,
  });

  /// The normal output.
  final StringSink out;

  /// The output of the errors.
  final StringSink err;

  /// The folder of the service that the caller gave, or `null` for the current folder.
  final Directory? given;

  /// The parts that a test can replace:
  ///
  /// - the runner of the Dart programs of the app
  /// - the reader of the snapshots
  /// - the post of a webhook
  /// - the lints and the finder of the issues
  /// - the dev API
  final _Parts parts;

  /// Runs the Dart programs of the app.
  AppRunner get runner => parts.runner;

  /// Calls the dev API of a running app.
  DevApi get api => parts.api;

  /// The environment variables that replace the variables of the process, or `null`.
  final Map<String, String>? environment;

  /// The folder of the service.
  Directory get directory => given ?? .current;

  /// Writes why the arguments [rest] of the [command] are wrong, and gives the exit code.
  int wrong(String command, List<String> rest) {
    _wrongArguments(err, command, rest);
    return exitUsage;
  }

  /// Loads `cadence.yaml`. If it has problems, writes them to [err] and gives `null`.
  Future<CadenceConfig?> config() async => _valueOr(
    await loadCadenceConfig(directory: given),
    '${CadenceConfig.fileName} has problems. Issues: ',
    count: true,
  );

  /// Gives the value of the [result]. If it is a `Fail`, writes the [message] and each issue to [err], and gives
  /// `null`.
  T? _valueOr<T>(Checked<T> result, String message, {bool count = false}) {
    if (result case Pass(:final value)) return value;
    final issues = result.issuesOrNull!;
    err.writeln(count ? '$message${issues.length}.' : message);
    for (final issue in issues) {
      err.writeln(issueLine(issue));
    }
    return null;
  }

  /// Gives the store of an environment from the [result]. If it is a `Fail`, writes the [message] and each issue to
  /// [err], and gives `null`.
  T? fromEnvironment<T>(Checked<T> result, String message) => _valueOr(result, message);
}

/// The parts of [runCli] that a test can replace.
typedef _Parts = ({
  AppRunner runner,
  SnapshotReader read,
  WebhookPost post,
  LintRunner lints,
  IssueFinder finder,
  DevApi api,
});

/// The steps of a command that reads `cadence.yaml`, after the parse of its options.
typedef _Run = Future<int> Function(CadenceConfig config);

/// Parses the options [rest] of a command that reads `cadence.yaml`. Gives its steps, or `null` if an option is
/// wrong.
typedef _Parse = _Run? Function(_Cli cli, List<String> rest);
