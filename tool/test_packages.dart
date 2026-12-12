/// Runs the tests of the packages of the workspace, one package for each call.
///
/// `Taskfile.yml` calls this script. The commands are:
///
/// - `list`: writes the path of each package that has a `test` folder, one path on each line. If the
///   `dart_test.yaml` of a package has the tag `e2e`, the list has two parts of the package. `<path>#e2e` has the
///   tests with the tag, and `<path>#other` has the other tests. Thus the two parts run at the same time.
/// - `reset`: removes the results and the coverage of an earlier run.
/// - `run <path>`: runs `dart test` in the package, or in a part of it, with a timeout, and keeps the result. The exit code is the code
///   of `dart test`, or 124 if the time is over.
/// - `summary`: writes the result of each package, and puts the coverage of each package in `coverage/lcov.info`.
///   The exit code is 1 if a package failed, or has no result.
///
/// The variable `CADENCE_COVERAGE=1` makes `run` write lcov coverage. `CADENCE_TEST_TIMEOUT_MINUTES` changes the
/// timeout of one package. The default is 10 minutes: about three times the slowest package.
library;

import 'dart:async';
import 'dart:io';

/// The folders that have packages with tests. The root also has tests.
const _kFolders = ['packages', 'examples', 'documentation'];

/// The folder of the results of `run`.
const _kResults = '.dart_tool/cadence_tests';

Future<void> main(List<String> args) async {
  exitCode = switch (args) {
    ['list'] => _list(),
    ['reset'] => _reset(),
    ['run', final path] => await _run(path),
    ['summary'] => _summary(),
    _ => _usage(),
  };
}

int _usage() {
  stderr.writeln('Usage: dart run tool/test_packages.dart list | reset | run <path> | summary');
  return 64;
}

/// Gives the path of each package that has a `test` folder, from the root, in order. The root is `.`.
///
/// If the tests of a package have the tag `e2e`, the package gives two parts: `<path>#e2e` and `<path>#other`.
List<String> packages() {
  final found = ['.'];
  for (final folder in _kFolders) {
    final start = Directory(folder);
    if (!start.existsSync()) continue;
    for (final file in start.listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('/pubspec.yaml') || path.contains('/.dart_tool/') || path.contains('/build/')) continue;
      final package = path.substring(0, path.length - '/pubspec.yaml'.length);
      if (!Directory('$package/test').existsSync()) continue;
      final config = File('$package/dart_test.yaml');
      final tagged = config.existsSync() && RegExp(r'^  e2e:', multiLine: true).hasMatch(config.readAsStringSync());
      found.addAll(tagged ? ['$package#e2e', '$package#other'] : [package]);
    }
  }
  return found..sort();
}

int _list() {
  packages().forEach(stdout.writeln);
  return 0;
}

int _reset() {
  for (final path in [_kResults, 'coverage']) {
    final folder = Directory(path);
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  }
  return 0;
}

/// The name of the files of the [package]: its path with `_` for each `/` and `#`. The root is `root`.
String _name(String package) => package == '.' ? 'root' : package.replaceAll(RegExp('[/#]'), '_');

Future<int> _run(String entry) async {
  final [package, ...part] = entry.split('#');
  final tags = switch (part) {
    ['e2e'] => ['--tags', 'e2e'],
    ['other'] => ['--exclude-tags', 'e2e'],
    _ => <String>[],
  };
  if (!File('$package/pubspec.yaml').existsSync()) {
    stderr.writeln('$package has no pubspec.yaml.');
    return 66;
  }
  final coverage = Platform.environment['CADENCE_COVERAGE'] == '1';
  final minutes = int.tryParse(Platform.environment['CADENCE_TEST_TIMEOUT_MINUTES'] ?? '') ?? 10;
  final report = File('coverage/packages/${_name(entry)}.info').absolute;
  if (coverage) report.parent.createSync(recursive: true);
  // A package with a build hook, for example `sqlite3`, gets its own temporary folder. `dart test` copies the native
  // libraries of the hooks to a folder in the temporary folder. The name of that folder is the same for each package
  // of the workspace. Thus, with one temporary folder, a run that stops can delete the libraries of a run
  // that continues. The other packages keep the temporary folder of the system. Some of their tests make a project
  // in the temporary folder, and a longer path is more than the limit of a path on Windows.
  final temporary = _usesHooks(package)
      ? Directory('${Directory.systemTemp.path}/cadence_tests/${_name(entry)}')
      : null;
  if (temporary != null) {
    if (temporary.existsSync()) temporary.deleteSync(recursive: true);
    temporary.createSync(recursive: true);
  }
  final clock = Stopwatch()..start();
  // After its build hooks, `dart test` copies `native_assets.yaml` to the `.dart_tool` folder of the workspace. If
  // two packages copy the file at the same time, one copy fails. Thus, a package with a build hook holds a lock
  // until its hooks are done.
  final lock = temporary == null ? null : await _lockHooks();
  final process = await Process.start(
    Platform.resolvedExecutable,
    ['test', ...tags, if (coverage) '--coverage-path=${report.path}'],
    workingDirectory: package,
    environment: {
      if (temporary != null) ...{'TEMP': temporary.path, 'TMP': temporary.path, 'TMPDIR': temporary.path},
    },
  );
  final forwarded = _forward(process, lock);
  final code = await process.exitCode.timeout(
    Duration(minutes: minutes),
    onTimeout: () async {
      stderr.writeln('The tests of $entry did not stop in $minutes minutes. The script stopped them.');
      await _killTree(process.pid);
      return 124;
    },
  );
  final result = switch (code) {
    0 => 'passed',
    124 => 'timed out',
    _ => 'failed',
  };
  await forwarded;
  File('$_kResults/${_name(entry)}.txt')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('$result ${clock.elapsed.inSeconds}');
  return code;
}

/// The file of the lock that the packages with a build hook share.
const _kHooksLock = '.dart_tool/cadence_build_hooks.lock';

/// Waits for the lock of the build hooks, and gives the open file that holds it.
Future<RandomAccessFile> _lockHooks() async {
  final file = await File(_kHooksLock).create(recursive: true);
  final open = await file.open(mode: .append);
  return open.lock(.blockingExclusive);
}

/// Writes the output of [process] to the output of this script, and gives a future that completes at its end.
///
/// If [lock] is not null, the first line of the output that is not a line of the hooks releases it. The end of the
/// output also releases it.
Future<void> _forward(Process process, RandomAccessFile? lock) async {
  var held = lock;
  Future<void> release() async {
    final open = held;
    held = null;
    await open?.unlock();
    await open?.close();
  }

  final errors = stderr.addStream(process.stderr);
  await for (final chunk in process.stdout) {
    stdout.add(chunk);
    if (held != null && !_isHooksLine(chunk)) await release();
  }
  await release();
  await errors;
}

/// Tells if the [chunk] of the output of `dart test` only tells about the build hooks or the link hooks.
bool _isHooksLine(List<int> chunk) =>
    RegExp(r'^(Running (build|link) hooks\.\.\.\s*)+$').hasMatch(String.fromCharCodes(chunk));

/// Tells if the [package] uses a package with a build hook, directly or through a package of the workspace.
///
/// The packages with a hook are the packages of `.dart_tool/package_config.json` that have `hook/build.dart`.
bool _usesHooks(String package) {
  final config = File('.dart_tool/package_config.json');
  if (!config.existsSync()) return false;
  final entries = RegExp(r'"name":\s*"([^"]+)",\s*"rootUri":\s*"([^"]+)"').allMatches(config.readAsStringSync());
  final roots = <String, Directory>{};
  for (final match in entries) {
    final uri = Uri.parse(match[2]!);
    roots[match[1]!] = Directory.fromUri(uri.hasScheme ? uri : config.absolute.parent.uri.resolveUri(uri));
  }
  final hooks = {
    for (final MapEntry(:key, :value) in roots.entries)
      if (File('${value.path}/hook/build.dart').existsSync()) key,
  };
  bool names(Directory folder, Set<String> wanted) {
    final pubspec = File('${folder.path}/pubspec.yaml');
    if (!pubspec.existsSync()) return false;
    final text = pubspec.readAsStringSync();
    return wanted.any((name) => RegExp('^ +${RegExp.escape(name)}:', multiLine: true).hasMatch(text));
  }

  // Add each package that names a package of the set, until the set does not change.
  for (var added = true; added;) {
    added = false;
    for (final MapEntry(:key, :value) in roots.entries) {
      if (!hooks.contains(key) && names(value, hooks)) added = hooks.add(key);
    }
  }
  return names(Directory(package), hooks);
}

/// Stops the process [pid] and each process that it started.
Future<void> _killTree(int pid) async {
  if (Platform.isWindows) {
    await Process.run('taskkill', ['/PID', '$pid', '/T', '/F']);
  } else {
    await Process.run('pkill', ['-KILL', '-P', '$pid']);
    Process.killPid(pid, .sigkill);
  }
}

int _summary() {
  final rows = <(String, String, String)>[];
  for (final package in packages()) {
    final file = File('$_kResults/${_name(package)}.txt');
    // The result `timed out` has a space. Thus cut the text at the last space, before the seconds.
    final text = file.existsSync() ? file.readAsStringSync().trim() : 'no result -';
    final cut = text.lastIndexOf(' ');
    final (result, seconds) = cut < 0 ? (text, '-') : (text.substring(0, cut), text.substring(cut + 1));
    rows.add((package, result, seconds));
  }
  final width = rows.fold(7, (max, row) => row.$1.length > max ? row.$1.length : max);
  stdout.writeln('${'Package'.padRight(width)}  Result     Seconds');
  for (final (package, result, seconds) in rows) {
    stdout.writeln('${package.padRight(width)}  ${result.padRight(9)}  $seconds');
  }
  final reports = Directory('coverage/packages');
  if (reports.existsSync()) {
    final merged = [
      for (final file in reports.listSync().whereType<File>().where((f) => f.path.endsWith('.info')))
        file.readAsStringSync(),
    ];
    File('coverage/lcov.info').writeAsStringSync(merged.join());
    stdout.writeln('Coverage: coverage/lcov.info');
  }
  final failed = [
    for (final (package, result, _) in rows)
      if (result != 'passed') package,
  ];
  if (failed.isEmpty) {
    stdout.writeln('All ${rows.length} packages passed.');
    return 0;
  }
  stderr.writeln('${failed.length} of ${rows.length} packages failed: ${failed.join(', ')}');
  return 1;
}
