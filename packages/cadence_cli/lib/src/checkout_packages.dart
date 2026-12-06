part of 'create_command.dart';

/// Gives the path of each package in `packages/` of the cadence checkout in [folder], by the name of the package.
///
/// If the folder has no `packages/cadence/pubspec.yaml`, gives a `Fail` with `NotFound` at `/cadence-path`. The
/// paths are absolute, with `/`. This function does not throw.
Checked<Map<String, String>> checkoutPackages(String folder) {
  final at = IssuePath.root / 'cadence-path';
  try {
    final packages = Directory('${Directory(folder).absolute.path}${Platform.pathSeparator}packages');
    if (!File('${packages.path}/cadence/pubspec.yaml').existsSync()) return _notCheckout(at, folder);
    return Pass(_packagesIn(packages));
  } on Object catch (error) {
    return Fail(
      Issues.of(
        Issue(const Unavailable(), at: at, hint: Because('The packages of the checkout cannot be read ($error).')),
      ),
    );
  }
}

/// Gives a `Fail` with `NotFound` at [at]: the [folder] is not a checkout of cadence.
Checked<Map<String, String>> _notCheckout(IssuePath at, String folder) => Fail(
  Issues.of(
    Issue(
      const NotFound('checkout'),
      at: at,
      hint: Because('The folder $folder is not a checkout of cadence. It has no packages/cadence/pubspec.yaml.'),
    ),
  ),
);

/// Gives the absolute path of each package in the folder [packages], with `/`, by the name of the package.
Map<String, String> _packagesIn(Directory packages) => {
  for (final entry in packages.listSync()..sort((a, b) => a.path.compareTo(b.path)))
    ?_packageName(entry): entry.absolute.path.replaceAll(r'\', '/'),
};

/// Gives the name in the `pubspec.yaml` of the folder [entry], or `null` if the entry is not a package.
String? _packageName(FileSystemEntity entry) {
  if (entry is! Directory) return null;
  final pubspec = File('${entry.path}/pubspec.yaml');
  if (!pubspec.existsSync()) return null;
  return RegExp(r'^name:\s*(\S+)', multiLine: true).firstMatch(pubspec.readAsStringSync())?[1];
}

/// Gives the packages of [paths] that the project of the [files] needs, with their paths.
///
/// The project needs these packages:
///
/// - each package that a `pubspec.yaml` of the [files] names in `dependencies` or `dev_dependencies`;
/// - `cadence_lints`, if `analysis_options.yaml` names it;
/// - each package of [addablePackages];
/// - each package that the `dependencies` of a needed package name. The function reads them from the
///   `pubspec.yaml` at the path of the package.
///
/// Thus the project gets no
/// override for a package that it does not use. An override takes part in the resolution, so an unused package
/// could make `pub get` fail. If a `pubspec.yaml` of a path cannot be read, the function keeps the package and does
/// not follow its dependencies. This function does not throw.
Map<String, String> neededPackages(Map<String, String> files, Map<String, String> paths) {
  final needed = _withDependencies(paths, _directNeeds(paths, files));
  return {
    for (final MapEntry(:key, :value) in paths.entries)
      if (needed.contains(key)) key: value,
  };
}

/// Gives the packages of [paths] that the [files] name, and each package of [addablePackages].
Set<String> _directNeeds(Map<String, String> paths, Map<String, String> files) => {
  ...addablePackages.where(paths.containsKey),
  for (final MapEntry(key: path, value: text) in files.entries) ...[
    if (path.endsWith('pubspec.yaml')) ..._named(text, paths.keys.toSet(), const {'dependencies', 'dev_dependencies'}),
    if (path.endsWith('analysis_options.yaml') && text.contains('cadence_lints') && paths.containsKey('cadence_lints'))
      'cadence_lints',
  ],
};

/// Gives the [direct] packages, and each package that the `dependencies` of a needed package name.
Set<String> _withDependencies(Map<String, String> paths, Set<String> direct) {
  final needed = {...direct};
  final queue = [...needed];
  while (queue.isNotEmpty) {
    final text = _pubspecAt(paths[queue.removeLast()]);
    if (text == null) continue;
    for (final dependency in _named(text, paths.keys.toSet(), const {'dependencies'})) {
      if (needed.add(dependency)) queue.add(dependency);
    }
  }
  return needed;
}

/// Gives the text of the `pubspec.yaml` in the folder [path], or `null` if it cannot be read.
String? _pubspecAt(String? path) {
  if (path == null) return null;
  try {
    return File('$path/pubspec.yaml').readAsStringSync();
  } on Object {
    return null;
  }
}

/// The packages that a command of `cadence add` tells you to add, for example `cadence_webhooks` for a webhook.
///
/// A project of a checkout gets an override for each of them. Thus `dart pub add` finds the package of the checkout.
const addablePackages = {'cadence_webhooks'};

/// Gives each package of [known] that a section of [sections] of the [pubspec] names.
Set<String> _named(String pubspec, Set<String> known, Set<String> sections) {
  final names = <String>{};
  String? section;
  for (final line in pubspec.split('\n')) {
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    if (!line.startsWith(' ')) {
      final colon = line.indexOf(':');
      section = (colon < 0 ? line : line.substring(0, colon)).trim();
      continue;
    }
    if (!sections.contains(section)) continue;
    final match = RegExp(r'^  ([a-z_][a-z0-9_]*):').firstMatch(line);
    if (match != null && known.contains(match[1])) names.add(match[1]!);
  }
  return names;
}
