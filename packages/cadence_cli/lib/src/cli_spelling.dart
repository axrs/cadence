part of 'run_cli.dart';

/// The options of each command.
const _options = {
  'check': {'--suggest-issues', '--issues', '--fail', '--samples'},
  'config': {'--json'},
  'contracts': <String>{},
  'dev': {'--expose'},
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
