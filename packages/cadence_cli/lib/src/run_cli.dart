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
  final command = current.firstOrNull;
  if (command == null || command == 'help' || command == '--help' || command == '-h') {
    final topic = command == 'help' ? current.elementAtOrNull(1) : null;
    if (topic != null) return _helpOf(output, errors, topic);
    output.writeln(usage);
    return exitOk;
  }
  if (command == '--version') {
    output.writeln(versionText(lockedVersions(directory ?? .current)));
    return exitOk;
  }
  if (!_commands.contains(command)) {
    errors.writeln('cadence: there is no command $command. Run cadence --help to see the commands.');
    return exitUsage;
  }
  if (current.skip(1).any((argument) => argument == '--help' || argument == '-h')) {
    return _helpOf(output, errors, command);
  }
  var rest = current.skip(1).toList();
  final cli = _Cli(
    out: output,
    err: errors,
    given: directory,
    runner: runner,
    api: api,
    environment: environment,
  );
  if (_standalone(command, rest) case final run?) return run(cli, command, rest);
  num? clockSpeed;
  String? auth;
  TokenOptions? tokenOptions;
  WebhookSendOptions? webhookOptions;
  String? apiVersion;
  String? outFile;
  String? server;
  String? contractName;
  String? ref;
  String? uses;
  String? eventFile;
  InfraFormat? infraFormat;
  String? infraOut;
  String? messagesOut;
  String? messagesDir;
  String? messagesBase;
  var messagesCheckMode = false;
  String? sqlFile;
  int? port;
  int? mockSeed;
  String? mockCors;
  var wrong = false;
  if (command == 'dev') {
    final String? speed;
    (speed, rest) = _value(rest, '--clock-speed');
    if (speed != null) {
      clockSpeed = num.tryParse(speed);
      wrong = clockSpeed == null || clockSpeed <= 0 || clockSpeed.isNaN || clockSpeed.isInfinite;
    }
    (auth, rest) = _value(rest, '--auth');
    final bool wrongPort;
    (port, wrongPort, rest) = _port(rest);
    if ((auth != null && auth != 'local') || wrongPort) wrong = true;
  } else if (command == 'mock') {
    final String? seed;
    final bool wrongPort;
    (port, wrongPort, rest) = _port(rest);
    (seed, rest) = _value(rest, '--seed');
    (mockCors, rest) = _value(rest, '--cors');
    mockSeed = seed == null ? null : int.tryParse(seed);
    wrong = wrongPort || (seed != null && mockSeed == null) || (mockCors != null && !_isOrigin(mockCors));
  } else if (command == 'job') {
    // The command is job list. The other actions of job return above.
    rest = rest.skip(1).toList();
  } else if (command == 'openapi') {
    (apiVersion, rest) = _value(rest, '--api-version');
    (outFile, rest) = _value(rest, '--out');
    (server, rest) = _value(rest, '--server');
    wrong = apiVersion == '' || outFile == '' || server == '';
  } else if (command == 'routes') {
    (uses, rest) = _value(rest, '--uses');
    (sqlFile, rest) = _value(rest, '--sql');
    final indexes = rest.contains('--indexes');
    // The options --uses and --indexes take no other option. --sql goes only with --indexes.
    wrong =
        uses == '' ||
        sqlFile == '' ||
        (sqlFile != null && !indexes) ||
        (uses != null || indexes) && rest.length != (indexes ? 1 : 0) ||
        uses != null && indexes;
  } else if (command == 'diff') {
    if (rest case [final value] when !value.startsWith('-')) ref = value;
    wrong = ref == null;
    rest = const [];
  } else if (command == 'infra') {
    String? format;
    if (rest case ['export', ...final more]) {
      (format, rest) = _value(more, '--format');
      (infraOut, rest) = _value(rest, '--out');
      infraFormat = InfraFormat.values.where((value) => value.name == format).firstOrNull;
      wrong = infraFormat == null || infraOut == '' || rest.isNotEmpty;
    } else {
      wrong = true;
    }
    rest = const [];
  } else if (command == 'messages') {
    if (rest case ['init', ...final more]) {
      (messagesOut, rest) = _value(more, '--out');
      wrong = messagesOut == '';
    } else if (rest case ['check', ...final more]) {
      messagesCheckMode = true;
      (messagesDir, rest) = _value(more, '--dir');
      (messagesBase, rest) = _value(rest, '--base');
      wrong = messagesDir == '' || messagesBase == '' || rest.contains('--force');
    } else {
      wrong = true;
    }
  } else if (command == 'invoke') {
    if (rest case [final value] when !value.startsWith('-')) eventFile = value;
    wrong = eventFile == null;
    rest = const [];
  } else if (command == 'contracts') {
    if (rest case [final name] when !name.startsWith('-')) {
      contractName = name;
      rest = const [];
    }
  } else if (command == 'webhook') {
    webhookOptions = WebhookSendOptions.parse(rest);
    wrong = webhookOptions == null;
    rest = const [];
  } else if (command == 'token') {
    tokenOptions = TokenOptions.parse(rest);
    wrong = tokenOptions == null;
    rest = const [];
  }
  final options = rest.toSet();
  final known = _options[command];
  if (wrong || known == null || !known.containsAll(options) || options.length != rest.length) {
    _wrongArguments(errors, command, current.skip(1).toList());
    return exitUsage;
  }

  final config = await cli.config();
  if (config == null) return exitConfig;
  final service = cli.directory;
  return switch (command) {
    'dev' => dev(
      config,
      directory: service,
      runner: runner,
      err: errors,
      clockSpeed: clockSpeed,
      localAuth: auth == 'local',
      port: port,
    ),
    'mock' => mock(config, directory: service, runner: runner, port: port, seed: mockSeed ?? 0, cors: mockCors),
    'openapi' => openApi(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      version: apiVersion,
      file: outFile,
      server: server,
      asyncApi: options.contains('--asyncapi'),
    ),
    'contracts' => contracts(config, directory: service, runner: runner, out: output, err: errors, name: contractName),
    'diff' => diff(config, ref!, directory: service, runner: runner, out: output, err: errors, read: read),
    'upgrade' => upgrade(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      offline: options.contains('--offline'),
      lints: lints,
      finder: finder,
    ),
    'webhook' => webhookSend(webhookOptions!, out: output, err: errors, post: post),
    'token' => token(tokenOptions!, directory: service, out: output, err: errors),
    'config' => configVariables(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      json: options.contains('--json'),
    ),
    'job' => jobs(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      json: options.contains('--json'),
    ),
    'infra' => infraExport(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      format: infraFormat!,
      outDirectory: infraOut,
    ),
    'messages' when messagesCheckMode => messagesCheck(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      folder: messagesDir,
      base: messagesBase,
    ),
    'messages' => messagesInit(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      path: messagesOut,
      force: options.contains('--force'),
    ),
    'invoke' => invoke(config, eventFile!, directory: service, runner: runner, out: output, err: errors),
    'routes' when uses != null => routeUses(config, uses, directory: service, runner: runner, out: output, err: errors),
    'routes' when options.contains('--indexes') => routeIndexes(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      sqlFile: sqlFile,
    ),
    'routes' => routes(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      json: options.contains('--json'),
      anonymous: options.contains('--anonymous'),
    ),
    _ => check(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      lints: lints,
      suggestIssues: options.contains('--suggest-issues'),
      checkIssues: options.contains('--issues'),
      failOnIssues: options.contains('--fail'),
      checkSamples: options.contains('--samples'),
      finder: finder,
    ),
  };
}

/// The context of one run of the CLI: the output, the folder of the service, and the parts that a test can replace.
final class _Cli {
  _Cli({
    required this.out,
    required this.err,
    required this.given,
    required this.runner,
    required this.api,
    required this.environment,
  });

  /// The normal output.
  final StringSink out;

  /// The output of the errors.
  final StringSink err;

  /// The folder of the service that the caller gave, or `null` for the current folder.
  final Directory? given;

  /// Runs the Dart programs of the app.
  final AppRunner runner;

  /// Calls the dev API of a running app.
  final DevApi api;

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
