/// The command `cadence config`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'routes_command.dart';
import 'runner_result.dart';

/// Gives the source of the runner of `cadence config` for the [reference] to a `ConfigContract`.
///
/// The reference can name a value, a getter or a function with no arguments, for example
/// `package:shop_service/shop_config.dart#ShopConfig.contract`. The runner does not build the app. The result has
/// `name` and `variables`. Each variable has `name`, `type`, `required`, `secret`, `rules` and, if it has one,
/// `default` and `description`. If the reference is not a `ConfigContract`, the result has the text `error`.
String configRunnerSource(FunctionRef reference) => _configRunnerSourceText
    .replaceAll('{{library}}', '${reference.library}')
    .replaceAll('{{name}}', reference.name)
    .replaceAll('{{reference}}', '$reference');

/// Runs `cadence config` for the [config] of the service in [directory], and gives the exit code.
///
/// The command reads the `ConfigContract` that `config` in `cadence.yaml` names. Then it writes each variable of the
/// contract to [out]. A variable has its name, its type and its default. It also tells if it is required and if it
/// is secret, and it has its other rules. A
/// secret variable shows no default. If [json] is `true`, writes the variables as JSON.
///
/// The exit code is:
///
/// - [exitOk] if the command wrote the variables.
/// - [exitProblem] if the runner gives no result.
/// - [exitConfig] if `cadence.yaml` has no `config`, or it does not name a `ConfigContract`.
///
/// This method does not throw.
Future<int> configVariables(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  bool json = false,
}) async {
  final reference = config.config;
  if (reference == null) {
    err.writeln(
      'cadence config: ${CadenceConfig.fileName} has no config. Add the ConfigContract of the app, for example '
      'config: package:my_service/config.dart#AppConfig.contract.',
    );
    return exitConfig;
  }
  final (result, code) = await _readConfig(runner, directory, reference, err: err);
  if (result == null) return code;
  final variables = objectsOf(result['variables']);
  if (json) {
    out.writeln(const JsonEncoder.withIndent('  ').convert(variables));
    return exitOk;
  }
  out
    ..writeln('${result['name'] ?? 'The app'}: ${variables.length} variable(s).')
    ..writeln(textTable(['NAME', 'TYPE', 'REQUIRED', 'DEFAULT', 'SECRET', 'RULES'], [...variables.map(_row)]));
  return exitOk;
}

/// Runs the runner of `cadence config` for the [reference] in the [directory].
///
/// Gives the result of the runner. If the runner fails, writes why to [err], and gives `null` and the exit code.
Future<(Map<String, Object?>?, int)> _readConfig(
  AppRunner runner,
  Directory directory,
  FunctionRef reference, {
  required StringSink err,
}) async {
  switch (await runner.run('config', configRunnerSource(reference), directory)) {
    case Fail(:final issues):
      err.writeln('cadence config could not read $reference.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return (null, exitProblem);
    case Pass(value: {'error': final String error}):
      err
        ..writeln('cadence config could not read $reference.')
        ..writeln(error);
      return (null, exitConfig);
    case Pass(:final value):
      return (value, exitOk);
  }
}

/// Gives the cells of the row of the [variable] in the table.
List<String> _row(Map<String, Object?> variable) => [
  '${variable['name'] ?? ''}',
  '${variable['type'] ?? ''}',
  variable['required'] == true ? 'yes' : 'no',
  if (variable['secret'] == true || !variable.containsKey('default')) '' else _text(variable['default']),
  variable['secret'] == true ? 'yes' : 'no',
  [
    for (final MapEntry(:key, :value) in ((variable['rules'] as Map<String, Object?>?) ?? const {}).entries)
      '$key ${_text(value)}',
  ].join(', '),
];

/// The text of [configRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _configRunnerSourceText = '''
// The `cadence` command wrote this file. Do not change it. The command writes it again for each run.
import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import '{{library}}' as config_library;

Future<void> main(List<String> arguments) async {
  Map<String, Object?> result;
  try {
    final Object? found = config_library.{{name}};
    final Object? contract = found is Function ? Function.apply(found, const []) : found;
    result = contract is ConfigContract<Object?>
        ? _describe(contract)
        : {'error': '{{reference}} is \${contract.runtimeType}, not a ConfigContract'};
  } on Object catch (error) {
    result = {'error': '\$error'};
  }
  await File(arguments.single).writeAsString(jsonEncode(result));
  exit(0);
}

const _shown = {'default', 'sensitive', 'nullable'};

Map<String, Object?> _describe(ConfigContract<Object?> contract) {
  final description = contract.describe();
  final required = {...?(description.constraints['required'] as List<Object?>?)};
  return {
    'name': contract.name,
    'variables': [
      for (final MapEntry(key: name, value: field) in description.children.entries)
        {
          'name': name,
          'type': field.type,
          'required': required.contains(name),
          'secret': field.constraints['sensitive'] == true,
          if (field.constraints.containsKey('default')) 'default': _plain(field.constraints['default']),
          if (field.description case final String text) 'description': text,
          'rules': {
            for (final MapEntry(:key, :value) in field.constraints.entries)
              if (!_shown.contains(key)) key: _plain(value),
          },
        },
    ],
  };
}

Object? _plain(Object? value) => switch (value) {
  null || num() || bool() || String() => value,
  final List<Object?> list => [for (final item in list) _plain(item)],
  final Enum item => item.name,
  _ => '\$value',
};
''';

/// Gives the [value] as a short text: a list with commas, and a text with no quotes.
String _text(Object? value) => switch (value) {
  final List<Object?> list => list.map(_text).join('|'),
  _ => '${value ?? 'null'}',
};
