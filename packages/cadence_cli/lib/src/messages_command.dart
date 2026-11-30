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

/// The plural forms of Slang. A map with only these keys is one entry.
const _pluralForms = {'zero', 'one', 'two', 'few', 'many', 'other'};

/// Lists the messages that fall back, and gives the exit code.
///
/// The command reads each file `cadence_<locale>.i18n.json` in [folder]. The default folder is `lib/i18n`, and the
/// default [base] locale is `en`. It writes:
///
/// - The keys of cadence and the domain kinds of the app that the base file does not give. These messages do not
///   come from Slang: they use the English text of cadence, or the title of their status.
/// - For each other locale, the keys that it does not give. These messages fall back to the base locale.
/// - The keys of each file that no message uses.
///
/// The exit code is:
///
/// - [exitOk] if each message comes from Slang in each locale.
/// - [exitProblem] if a message falls back, there is no base file, or a file is not a JSON object. It is also
///   [exitProblem] if the build has issues, or the runner gives no result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> messagesCheck(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  String? folder,
  String? base,
}) async {
  final folderPath = folder ?? 'lib/i18n';
  final baseLocale = base ?? 'en';
  final files = await _localeFiles(directory, folderPath, err);
  if (files == null) return exitProblem;
  final baseKeys = files[baseLocale];
  if (baseKeys == null) {
    err.writeln('There is no file $folderPath/cadence_$baseLocale.i18n.json. Run cadence messages init.');
    return exitProblem;
  }
  final (kinds, code) = await _kinds(config, directory, runner, err: err, outcome: 'there is no check');
  if (kinds == null) return code;
  final used = {...englishMessageTemplates.keys, ...kinds.keys};
  final fallsBack = _writeFallBacks(out, files, (locale: baseLocale, keys: baseKeys), used: used);
  _writeUnused(out, files, used);
  return fallsBack ? exitProblem : exitOk;
}

/// The base locale and the keys of its file.
typedef _Base = ({String locale, Set<String> keys});

/// Gives the keys of each file `cadence_<locale>.i18n.json` in the [folderPath] of the [directory], by locale.
///
/// If a file is not a JSON object, writes why to [err] and gives `null`.
Future<Map<String, Set<String>>?> _localeFiles(Directory directory, String folderPath, StringSink err) async {
  final source = Directory(p.join(directory.path, folderPath));
  final names = source.existsSync()
      ? [
          for (final entity in source.listSync())
            if (entity is File) p.basename(entity.path),
        ]
      : <String>[];
  final files = <String, Set<String>>{};
  for (final name in names..sort()) {
    final locale = RegExp(r'^cadence_(.+)\.i18n\.json$').firstMatch(name)?[1];
    if (locale == null) continue;
    final keys = await _readKeys(File(p.join(source.path, name)), '$folderPath/$name', err);
    if (keys == null) return null;
    files[locale] = keys;
  }
  return files;
}

/// Gives the keys of the JSON object in the [file]. If it is not a JSON object, writes why to [err] and gives `null`.
Future<Set<String>?> _readKeys(File file, String shown, StringSink err) async {
  try {
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is Map<String, Object?>) return _keysOf(decoded, '');
    err.writeln('The file $shown is not a JSON object.');
  } on FormatException catch (error) {
    err.writeln('The file $shown is not JSON: ${error.message}.');
  } on FileSystemException catch (error) {
    err.writeln('The file $shown cannot be read: ${error.message}.');
  }
  return null;
}

/// Writes the [used] messages that each locale of the [files] does not have. Gives whether a message falls back.
bool _writeFallBacks(StringSink out, Map<String, Set<String>> files, _Base base, {required Set<String> used}) {
  var fallsBack = _baseMissing(out, base, used);
  for (final MapEntry(key: locale, value: keys) in files.entries) {
    if (locale == base.locale) continue;
    final falling = [
      for (final key in base.keys)
        if (used.contains(key) && !keys.contains(key)) key,
    ]..sort();
    if (falling.isEmpty) {
      out.writeln('$locale: each message of ${base.locale} has an entry.');
      continue;
    }
    fallsBack = true;
    _writeKeys(out, '$locale: ${falling.length} message(s) fall back to ${base.locale}:', falling);
  }
  return fallsBack;
}

/// Writes the [used] messages that the [base] locale does not have, and gives whether there are such messages.
bool _baseMissing(StringSink out, _Base base, Set<String> used) {
  final missing = [
    for (final key in used)
      if (!base.keys.contains(key)) key,
  ]..sort();
  if (missing.isEmpty) {
    out.writeln('${base.locale}: each of the ${used.length} messages has an entry.');
    return false;
  }
  _writeKeys(
    out,
    '${base.locale}: ${missing.length} message(s) have no entry, so they use the text of cadence or the title of '
    'their status:',
    missing,
  );
  return true;
}

/// Writes the keys of each locale of the [files] that no message of the [used] messages uses.
void _writeUnused(StringSink out, Map<String, Set<String>> files, Set<String> used) {
  for (final MapEntry(key: locale, value: keys) in files.entries) {
    final unused = [
      for (final key in keys)
        if (!used.contains(key)) key,
    ]..sort();
    if (unused.isNotEmpty) _writeKeys(out, '$locale: ${unused.length} key(s) that no message uses:', unused);
  }
}

/// Writes the [title], and then each of the [keys] on one line.
void _writeKeys(StringSink out, String title, List<String> keys) {
  out.writeln(title);
  for (final key in keys) {
    out.writeln('  - $key');
  }
}

/// Gives the path of each entry of [map], with the parts that the dots join. A map of plural forms is one entry.
Set<String> _keysOf(Map<String, Object?> map, String prefix) => {
  for (final MapEntry(:key, :value) in map.entries)
    ...switch (value) {
      final Map<String, Object?> child when child.isNotEmpty && child.keys.every(_pluralForms.contains) => {
        '$prefix${_name(key)}',
      },
      final Map<String, Object?> child => _keysOf(child, '$prefix${_name(key)}.'),
      _ => {'$prefix${_name(key)}'},
    },
};

/// Gives the [key] without the modifiers of Slang, for example `apple` for `apple(param=count)`.
String _name(String key) => switch (key.indexOf('(')) {
  -1 => key,
  final index => key.substring(0, index),
};
