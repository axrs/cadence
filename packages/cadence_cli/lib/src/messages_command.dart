/// The command `cadence messages init`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

part 'messages_check.dart';

/// The path of the translation file that `cadence messages init` writes, from the folder of the service.
const messagesFilePath = 'lib/i18n/cadence_en.i18n.json';

/// Gives the source of the runner of `cadence messages init` for the [config].
///
/// The runner builds the app as [runnerSource] tells. The result has `issues`, and `kinds`: `App.domainKinds`, the
/// status of each domain kind that a route documents, by its code. A kind of a `ResponseSpec.problem` counts.
String messagesRunnerSource(CadenceConfig config) => runnerSource(
  config,
  body: r'''
Map<String, Object?> _run(App<Object?, Object?> app) => {
  'issues': const <Object?>[],
  'kinds': app.domainKinds,
};
''',
);

/// Writes the English messages of the problems to a translation file of Slang, and gives the exit code.
///
/// The file has an entry for each key of `englishMessageTemplates`. It also has an entry for each domain kind that a
/// route of the app declares. The entry is the English title of its status, in a map by the parts of its code. For
/// example, `shop.sku_taken` is the entry `sku_taken` in the map `shop`. The default [path] is [messagesFilePath].
///
/// If the file exists and [force] is `false`, the command does not write it. The exit code is:
///
/// - [exitOk] if the command wrote the file.
/// - [exitProblem] if one of these occurs:
///   - the file exists;
///   - the build has issues, or the runner gives no result;
///   - a code of a domain kind is the same as a key of cadence;
///   - the file cannot be written.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> messagesInit(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  String? path,
  bool force = false,
}) async {
  // Join the paths as file paths, not as URIs. A URI reads `C:\` as a scheme, and cuts a path at `#` or `?`.
  final file = File(p.join(directory.path, path ?? messagesFilePath));
  if (!force && file.existsSync()) {
    err.writeln('The file ${path ?? messagesFilePath} exists. Give --force to write it again.');
    return exitProblem;
  }
  final (kinds, code) = await _kinds(config, directory, runner, err: err, outcome: 'there is no file');
  if (kinds == null) return code;
  final entries = <String, Object>{...englishMessageTemplates};
  final problems = _putKinds(entries, kinds);
  if (problems.isNotEmpty) {
    problems.forEach(err.writeln);
    return exitProblem;
  }
  final shown = path ?? messagesFilePath;
  if (!await _writeEntries(file, entries, shown: shown, err: err)) return exitProblem;
  _writeInitDone(out, shown, kinds.length);
  return exitOk;
}

/// Writes that `cadence messages init` wrote the file [shown] with the keys of cadence and of the [kinds].
void _writeInitDone(StringSink out, String shown, int kinds) => out
  ..writeln('Wrote $shown: ${englishMessageTemplates.length} keys of cadence and $kinds domain kind(s).')
  ..writeln('Change the text, and add a file for each other locale, for example cadence_de.i18n.json.')
  ..writeln('Slang reads the file with namespaces: true and string_interpolation: braces in slang.yaml.');

/// Runs the runner of `cadence messages`, and gives the status of each domain kind of the app, by its code.
///
/// If the runner fails or `App.build` finds issues, gives `null` and the exit code. The [outcome] tells what fails.
Future<(Map<String, Object?>?, int)> _kinds(
  CadenceConfig config,
  Directory directory,
  AppRunner runner, {
  required StringSink err,
  required String outcome,
}) async {
  final (result, code) = await runRunner(
    config,
    'messages',
    messagesRunnerSource(config),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return (null, code);
  if (buildFailed(err, result, outcome)) return (null, exitProblem);
  return (
    switch (result['kinds']) {
      final Map<String, Object?> kinds => kinds,
      _ => const <String, Object?>{},
    },
    exitOk,
  );
}

/// Puts the title of the status of each of the [kinds] in the [entries], and gives the problems.
List<String> _putKinds(Map<String, Object> entries, Map<String, Object?> kinds) => [
  for (final MapEntry(key: kindCode, :value) in kinds.entries) ?_putKind(entries, kindCode, value is int ? value : 500),
];

/// Puts the title of the [status] at the code [kindCode] in the [entries]. Gives the problem, or `null`.
String? _putKind(Map<String, Object> entries, String kindCode, int status) {
  final title = englishMessageTemplates[MessageKey.title(status).key]! as String;
  final parts = kindCode.split('.');
  // Slang reads a map of plural forms as one plural entry. Then `check` does not find the key of the code.
  if (parts.length > 1 && _pluralForms.contains(parts.last)) {
    return 'The code $kindCode ends with the plural form "${parts.last}", and Slang reads it as a plural. '
        'Use a different code.';
  }
  if (_put(entries, parts, title)) return null;
  return 'The code $kindCode is the same as a key of cadence or of another kind.';
}

/// Writes the [entries] as JSON to the [file], and gives whether it wrote them. The [shown] path is in the error.
Future<bool> _writeEntries(
  File file,
  Map<String, Object> entries, {
  required String shown,
  required StringSink err,
}) async {
  try {
    await file.parent.create(recursive: true);
    await file.writeAsString('${const JsonEncoder.withIndent('  ').convert(entries)}\n');
    return true;
  } on FileSystemException catch (error) {
    err.writeln('The file $shown cannot be written: ${error.message}.');
    return false;
  }
}

/// Puts [text] at the [parts] of a code in [entries], and gives `false` if a value is there.
bool _put(Map<String, Object> entries, List<String> parts, String text) {
  if (parts case [...final path, final last]) {
    var map = entries;
    for (final part in path) {
      switch (map[part]) {
        case null:
          final child = <String, Object>{};
          map[part] = child;
          map = child;
        case final Map<String, Object> child:
          map = child;
        default:
          return false;
      }
    }
    if (map.containsKey(last)) return false;
    map[last] = text;
    return true;
  }
  return false;
}
