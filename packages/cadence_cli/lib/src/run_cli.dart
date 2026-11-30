/// The entry point of the `cadence` command.
library;

import 'dart:io';

import 'package:cadence/cadence.dart' show TraceStore;
import 'package:cadence_aws/cadence_aws.dart' show SqsClient;
import 'package:cadence_contract/cadence_contract.dart';

import 'add_command.dart';
import 'app_runner.dart';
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
import 'templates/shelf_template.g.dart' show cliVersion;
import 'token_command.dart';
import 'trace_command.dart';
import 'upgrade_command.dart';
import 'webhook_command.dart';

/// The text that tells how to use the command.
const usage = '''
Usage: cadence <command> [options]

Write the help of one command with cadence <command> --help, or cadence help <command>.
Write the version of cadence_cli and of the cadence packages of the service with cadence --version.

Commands:
  add job <Name>
           Write a job and its test to lib/jobs and test/jobs, and write the lines to add to the app.
  add webhook <provider>
           Write a webhook endpoint and its test to lib/webhooks and test/webhooks. The providers are: stripe.
  check    Build the app with the tooling root, and compare the contract snapshots with their files.
           --suggest-issues  Find the issue kinds that each handler can give, and write each kind that its
                             endpoint does not document, with the line to add.
           --issues          Compare the issues of each endpoint with the issue coverage of the tests and with
                             the kinds of --suggest-issues. Run dart test first.
           --fail            With --issues, give 1 if there is a finding.
           --samples         Check that each contract agrees with its samples, and that each endpoint has a
                             sample request.
  create <name>
           Write a new service from a template to the folder <name>, then run dart pub get and dart format.
           --runtime <name>    The runtime: shelf (the default), dart_frog, lambda, server or relic.
           --infra <format>    With lambda: write the infrastructure to infra/ as cdk or terraform.
           --db postgres       Keep the notes in Postgres, with DATABASE_URL. The tests use a store in memory.
           --db sqlite         Keep the notes in a SQLite file, with DATABASE_PATH. For one process only.
           --cadence-path <dir>  Use the packages of a checkout of cadence in <dir>, not the packages of
                               pub.dev.
  config   List the variables of the ConfigContract that config in cadence.yaml names: the name, the type,
           required or not, the default, secret or not, and the other rules.
           --json        Write the variables as JSON.
  contracts [<name>]
           List the contracts and the endpoints that use them. With a name, write the full contract: its uses, its
           JSON Schema and its CDDL.
  dev      Serve the app on localhost with the dev root.
           --port <port>       The port. The default is PORT, or 8080.
           --clock-speed <n>   Make n seconds pass in each second for the jobs and the stores.
           --auth local        Use the authenticator of auth.local with the local issuer.
  explorer --env <name>
           Serve the explorer on localhost with the requests and the traces of the trace store of the environment
           in cadence.yaml. The AWS variables give the credentials. Press Ctrl+C to stop.
           --port <port>       The port. The default is 8080.
  explain <method> <target>
           Send a dry run of the request to cadence dev, and write its trace. The handler does not run, and the work
           rolls back. Gives 1 if a step stops the request before the handler.
           --body <file>       The body of the request. The default content type is application/json.
           --token <token>     A bearer token.
           --header <h: v>     A header. Give it one or more times.
           --url <url>         The URL of cadence dev. The default is http://localhost:PORT (8080).
           --json              Write the result as JSON.
  diff <git-ref>
           Compare the contract snapshot of each version with its file at the git reference, and mark each breaking
           change. Gives 1 if a change is breaking.
  infra export --format json|cdk|terraform
           Write what the infrastructure needs as JSON: the Lambda functions of lambda.functions with their route
           keys, authorizer scopes, streams and rate limits; the job queues; and the schedules of EventBridge
           Scheduler. With cdk or terraform, also write the template that reads the JSON.
           --out <dir>     The folder of the files. The default for cdk and terraform is infra. Without it,
                           json writes to the standard output.
  invoke <event.json>
           Give the Lambda event of the file to the app through the Lambda adapter, and write the payload of the
           answer. The formats are API Gateway v1 and v2, Function URL, ALB, SQS jobs and EventBridge
           Scheduler. Each caller is anonymous.
  job list
           List the jobs, their queues and the next slots of each schedule, in the zone of the schedule and in
           UTC.
           --json        Write the listing as JSON.
  job enqueue <Job> --input <input> --env <name>
  job retry <jobId> --env <name>
  job discard <jobId> --reason <text> --env <name>
           Send a job to its queue in the environment in cadence.yaml, after the contract of the job checks the
           input. Or send a dead job to its queue again, or delete it. The environment needs queues: the prefix of
           the queue names. The AWS variables give the credentials.
  messages init
           Write the English messages of the problems to lib/i18n/cadence_en.i18n.json, a translation file of
           Slang, with an entry for each domain kind of the app. Change the text, and add a file for each locale.
           --out <file>     The path of the file.
           --force          Write the file again if it exists.
  messages check
           List the messages that do not come from Slang: for each locale, the keys that fall back to the base
           locale, and the keys with no entry in the base file. Gives 1 if a message falls back.
           --dir <folder>   The folder of the files cadence_<locale>.i18n.json. The default is lib/i18n.
           --base <locale>  The base locale. The default is en.
  mock     Serve a mock of the app on localhost: each handler gives a documented response, and each request goes
           through its contract. A request chooses a response with Prefer: code=<status> or Prefer: example=<name>.
           --port <port>       The port. The default is PORT, or 8080.
           --seed <n>          The seed of the samples. The default is 0.
           --cors <origin>     Allow a browser on the origin, for example http://localhost:3000.
  openapi  Write the OpenAPI 3.1 document of each version. With two or more versions, the JSON has each document by
           its version.
           --api-version <v>  Write the document of the API version v only.
           --out <file>       Write to the file. With two or more versions, each file has .v<version> before its
                              extension.
           --server <url>     The base URL of the API. The default is /.
           --asyncapi         Write the AsyncAPI 3.0 document of the outbox and analytics events instead.
  outbox --env <name>
           Write the open entries of the outbox of the environment in cadence.yaml, oldest first, and the lag. The
           environment needs outbox: the name of the DynamoDB table. The AWS variables give the credentials.
           --failed            Write the dead entries and the codes of their issues.
           --limit <n>         The most entries to write. The default is 50.
           --json              Write the entries as JSON.
  routes   List the routes of the app.
           --json         Write the listing as JSON.
           --anonymous    List only the routes that an anonymous caller can call.
           --uses <name>  List each endpoint that the contract gets to, also as a nested contract.
           --indexes      List the index that each sort of an endpoint needs: the sort field and the tie breaker.
           --sql <file>   With --indexes: write a create index statement for each index to the file, with the
                          tables and the columns of indexes in cadence.yaml.
  token    Write a token of the local issuer of dev --auth local.
           --sub <id>          The subject. Required.
           --scope <scope>     A scope. Give it one or more times.
           --tenant <id>       The tenant.
           --expires-in <t>    The time until the token expires, for example 30m or 2h. The default is 1h, and the
                               maximum is 365d.
  trace <requestId>
           Write the trace of a request that cadence dev kept.
           --url <url>         The URL of cadence dev. The default is http://localhost:PORT (8080).
           --env <name>        Read the trace from the trace store of the environment in cadence.yaml, not from
                               cadence dev. The AWS variables give the credentials.
           --json              Write the trace as JSON.
  upgrade  Run dart pub upgrade for the cadence packages, run the codemods of the new versions, then cadence check.
           --offline     Give --offline to dart pub upgrade.
  webhook send <provider> <type>
           Send an example event of the provider, signed as the provider signs it. The providers are: stripe, standard.
           --to <path or URL>  The route. The default is /webhooks/<provider> on localhost:PORT (8080).
           --secret <secret>   The secret of the dev root. The default is CADENCE_WEBHOOK_SECRET.
           --id <event id>     The id of the event. The default is a new id.
           --data <JSON>       The data of a standard event. The default is {}.''';

/// The commands of [usage].
const _commands = {
  'add',
  'check',
  'config',
  'contracts',
  'create',
  'dev',
  'diff',
  'explain',
  'explorer',
  'infra',
  'invoke',
  'job',
  'messages',
  'mock',
  'openapi',
  'outbox',
  'routes',
  'token',
  'trace',
  'upgrade',
  'webhook',
};

/// The example of each command that needs an argument.
const _examples = {
  'add': 'cadence add job SendReminder',
  'create': 'cadence create my_notes',
  'diff': 'cadence diff main',
  'explain': 'cadence explain GET /notes/nte_1',
  'explorer': 'cadence explorer --env prod',
  'infra': 'cadence infra export --format json',
  'invoke': 'cadence invoke event.json',
  'job': 'cadence job retry job_1 --env prod',
  'messages': 'cadence messages init',
  'outbox': 'cadence outbox --env prod',
  'token': 'cadence token --sub usr_1',
  'trace': 'cadence trace req_1',
  'webhook': 'cadence webhook send stripe payment_intent.succeeded',
};

/// Gives the lines of [usage] for the [command]: each block that starts with the name of the command.
///
/// Gives `null` if [usage] has no block for the command.
String? commandUsage(String command) {
  final lines = <String>[];
  var inside = false;
  for (final line in usage.split('\n')) {
    // A line with two spaces and a word starts the block of a command. The other lines continue the block.
    if (RegExp(r'^  (\S+)').firstMatch(line) case final start?) inside = start[1] == command;
    if (inside) lines.add(line);
  }
  return lines.isEmpty ? null : ['Usage of cadence $command:', ...lines].join('\n');
}

/// Gives the text of `cadence --version`: the version of `cadence_cli` and of each cadence package in [locked].
String versionText(Map<String, String> locked) => [
  'cadence_cli $cliVersion',
  for (final MapEntry(key: name, value: version) in locked.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
    if (name != 'cadence_cli') '$name $version (pubspec.lock)',
].join('\n');

/// Writes the help of the [topic] to [out], and gives the exit code.
int _helpOf(StringSink out, StringSink err, String topic) {
  if (commandUsage(topic) case final text?) {
    out.writeln(text);
    return exitOk;
  }
  err.writeln('cadence: there is no command $topic. Run cadence --help to see the commands.');
  return exitUsage;
}

/// Writes why the arguments [rest] of the [command] are wrong, and the help of the command, to [err].
void _wrongArguments(StringSink err, String command, List<String> rest) {
  final example = _examples[command];
  final firstOption = rest.where((argument) => argument.startsWith('-')).firstOrNull;
  if (rest.every((argument) => argument.startsWith('-')) && example != null) {
    err.writeln('cadence $command needs an argument, for example $example.');
  } else if (firstOption != null) {
    err.writeln('cadence $command: the option $firstOption is unknown, or its value is wrong.');
  } else {
    err.writeln('cadence $command: the arguments ${rest.join(' ')} are wrong.');
  }
  if (commandUsage(command) case final text?) err.writeln(text);
}

/// The options of each command.
const _options = {
  'check': {'--suggest-issues', '--issues', '--fail', '--samples'},
  'config': {'--json'},
  'contracts': <String>{},
  'dev': <String>{},
  'infra': <String>{},
  'invoke': <String>{},
  'job': {'--json'},
  'messages': {'--force'},
  'mock': <String>{},
  'diff': <String>{},
  'openapi': {'--asyncapi'},
  'routes': {'--json', '--anonymous', '--indexes'},
  'token': <String>{},
  'upgrade': {'--offline'},
  'webhook': <String>{},
};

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
    await CadenceConfig.load(directory: given),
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

/// The parse of the options of each command that reads `cadence.yaml`. The other commands use [_parseCheck].
const _parsers = <String, _Parse>{
  'dev': _parseDev,
  'mock': _parseMock,
  'openapi': _parseOpenApi,
  'routes': _parseRoutes,
  'diff': _parseDiff,
  'infra': _parseInfra,
  'messages': _parseMessages,
  'invoke': _parseInvoke,
  'contracts': _parseContracts,
  'webhook': _parseWebhook,
  'token': _parseToken,
  'job': _parseJobList,
  'upgrade': _parseUpgrade,
  'config': _parseConfig,
};

/// Gives [run] if each option of [rest] is an option of the [command], with no option two times. Else gives `null`.
_Run? _known(String command, List<String> rest, _Run run) {
  final known = _options[command];
  final options = rest.toSet();
  return known != null && known.containsAll(options) && options.length == rest.length ? run : null;
}

/// Gives the clock speed of the [value] of `--clock-speed`, or `null` if it is not a positive, finite number.
num? _clockSpeed(String value) => switch (num.tryParse(value)) {
  final speed? when speed > 0 && speed.isFinite => speed,
  _ => null,
};

/// Parses the options of `cadence dev`.
_Run? _parseDev(_Cli cli, List<String> rest) {
  final (speed, afterSpeed) = _value(rest, '--clock-speed');
  final clockSpeed = speed == null ? null : _clockSpeed(speed);
  final (auth, afterAuth) = _value(afterSpeed, '--auth');
  final (port, wrongPort, left) = _port(afterAuth);
  if ((speed != null && clockSpeed == null) || (auth != null && auth != 'local') || wrongPort) return null;
  return _known(
    'dev',
    left,
    (config) => dev(
      config,
      directory: cli.directory,
      runner: cli.runner,
      err: cli.err,
      clockSpeed: clockSpeed,
      localAuth: auth == 'local',
      port: port,
    ),
  );
}

/// Parses the options of `cadence mock`.
_Run? _parseMock(_Cli cli, List<String> rest) {
  final (port, wrongPort, afterPort) = _port(rest);
  final (seed, afterSeed) = _value(afterPort, '--seed');
  final (cors, left) = _value(afterSeed, '--cors');
  final mockSeed = seed == null ? null : int.tryParse(seed);
  if (wrongPort || (seed != null && mockSeed == null) || (cors != null && !_isOrigin(cors))) return null;
  return _known(
    'mock',
    left,
    (config) => mock(config, directory: cli.directory, runner: cli.runner, port: port, seed: mockSeed ?? 0, cors: cors),
  );
}

/// Parses the options of `cadence openapi`.
_Run? _parseOpenApi(_Cli cli, List<String> rest) {
  final (version, afterVersion) = _value(rest, '--api-version');
  final (file, afterFile) = _value(afterVersion, '--out');
  final (server, left) = _value(afterFile, '--server');
  if (version == '' || file == '' || server == '') return null;
  return _known(
    'openapi',
    left,
    (config) => openApi(
      config,
      directory: cli.directory,
      runner: cli.runner,
      out: cli.out,
      err: cli.err,
      version: version,
      file: file,
      server: server,
      asyncApi: left.contains('--asyncapi'),
    ),
  );
}

/// Parses the options of `cadence routes`: `--uses`, `--indexes` with `--sql`, or the options of the list.
_Run? _parseRoutes(_Cli cli, List<String> rest) {
  final (uses, afterUses) = _value(rest, '--uses');
  final (sqlFile, left) = _value(afterUses, '--sql');
  final indexes = left.contains('--indexes');
  // The options --uses and --indexes take no other option. --sql goes only with --indexes.
  if (uses == '' || sqlFile == '' || (sqlFile != null && !indexes) || (uses != null && indexes)) return null;
  if ((uses != null || indexes) && left.length != (indexes ? 1 : 0)) return null;
  return _known('routes', left, switch (uses) {
    final uses? => (config) => routeUses(
      config,
      uses,
      directory: cli.directory,
      runner: cli.runner,
      out: cli.out,
      err: cli.err,
    ),
    null when indexes => (config) => _routeIndexes(cli, config, sqlFile: sqlFile),
    null => (config) => _routeList(cli, config, left),
  });
}

/// Runs `cadence routes --indexes`.
Future<int> _routeIndexes(_Cli cli, CadenceConfig config, {required String? sqlFile}) =>
    routeIndexes(config, directory: cli.directory, runner: cli.runner, out: cli.out, err: cli.err, sqlFile: sqlFile);

/// Runs `cadence routes` with the options [left]: the list of the routes.
Future<int> _routeList(_Cli cli, CadenceConfig config, List<String> left) => routes(
  config,
  directory: cli.directory,
  runner: cli.runner,
  out: cli.out,
  err: cli.err,
  json: left.contains('--json'),
  anonymous: left.contains('--anonymous'),
);

/// Parses the argument of `cadence diff`: one git reference.
_Run? _parseDiff(_Cli cli, List<String> rest) => switch (rest) {
  [final ref] when !ref.startsWith('-') => _known(
    'diff',
    const [],
    (config) => diff(
      config,
      ref,
      directory: cli.directory,
      runner: cli.runner,
      out: cli.out,
      err: cli.err,
      read: cli.parts.read,
    ),
  ),
  _ => null,
};

/// Parses the options of `cadence infra export`.
_Run? _parseInfra(_Cli cli, List<String> rest) {
  if (rest case ['export', ...final more]) {
    final (format, afterFormat) = _value(more, '--format');
    final (outDirectory, left) = _value(afterFormat, '--out');
    final infraFormat = InfraFormat.values.where((value) => value.name == format).firstOrNull;
    if (infraFormat == null || outDirectory == '' || left.isNotEmpty) return null;
    return _known(
      'infra',
      const [],
      (config) => infraExport(
        config,
        directory: cli.directory,
        runner: cli.runner,
        out: cli.out,
        err: cli.err,
        format: infraFormat,
        outDirectory: outDirectory,
      ),
    );
  }
  return null;
}

/// Parses the options of `cadence messages init` and `cadence messages check`.
_Run? _parseMessages(_Cli cli, List<String> rest) => switch (rest) {
  ['init', ...final more] => _parseMessagesInit(cli, more),
  ['check', ...final more] => _parseMessagesCheck(cli, more),
  _ => null,
};

/// Parses the options of `cadence messages init`.
_Run? _parseMessagesInit(_Cli cli, List<String> more) {
  final (path, left) = _value(more, '--out');
  if (path == '') return null;
  return _known(
    'messages',
    left,
    (config) => messagesInit(
      config,
      directory: cli.directory,
      runner: cli.runner,
      out: cli.out,
      err: cli.err,
      path: path,
      force: left.contains('--force'),
    ),
  );
}

/// Parses the options of `cadence messages check`.
_Run? _parseMessagesCheck(_Cli cli, List<String> more) {
  final (folder, afterFolder) = _value(more, '--dir');
  final (base, left) = _value(afterFolder, '--base');
  if (folder == '' || base == '' || left.contains('--force')) return null;
  return _known(
    'messages',
    left,
    (config) => messagesCheck(
      config,
      directory: cli.directory,
      runner: cli.runner,
      out: cli.out,
      err: cli.err,
      folder: folder,
      base: base,
    ),
  );
}

/// Parses the argument of `cadence invoke`: the file of an event.
_Run? _parseInvoke(_Cli cli, List<String> rest) => switch (rest) {
  [final file] when !file.startsWith('-') => _known(
    'invoke',
    const [],
    (config) => invoke(config, file, directory: cli.directory, runner: cli.runner, out: cli.out, err: cli.err),
  ),
  _ => null,
};

/// Parses the argument of `cadence contracts`: the name of one contract, or no name.
_Run? _parseContracts(_Cli cli, List<String> rest) {
  final name = switch (rest) {
    [final name] when !name.startsWith('-') => name,
    _ => null,
  };
  return _known(
    'contracts',
    name == null ? rest : const [],
    (config) => contracts(config, directory: cli.directory, runner: cli.runner, out: cli.out, err: cli.err, name: name),
  );
}

/// Parses the options of `cadence webhook send`.
_Run? _parseWebhook(_Cli cli, List<String> rest) => switch (WebhookSendOptions.parse(rest)) {
  final options? => _known(
    'webhook',
    const [],
    (_) => webhookSend(options, out: cli.out, err: cli.err, post: cli.parts.post),
  ),
  null => null,
};

/// Parses the options of `cadence token`.
_Run? _parseToken(_Cli cli, List<String> rest) => switch (TokenOptions.parse(rest)) {
  final options? => _known(
    'token',
    const [],
    (_) => token(options, directory: cli.directory, out: cli.out, err: cli.err),
  ),
  null => null,
};

/// Parses the options of `cadence job list`. The other actions of `job` have their own parse.
_Run? _parseJobList(_Cli cli, List<String> rest) {
  final left = rest.skip(1).toList();
  return _known(
    'job',
    left,
    (config) => jobs(
      config,
      directory: cli.directory,
      runner: cli.runner,
      out: cli.out,
      err: cli.err,
      json: left.contains('--json'),
    ),
  );
}

/// Parses the options of `cadence upgrade`.
_Run? _parseUpgrade(_Cli cli, List<String> rest) => _known(
  'upgrade',
  rest,
  (config) => upgrade(
    config,
    directory: cli.directory,
    runner: cli.runner,
    out: cli.out,
    err: cli.err,
    offline: rest.contains('--offline'),
    lints: cli.parts.lints,
    finder: cli.parts.finder,
  ),
);

/// Parses the options of `cadence config`.
_Run? _parseConfig(_Cli cli, List<String> rest) => _known(
  'config',
  rest,
  (config) => configVariables(
    config,
    directory: cli.directory,
    runner: cli.runner,
    out: cli.out,
    err: cli.err,
    json: rest.contains('--json'),
  ),
);

/// Parses the options of `cadence check`.
_Run? _parseCheck(_Cli cli, List<String> rest) => _known(
  'check',
  rest,
  (config) => check(
    config,
    directory: cli.directory,
    runner: cli.runner,
    out: cli.out,
    err: cli.err,
    lints: cli.parts.lints,
    suggestIssues: rest.contains('--suggest-issues'),
    checkIssues: rest.contains('--issues'),
    failOnIssues: rest.contains('--fail'),
    checkSamples: rest.contains('--samples'),
    finder: cli.parts.finder,
  ),
);

/// The steps of a command: they parse the arguments [rest] of the [command], run it, and give the exit code.
typedef _Command = Future<int> Function(_Cli cli, String command, List<String> rest);

/// Gives the steps of a [command] that has its own parse of the arguments [rest], or `null`.
///
/// The other commands read `cadence.yaml` and their options in [runCli].
_Command? _standalone(String command, List<String> rest) => switch (command) {
  'add' => _add,
  'create' => _create,
  'explorer' => _envTraces,
  'trace' when rest.contains('--env') => _envTraces,
  'outbox' => _outbox,
  'job' when rest.firstOrNull != 'list' => _envJob,
  'explain' || 'trace' => _devTrace,
  _ => null,
};

/// The command `cadence add`.
Future<int> _add(_Cli cli, String command, List<String> rest) async {
  final options = AddOptions.parse(rest);
  if (options == null) return cli.wrong(command, rest);
  final package = _packageName(cli.directory);
  if (package == null) {
    cli.err.writeln('cadence add: there is no pubspec.yaml with a name in ${cli.directory.path}.');
    return exitConfig;
  }
  return add(options, directory: cli.directory, package: package, out: cli.out, err: cli.err);
}

/// The command `cadence create`.
Future<int> _create(_Cli cli, String command, List<String> rest) async {
  final options = CreateOptions.parse(rest);
  if (options == null) return cli.wrong(command, rest);
  return create(options, directory: cli.directory, out: cli.out, err: cli.err);
}

/// The commands `cadence explorer` and `cadence trace --env`: they read the traces of an environment.
Future<int> _envTraces(_Cli cli, String command, List<String> rest) async {
  final options = EnvOptions.parse(command, rest);
  if (options == null) return cli.wrong(command, rest);
  final config = await cli.config();
  if (config == null) return exitConfig;
  final traces = cli.fromEnvironment(
    environmentTraces(config, options.environment, environment: cli.environment),
    'cadence $command: the environment ${options.environment} has no trace store that it can read.',
  );
  if (traces == null) return exitConfig;
  if (command == 'trace') {
    return traceFromEnvironment(
      traces,
      options.requestId!,
      name: options.environment,
      out: cli.out,
      err: cli.err,
      json: options.json,
    );
  }
  return _explorer(cli, traces, (options: options, config: config));
}

/// Shows the traces of an environment in the explorer.
Future<int> _explorer(_Cli cli, TraceStore traces, ({EnvOptions options, CadenceConfig config}) of) async =>
    explorerFromEnvironment(
      traces,
      name: of.options.environment,
      out: cli.out,
      err: cli.err,
      port: of.options.port,
      namespace: await namespaceOf(of.config, cli.directory),
    );

/// The command `cadence outbox`: it reads the outbox of an environment.
Future<int> _outbox(_Cli cli, String command, List<String> rest) async {
  final options = OutboxOptions.parse(rest);
  if (options == null) return cli.wrong(command, rest);
  final config = await cli.config();
  if (config == null) return exitConfig;
  final store = cli.fromEnvironment(
    environmentOutbox(config, options.environment, environment: cli.environment),
    'cadence outbox: the environment ${options.environment} has no outbox that it can read.',
  );
  if (store == null) return exitConfig;
  try {
    return await showOutbox(options, store, out: cli.out, err: cli.err);
  } finally {
    store.client.close();
  }
}

/// The command `cadence job` with an action on the queues of an environment: `enqueue` or a move of a dead job.
Future<int> _envJob(_Cli cli, String command, List<String> rest) async {
  final options = JobEnvOptions.parse(rest);
  if (options == null) return cli.wrong(command, rest);
  final config = await cli.config();
  if (config == null) return exitConfig;
  final queues = cli.fromEnvironment(
    environmentQueues(config, options.environment, environment: cli.environment),
    'cadence job: the environment ${options.environment} has no queues that it can read.',
  );
  if (queues == null) return exitConfig;
  final (client, prefix) = queues;
  try {
    if (options.action != 'enqueue') return await moveDeadJob(options, client, prefix, out: cli.out, err: cli.err);
    return await _enqueue(cli, config, (options: options, client: client, prefix: prefix));
  } finally {
    client.close();
  }
}

/// Adds a job to the queue of an environment.
Future<int> _enqueue(
  _Cli cli,
  CadenceConfig config,
  ({JobEnvOptions options, SqsClient client, String prefix}) to,
) => enqueueJob(
  config,
  job: to.options.jobId,
  input: to.options.input!,
  environment: to.options.environment,
  client: to.client,
  prefix: to.prefix,
  directory: cli.directory,
  runner: cli.runner,
  out: cli.out,
  err: cli.err,
);

/// The commands `cadence explain` and `cadence trace`: they call the dev API of a running app.
///
/// These commands need no `cadence.yaml`. The namespace gives the path of the dev API.
Future<int> _devTrace(_Cli cli, String command, List<String> rest) async {
  final namespace = await namespaceOf((await CadenceConfig.load(directory: cli.given)).valueOrNull, cli.directory);
  final options = TraceOptions.parse(command, rest, namespace: namespace);
  if (options == null) return cli.wrong(command, rest);
  return command == 'explain'
      ? explain(options, out: cli.out, err: cli.err, api: cli.api)
      : trace(options, out: cli.out, err: cli.err, api: cli.api);
}

/// Gives the name of the package in the `pubspec.yaml` of [directory], or `null`.
String? _packageName(Directory directory) {
  try {
    for (final line in File('${directory.path}/pubspec.yaml').readAsLinesSync()) {
      if (line.startsWith('name:')) return line.substring('name:'.length).trim();
    }
  } on Object {
    return null;
  }
  return null;
}

/// Gives one line for the [issue], with `Issue.describe`: the code, the path, and the hint, if there is one.
String issueLine(Issue issue) => '  - ${issue.describe()}';

/// Takes the option `--port` and its value from [arguments].
///
/// Gives three values:
///
/// - The port, or `null` if the option is not there.
/// - `true` if the value is not a port from 0 to 65535.
/// - The other arguments.
(int?, bool, List<String>) _port(List<String> arguments) {
  final (value, rest) = _value(arguments, '--port');
  final port = value == null ? null : int.tryParse(value);
  return (port, value != null && (port == null || port < 0 || port > 65535), rest);
}

/// Gives the [arguments] with the new spelling of each old command and option.
///
/// The old spellings work for one version only:
///
/// - `cadence jobs` is now `cadence job list`.
/// - `cadence job enqueue <Job> --json <input>` is now `--input <input>`.
/// - `cadence openapi --version <v>` is now `--api-version <v>`.
///
/// For each old spelling, writes one line to [err] that gives the new spelling.
List<String> _currentSpelling(StringSink err, List<String> arguments) {
  void hint(String old, String current) =>
      err.writeln('cadence: $old is now $current. The old spelling works for one more version only.');
  switch (arguments) {
    case ['jobs', ...final rest]:
      hint('cadence jobs', 'cadence job list');
      return ['job', 'list', ...rest];
    case ['help', 'jobs', ...final rest]:
      hint('cadence jobs', 'cadence job list');
      return ['help', 'job', ...rest];
    case ['job', ...final rest] when rest.contains('enqueue'):
      return ['job', ..._option(hint, rest, command: 'cadence job enqueue', old: '--json', current: '--input')];
    case ['openapi', ...final rest]:
      return [
        'openapi',
        ..._option(hint, rest, command: 'cadence openapi', old: '--version', current: '--api-version'),
      ];
  }
  return arguments;
}

/// Gives the [arguments] of the [command] with the option [current] in place of the option [old].
///
/// The option can have the form `--name value` or `--name=value`. If [old] occurs, calls [hint] one time.
List<String> _option(
  void Function(String old, String current) hint,
  List<String> arguments, {
  required String command,
  required String old,
  required String current,
}) {
  final result = [
    for (final argument in arguments)
      if (argument == old || argument.startsWith('$old=')) current + argument.substring(old.length) else argument,
  ];
  if (arguments.any((argument) => argument == old || argument.startsWith('$old='))) {
    hint('$command $old', '$command $current');
  }
  return result;
}

/// Takes the option [name] and its value from [arguments], in the form `--name value` or `--name=value`.
///
/// Gives the value, or `null` if the option is not there, and the other arguments. If the option has no value, or
/// occurs two times, the value is an empty text.
(String?, List<String>) _value(List<String> arguments, String name) {
  String? value;
  final rest = <String>[];
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    final String? found;
    if (argument == name) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      found = i + 1 < arguments.length ? arguments[++i] : '';
    } else if (argument.startsWith('$name=')) {
      found = argument.substring(name.length + 1);
    } else {
      rest.add(argument);
      continue;
    }
    value = value == null ? found : '';
  }
  return (value, rest);
}

/// Whether [value] is an origin: `http` or `https`, a host, an optional port, and no path.
bool _isOrigin(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      (uri.path.isEmpty) &&
      !uri.hasQuery &&
      !uri.hasFragment;
}
