part of 'messages_command.dart';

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
