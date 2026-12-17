part of 'run_cli.dart';

/// The steps of a command: they parse the arguments [rest] of the [command], run it, and give the exit code.
typedef _Command = Future<int> Function(_Cli cli, String command, List<String> rest);

/// Gives the steps of a [command] that has its own parse of the arguments [rest], or `null`.
///
/// The other commands read `cadence.yaml` and their options in [runCli].
_Command? _standalone(String command, List<String> rest) => switch (command) {
  'add' => _add,
  'build' => _build,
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
  final options = AddOptions.tryParse(rest);
  if (options == null) return cli.wrong(command, rest);
  final package = _packageName(cli.directory);
  if (package == null) {
    cli.err.writeln('cadence add: there is no pubspec.yaml with a name in ${cli.directory.path}.');
    return exitConfig;
  }
  return add(options, directory: cli.directory, package: package, out: cli.out, err: cli.err);
}

/// The command `cadence build lambda`.
Future<int> _build(_Cli cli, String command, List<String> rest) async {
  final options = BuildLambdaOptions.tryParse(rest);
  if (options == null) return cli.wrong(command, rest);
  return buildLambda(options, directory: cli.directory, out: cli.out, err: cli.err);
}

/// The command `cadence create`.
Future<int> _create(_Cli cli, String command, List<String> rest) async {
  final options = CreateOptions.tryParse(rest);
  if (options == null) return cli.wrong(command, rest);
  return create(options, directory: cli.directory, out: cli.out, err: cli.err);
}

/// The commands `cadence explorer` and `cadence trace --env`: they read the traces of an environment.
Future<int> _envTraces(_Cli cli, String command, List<String> rest) async {
  final options = EnvOptions.tryParse(command, rest);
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
  final options = OutboxOptions.tryParse(rest);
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
  final options = JobEnvOptions.tryParse(rest);
  if (options == null) return cli.wrong(command, rest);
  final config = await cli.config();
  if (config == null) return exitConfig;
  final queues = cli.fromEnvironment(
    environmentQueues(config, options.environment, environment: cli.environment),
    'cadence job: the environment ${options.environment} has no queues that it can read.',
  );
  if (queues == null) return exitConfig;
  final (client, names) = queues;
  try {
    if (options.action != 'enqueue') return await moveDeadJob(options, client, names, out: cli.out, err: cli.err);
    return await _enqueue(cli, config, (options: options, client: client, names: names));
  } finally {
    client.close();
  }
}

/// Adds a job to the queue of an environment.
Future<int> _enqueue(
  _Cli cli,
  CadenceConfig config,
  ({JobEnvOptions options, SqsClient client, QueueNames names}) to,
) => enqueueJob(
  config,
  job: to.options.jobId,
  input: to.options.input!,
  environment: to.options.environment,
  client: to.client,
  prefix: to.names.prefix,
  suffix: to.names.suffix,
  directory: cli.directory,
  runner: cli.runner,
  out: cli.out,
  err: cli.err,
);

/// The commands `cadence explain` and `cadence trace`: they call the dev API of a running app.
///
/// These commands need no `cadence.yaml`. The namespace gives the path of the dev API.
Future<int> _devTrace(_Cli cli, String command, List<String> rest) async {
  final namespace = await namespaceOf((await loadCadenceConfig(directory: cli.given)).valueOrNull, cli.directory);
  final options = TraceOptions.tryParse(command, rest, namespace: namespace);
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
