part of 'run_cli.dart';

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
_Run? _parseWebhook(_Cli cli, List<String> rest) => switch (WebhookSendOptions.tryParse(rest)) {
  final options? => _known(
    'webhook',
    const [],
    (_) => webhookSend(options, out: cli.out, err: cli.err, post: cli.parts.post),
  ),
  null => null,
};

/// Parses the options of `cadence token`.
_Run? _parseToken(_Cli cli, List<String> rest) => switch (TokenOptions.tryParse(rest)) {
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
