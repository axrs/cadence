/// The command `cadence upgrade` and its codemods.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'check_command.dart';
import 'create_command.dart';
import 'exit_codes.dart';
import 'lints.dart';
import 'suggest_issues.dart';

/// A change to the source code that an upgrade of a cadence package needs, for example for a renamed API.
abstract interface class Codemod {
  /// The name of the codemod, for example `rename_reply_reject`.
  String get name;

  /// The package that changed its API, for example `cadence`.
  String get package;

  /// The first version of [package] that needs the change.
  String get version;

  /// Gives the changed text of the Dart [source], or `null` if the source does not change.
  String? apply(String source);
}

/// A [Codemod] that changes each identifier [from] to [to].
///
/// The codemod changes only a full identifier, not a part of a longer name. It also changes the identifier in a
/// comment or a string.
final class RenameIdentifier implements Codemod {
  /// Makes the codemod [name] for the rename of [from] to [to] in [version] of [package].
  const RenameIdentifier({
    required this.name,
    required this.package,
    required this.version,
    required this.from,
    required this.to,
  });

  @override
  final String name;

  @override
  final String package;

  @override
  final String version;

  /// The old identifier.
  final String from;

  /// The new identifier.
  final String to;

  @override
  String? apply(String source) {
    final changed = source.replaceAll(RegExp('(?<![A-Za-z0-9_\$])${RegExp.escape(from)}(?![A-Za-z0-9_\$])'), to);
    return changed == source ? null : changed;
  }
}

/// The codemods of the cadence packages. There are none.
///
/// Before 1.0.0, a renamed or removed API has a line in the `CHANGELOG.md` of its package, and no codemod. For
/// example, `Field.call` became `Field.value`. From 1.0.0, each breaking rename adds its codemod here.
const List<Codemod> codemods = [];

/// Compares two versions of semver, for example `0.1.9` and `0.1.10-dev.2`.
///
/// Gives a negative number if [a] is before [b], `0` if they are equal, and a positive number if [a] is after
/// [b]. A pre-release is before its release. A part that is not a number compares as text.
int compareVersions(String a, String b) {
  final (left, right) = (a.split('+').first, b.split('+').first);
  final core = _compareCore(left.split('-').first.split('.'), right.split('-').first.split('.'));
  return core != 0 ? core : _comparePreRelease(_preReleaseOf(left), _preReleaseOf(right));
}

/// Gives the pre-release of the [version] with no build part, for example `dev.2`, or `null` for a release.
String? _preReleaseOf(String version) => version.contains('-') ? version.split('-').skip(1).join('-') : null;

/// Compares two parts of a version: as numbers if both are numbers, else as text.
int _comparePart(String x, String y) {
  final (left, right) = (int.tryParse(x), int.tryParse(y));
  return left != null && right != null ? left.compareTo(right) : x.compareTo(y);
}

/// Compares the major, the minor and the patch of two versions. A part that is not there is `0`.
int _compareCore(List<String> left, List<String> right) {
  for (var i = 0; i < 3; i++) {
    final compared = _comparePart(left.elementAtOrNull(i) ?? '0', right.elementAtOrNull(i) ?? '0');
    if (compared != 0) return compared;
  }
  return 0;
}

/// Compares two pre-releases, part by part. A release (`null`) is after its pre-release, and more parts are after.
int _comparePreRelease(String? a, String? b) {
  if (a == null || b == null) return a == b ? 0 : (a == null ? 1 : -1);
  final (partsA, partsB) = (a.split('.'), b.split('.'));
  for (var i = 0; i < partsA.length && i < partsB.length; i++) {
    // The loop keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final compared = _comparePart(partsA[i], partsB[i]);
    if (compared != 0) return compared;
  }
  return partsA.length.compareTo(partsB.length);
}

/// Gives the codemods of [all] that an upgrade from the versions [before] to the versions [after] needs.
///
/// A codemod applies if its package is in both maps. Its version must be after the version in [before], and not
/// after the version in [after]. The maps have the versions by the name of the package.
List<Codemod> codemodsFor(List<Codemod> all, Map<String, String> before, Map<String, String> after) => [
  for (final codemod in all)
    if ((before[codemod.package], after[codemod.package]) case (
      final old?,
      final now?,
    ) when compareVersions(old, codemod.version) < 0 && compareVersions(now, codemod.version) >= 0)
      codemod,
];

/// Runs the [codemods] on each Dart file in [folders], and writes each changed file.
///
/// The codemods run in their sequence, and each one reads the text of the one before. Gives the changed files, each
/// with the names of the codemods that changed it. A folder that does not exist has no files. This function does
/// not throw. If a file cannot be read or written, the result is a `Fail` with `Unexpected`.
Checked<Map<String, List<String>>> runCodemods(List<Codemod> codemods, List<String> folders) => Checked.guard(
  () => <String, List<String>>{
    if (codemods.isNotEmpty)
      for (final file in _dartFiles(folders))
        if (_applyCodemods(codemods, file) case final names when names.isNotEmpty) file.path: names,
  },
);

/// Gives the Dart files of each folder of [folders] that exists, sorted by path in each folder.
List<File> _dartFiles(List<String> folders) => [
  for (final directory in folders.map(Directory.new))
    if (directory.existsSync())
      ...(directory.listSync(recursive: true).whereType<File>().where((file) => file.path.endsWith('.dart')).toList()
        ..sort((a, b) => a.path.compareTo(b.path))),
];

/// Runs the [codemods] on the [file] in their sequence, and writes the file if it changed.
///
/// Gives the names of the codemods that changed the file.
List<String> _applyCodemods(List<Codemod> codemods, File file) {
  var text = file.readAsStringSync();
  final names = <String>[];
  for (final codemod in codemods) {
    if (codemod.apply(text) case final next?) {
      text = next;
      names.add(codemod.name);
    }
  }
  if (names.isNotEmpty) file.writeAsStringSync(text);
  return names;
}

/// Gives the version of each cadence package (`cadence` or `cadence_…`) in the `pubspec.lock` of [directory], or
/// of a folder above it in a workspace. Gives an empty map if there is no lock file. This function does not throw.
Map<String, String> lockedVersions(Directory directory) {
  for (
    Directory? folder = directory.absolute;
    folder != null;
    folder = folder.parent.path == folder.path ? null : folder.parent
  ) {
    final file = File(p.join(folder.path, 'pubspec.lock'));
    if (!file.existsSync()) continue;
    try {
      final packages = (loadYaml(file.readAsStringSync()) as YamlMap)['packages'] as YamlMap;
      return {
        for (final MapEntry(:key, :value) in packages.entries)
          if (key case final String name when name == 'cadence' || name.startsWith('cadence_'))
            if (value case {'version': final String version}) name: version,
      };
    } on Object {
      return const {};
    }
  }
  return const {};
}

/// Runs `cadence upgrade` for the [config] of the service in [directory], and gives the exit code.
///
/// The command does these steps:
///
/// 1. It runs `dart pub upgrade` for each cadence package in the lock file, with [step]. If [offline] is `true`,
///    the command adds `--offline`.
/// 2. It writes each package that changed its version.
/// 3. It runs the [codemods] that the new versions need (see [codemodsFor]). It runs them on the code of the app
///    (see `lintFolders`), and on the `test` and `bin` folders of the service. It writes each changed file.
/// 4. It runs `cadence check`, and gives its exit code.
///
/// If `pub upgrade` does not start or fails, gives [exitProblem] and does not run the codemods. This method does
/// not throw.
Future<int> upgrade(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  CreateStep step = dartStep,
  List<Codemod> codemods = codemods,
  bool offline = false,
  LintRunner lints = runLints,
  IssueFinder finder = findIssues,
}) async {
  final before = lockedVersions(directory);
  if (before.isEmpty) {
    err.writeln('cadence upgrade: there is no pubspec.lock with a cadence package. Run dart pub get first.');
    return exitProblem;
  }
  final arguments = ['pub', 'upgrade', if (offline) '--offline', ...before.keys.toList()..sort()];
  if (!_pubUpgraded(err, await step(directory.path, arguments))) return exitProblem;
  // The second read gives the versions after the upgrade.
  // ignore: avoid-duplicate-initializers
  final after = lockedVersions(directory);
  _writeUpgraded(out, before, after);
  final needed = codemodsFor(codemods, before, after);
  if (needed.isNotEmpty && !_codemodsRan(needed, directory, out: out, err: err)) return exitProblem;
  return check(config, directory: directory, runner: runner, out: out, err: err, lints: lints, finder: finder);
}

/// Gives `true` if `dart pub upgrade` gave the [result] `0`. Else, writes the problem to [err].
bool _pubUpgraded(StringSink err, Checked<(int, String)> result) {
  switch (result) {
    case Fail(:final issues):
      final hint = issues.first.hint;
      err.writeln(
        'cadence upgrade: dart pub upgrade did not start: ${hint is Because ? hint.reason : issues.first.code}',
      );
      return false;
    case Pass(value: (final code, final output)) when code != 0:
      err
        ..writeln('cadence upgrade: dart pub upgrade gave $code.')
        ..writeln(output.trim());
      return false;
    case Pass():
      return true;
  }
}

/// Writes each package of [after] with a version that is not the version in [before].
void _writeUpgraded(StringSink out, Map<String, String> before, Map<String, String> after) {
  final upgraded = [
    for (final name in after.keys.toList()..sort())
      if (before[name] case final old? when old != after[name]) '  $name $old -> ${after[name] ?? 'removed'}',
  ];
  out
    ..writeln(upgraded.isEmpty ? 'The cadence packages are current.' : 'Upgraded ${upgraded.length} package(s):')
    ..writeAll(upgraded.map((line) => '$line\n'));
}

/// Runs the [needed] codemods on the code of the service in [directory], and writes each changed file.
///
/// Gives `false` after a message to [err] if the codemods did not finish.
bool _codemodsRan(
  List<Codemod> needed,
  Directory directory, {
  required StringSink out,
  required StringSink err,
}) {
  final root = p.absolute(directory.path);
  final folders = [
    ...lintFolders(directory),
    for (final name in ['test', 'bin']) p.join(root, name),
  ];
  switch (runCodemods(needed, folders)) {
    case Fail(:final issues):
      err.writeln('cadence upgrade: the codemods did not finish: ${issues.first.code}.');
      return false;
    case Pass(value: final changed):
      out.writeln('Codemods changed ${changed.length} file(s):');
      for (final MapEntry(key: path, value: names) in changed.entries) {
        out.writeln('  ${p.relative(path, from: root)}: ${names.join(', ')}');
      }
      return true;
  }
}
