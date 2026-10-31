import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// The folder of the pub cache of the tests, from the folder of `cadence_cli`.
const kTestPubCache = '.dart_tool/test_pub_cache';

/// The resolution of the workspace. The tests run in the folder of `cadence_cli`.
final _workspaceConfig = File('../../.dart_tool/package_config.json');

Future<String>? _cache;

/// Gives the folder of a small pub cache for the projects that the tests make.
///
/// `dart pub get --offline` looks for each package in each folder of the pub cache. With a large cache, one project
/// takes 17 s or more. Thus the tests use a cache with only the hosted packages of the resolution of the workspace.
/// The function copies them from the usual pub cache, so it does not use the network.
///
/// The name of the folder comes from the resolution. If the resolution changes, the function removes the old cache
/// and makes a new one. A lock file makes sure that only one test file makes it.
Future<String> testPubCache() => _cache ??= _make();

Future<String> _make() async {
  final text = _workspaceConfig.readAsStringSync();
  final root = Directory(kTestPubCache).absolute..createSync(recursive: true);
  final cache = Directory('${root.path}/${_fnv(_hostedPackages(text).join('\n'))}');
  final ready = File('${cache.path}/ready');
  final lock = File('${root.path}/lock');
  final until = DateTime.now().add(const Duration(minutes: 5));
  while (!ready.existsSync()) {
    if (!_take(lock)) {
      // An other test file makes the cache. If its lock is old, the file stopped before the end.
      if (_age(lock) > const Duration(minutes: 5)) _delete(lock);
      if (DateTime.now().isAfter(until)) throw StateError('No test pub cache after 5 minutes: ${lock.path} is there.');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      continue;
    }
    try {
      for (final old in root.listSync().whereType<Directory>()) {
        _deleteFolder(old);
      }
      _copyPackages(text, cache);
      ready.writeAsStringSync('${DateTime.now().toUtc()}\n');
    } finally {
      _delete(lock);
    }
  }
  return cache.path;
}

/// Copies each hosted package of the resolution [config], with its hash, to the [cache].
void _copyPackages(String config, Directory cache) {
  final packages = (jsonDecode(config) as Map<String, Object?>)['packages'] as List<Object?>? ?? const [];
  for (final package in packages.whereType<Map<String, Object?>>()) {
    final rootUri = package['rootUri'];
    if (rootUri is! String) continue;
    final root = Uri.parse(rootUri);
    final segments = root.pathSegments.where((part) => part.isNotEmpty).toList();
    final at = segments.indexOf('hosted');
    if (!root.isScheme('file') || at < 0 || at + 2 >= segments.length) continue;
    final [host, name, ...] = segments.sublist(at + 1);
    _copyFolder(Directory.fromUri(root), Directory('${cache.path}/hosted/$host/$name'));
    final hash = File.fromUri(root.resolve('../../../hosted-hashes/$host/$name.sha256'));
    if (hash.existsSync()) {
      hash.copySync((File('${cache.path}/hosted-hashes/$host/$name.sha256')..parent.createSync(recursive: true)).path);
    }
  }
}

void _copyFolder(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entity in from.listSync(followLinks: false)) {
    final name = entity.uri.pathSegments.where((part) => part.isNotEmpty).lastOrNull ?? '';
    switch (entity) {
      case Directory():
        _copyFolder(entity, Directory('${to.path}/$name'));
      case File():
        entity.copySync('${to.path}/$name');
      case _:
    }
  }
}

/// Makes the [lock] file. Gives `false` if it is there already.
bool _take(File lock) {
  try {
    lock.createSync(exclusive: true);
    return true;
  } on FileSystemException {
    return false;
  }
}

Duration _age(File file) {
  try {
    return DateTime.now().difference(file.lastModifiedSync());
  } on FileSystemException {
    return .zero;
  }
}

/// Removes an old cache. If a process still uses a file of it, the folder stays until the next new cache.
void _deleteFolder(Directory folder) {
  try {
    folder.deleteSync(recursive: true);
  } on FileSystemException {
    // A process uses a file in the folder.
  }
}

/// Gives the root of each hosted package of the resolution [config], in order. The time of the resolution is not
/// in the list, so a new `pub get` with the same packages gives the same list.
List<String> _hostedPackages(String config) => [
  for (final package in (jsonDecode(config) as Map<String, Object?>)['packages'] as List<Object?>? ?? const [])
    if (package case {'rootUri': final String root} when root.contains('/hosted/')) root,
]..sort();

void _delete(File file) {
  try {
    file.deleteSync();
  } on FileSystemException {
    // The file is not there.
  }
}

/// Gives the 32-bit FNV-1a hash of the [text], as 8 hexadecimal digits.
String _fnv(String text) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(text)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// Runs `dart` with the [arguments] in the [directory], with the pub cache of the tests.
///
/// Give it as the `step` of `create`, and use it for each `dart` command in a project that a test made.
Future<Checked<(int, String)>> projectStep(List<String> arguments, String directory) async {
  final cache = await testPubCache();
  try {
    final result = await Process.run(
      'dart',
      arguments,
      workingDirectory: directory,
      environment: {'PUB_CACHE': cache},
      runInShell: Platform.isWindows,
    );
    return Pass((result.exitCode, '${result.stdout}${result.stderr}'));
  } on Object catch (error) {
    return Fail(Issues.of(Issue(const Unavailable(), hint: Because('$error'))));
  }
}
