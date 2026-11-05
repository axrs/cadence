/// The command `cadence messages init`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// The path of the translation file that `cadence messages init` writes, from the folder of the service.
const messagesFilePath = 'lib/i18n/cadence_en.i18n.json';

/// Gives the source of the runner of `cadence messages init` for the [config].
///
/// The runner builds the app as [runnerSource] tells. The result has `issues`, and `kinds`: the status of each
/// domain kind that a route declares, by its code.
String messagesRunnerSource(CadenceConfig config) => runnerSource(
  config,
  body: r'''
Map<String, Object?> _run(App<Object?, Object?> app) => {
  'issues': const <Object?>[],
  'kinds': {
    for (final route in app.routes)
      for (final info in route.endpoint.issues)
        if (!info.code.startsWith('cadence.')) info.code: info.status,
  },
};
''',
);

/// Writes the English messages of the problems to a translation file of Slang, and gives the exit code.
///
/// The file has an entry for each key of `englishMessageTemplates`. It also has an entry for each domain kind that a
/// route of the app declares: the English title of its status, in a map by the parts of its code. For example,
/// `shop.sku_taken` is the entry `sku_taken` in the map `shop`. The default [path] is [messagesFilePath].
///
/// If the file exists and [force] is `false`, the command does not write it. The exit code is:
///
/// - [exitOk] if the command wrote the file.
/// - [exitProblem] if the file exists, the build has issues, the runner gives no result, a code of a domain kind
///   is the same as a key of cadence, or the file cannot be written.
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
  final file = File.fromUri(directory.uri.resolve(path ?? messagesFilePath));
  if (!force && file.existsSync()) {
    err.writeln('The file ${path ?? messagesFilePath} exists. Give --force to write it again.');
    return exitProblem;
  }
  final (result, code) = await runRunner(
    'messages',
    messagesRunnerSource(config),
    config,
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  final issues = objectsOf(result['issues']);
  if (issues.isNotEmpty) {
    err.writeln('App.build found ${issues.length} issue(s), so there is no file:');
    writeIssues(err, issues);
    return exitProblem;
  }
  final entries = <String, Object>{...englishMessageTemplates};
  final problems = <String>[];
  final kinds = switch (result['kinds']) {
    final Map<String, Object?> kinds => kinds,
    _ => const <String, Object?>{},
  };
  for (final MapEntry(key: kindCode, :value) in kinds.entries) {
    final status = value is int ? value : 500;
    final title = englishMessageTemplates[MessageKey.title(status).key]! as String;
    if (!_put(entries, kindCode.split('.'), title)) {
      problems.add('The code $kindCode is the same as a key of cadence or of another kind.');
    }
  }
  if (problems.isNotEmpty) {
    problems.forEach(err.writeln);
    return exitProblem;
  }
  try {
    await file.parent.create(recursive: true);
    await file.writeAsString('${const JsonEncoder.withIndent('  ').convert(entries)}\n');
  } on FileSystemException catch (error) {
    err.writeln('The file ${path ?? messagesFilePath} cannot be written: ${error.message}.');
    return exitProblem;
  }
  out
    ..writeln(
      'Wrote ${path ?? messagesFilePath}: ${englishMessageTemplates.length} keys of cadence and ${kinds.length} domain kind(s).',
    )
    ..writeln('Change the text, and add a file for each other locale, for example cadence_de.i18n.json.')
    ..writeln('Slang reads the file with namespaces: true and string_interpolation: braces in slang.yaml.');
  return exitOk;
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
