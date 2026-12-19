part of 'run_cli.dart';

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
  final (port, wrongPort, afterPort) = _port(afterAuth);
  final (host, left) = _value(afterPort, '--host');
  final wrong = (speed != null && clockSpeed == null) || (auth != null && auth != 'local') || wrongPort || host == '';
  if (wrong) return null;
  return _known(
    'dev',
    left,
    _devRun(
      cli,
      clockSpeed: clockSpeed,
      localAuth: auth == 'local',
      port: port,
      host: host ?? (cli.environment ?? Platform.environment)['HOST'],
      expose: left.contains('--expose'),
    ),
  );
}

/// Gives the run of `cadence dev` with the options of the command line.
_Run _devRun(
  _Cli cli, {
  required num? clockSpeed,
  required bool localAuth,
  required int? port,
  required String? host,
  required bool expose,
}) =>
    (config) => dev(
      config,
      directory: cli.directory,
      runner: cli.runner,
      err: cli.err,
      clockSpeed: clockSpeed,
      localAuth: localAuth,
      port: port,
      host: host,
      expose: expose,
    );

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
    final options = _infraOptionsOf(more);
    if (options == null) return null;
    return _known(
      'infra',
      const [],
      (config) => infraExport(
        config,
        directory: cli.directory,
        runner: cli.runner,
        out: cli.out,
        err: cli.err,
        format: options.format,
        outDirectory: options.outDirectory,
        policy: options.policy,
      ),
    );
  }
  return null;
}

/// The options of `cadence infra export`.
typedef _InfraOptions = ({InfraFormat format, String? outDirectory, PolicyOptions policy});

/// The pattern of a suffix: letters, digits, `_` and `-`, as in the names of AWS resources.
final _suffixPattern = RegExp(r'^[A-Za-z0-9_-]+$');

/// Gives the options of `cadence infra export` in [arguments], or `null` if an option is wrong.
_InfraOptions? _infraOptionsOf(List<String> arguments) {
  final (format, afterFormat) = _value(arguments, '--format');
  final (outDirectory, afterOut) = _value(afterFormat, '--out');
  final (name, afterName) = _value(afterOut, '--name');
  final (suffix, afterSuffix) = _value(afterName, '--suffix');
  final (partition, afterPartition) = _value(afterSuffix, '--partition');
  final left = [...afterPartition]..remove('--wildcard-policy');
  final infraFormat = InfraFormat.values.where((value) => value.name == format).firstOrNull;
  final badSuffix = suffix != null && !_suffixPattern.hasMatch(suffix);
  final badPartition = partition != null && !awsPartitions.contains(partition);
  if (infraFormat == null || outDirectory == '' || name == '' || left.isNotEmpty) return null;
  if (badSuffix || badPartition) return null;
  final policy = (
    names: (name: name ?? '*', suffix: suffix ?? ''),
    partition: partition ?? 'aws',
    wildcard: afterPartition.contains('--wildcard-policy'),
  );
  return (format: infraFormat, outDirectory: outDirectory, policy: policy);
}
