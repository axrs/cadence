/// The process of `cadence dev`: it runs the runner, and reloads it when a source file changes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

import 'app_runner.dart';
import 'lints.dart';

part 'dev_reload.dart';

/// Runs the runner of `cadence dev`, and reloads it when a Dart file in the service changes.
///
/// For each change, the server does a hot reload of the sources through the VM service. Then it calls
/// [rebuildExtension], so that the runner builds the app again. The result of a change is one of these:
///
/// - If the app builds, the new app serves the next requests.
/// - If the app does not build, the runner writes the issues, and the old app continues to serve.
/// - If the sources do not compile, the server writes the errors, and the old app continues to serve.
/// - If the VM cannot reload the change for a different reason, the server stops the runner and starts it again.
///
/// If the runner stops after it served one time, the server continues to watch. It starts the runner again at the
/// next change. The server watches each Dart file in the directory of the service, but not in `.dart_tool` and
/// `build`. It waits for [settle] after the last change before it reloads.
final class DevServer {
  /// Makes the server for the runner [script] in the service [directory].
  ///
  /// The server writes the output of the runner and its own lines to [out] and [err]. The defaults are the standard
  /// output and the standard error.
  DevServer(
    this.script,
    this.directory, {
    required this.dart,
    this.shell = false,
    this.settle = const Duration(milliseconds: 200),
    this.port,
    this.environment = const {},
    StringSink? out,
    StringSink? err,
  }) : _out = out ?? stdout,
       _err = err ?? stderr;

  /// The runner file.
  final File script;

  /// The directory of the service.
  final Directory directory;

  /// The `dart` executable.
  final String dart;

  /// If `true`, [dart] runs through `cmd.exe`. Check the arguments of [argumentsOf] with `DartProgram.check` first.
  final bool shell;

  /// The arguments that the server gives to [dart] to run the [script].
  static List<String> argumentsOf(File script) => [
    'run',
    '--enable-vm-service=0',
    '--no-serve-devtools',
    script.path,
  ];

  /// The time without changes before a reload.
  final Duration settle;

  /// The port of the runner, or `null`. If it is not `null`, the runner gets it in the environment variable `PORT`.
  final int? port;

  /// The variables that the runner gets in addition to the variables of this process.
  final Map<String, String> environment;

  final StringSink _out;
  final StringSink _err;
  final _done = Completer<int>();
  Process? _process;
  Future<VmService>? _service;
  var _served = false;
  var _restarting = false;
  var _stopping = false;
  var _busy = false;
  var _again = false;
  Timer? _timer;

  static final _serviceLine = RegExp(r'Dart VM service is listening on (http\S+)');
  static final _compileError = RegExp(r'\.dart:\d+:\d+: Error: ');

  /// Starts the runner, and watches the files. Gives the exit code of the runner when the server stops.
  ///
  /// The server stops in these conditions:
  ///
  /// - The first runner stops before it serves, for example because the app does not build. The exit code is the
  ///   exit code of the runner.
  /// - [stop] stopped the runner.
  ///
  /// This method does not throw.
  Future<int> run() async {
    final watches = <StreamSubscription<FileSystemEvent>>[];
    try {
      await _start();
      watches.addAll([
        for (final folder in watched)
          folder.watch(recursive: true).where((event) => isSource(event.path)).listen((_) => _changed()),
      ]);
    } on Object catch (error) {
      _err.writeln('cadence dev did not start: $error');
      for (final watch in watches) {
        await watch.cancel();
      }
      return 1;
    }
    final code = await _done.future;
    _timer?.cancel();
    for (final watch in watches) {
      await watch.cancel();
    }
    return code;
  }

  /// The folders that the server watches.
  ///
  /// The server watches the [directory] of the service. It also watches the `lib` folder of each local package that
  /// the service uses, for example the `_contracts` package. See `lintFolders`.
  ///
  /// The list does not have a folder that is not there, or a folder in the [directory]. This getter does not throw.
  List<Directory> get watched {
    final own = p.normalize(p.absolute(directory.path));
    return [
      directory,
      for (final folder in lintFolders(directory).map(p.normalize))
        if (!p.equals(folder, own) && !p.isWithin(own, folder) && Directory(folder).existsSync()) Directory(folder),
    ];
  }

  /// Stops the runner and the server. Then [run] gives the exit code of the runner, or 0 if no runner is open.
  void stop() {
    _stopping = true;
    final process = _process;
    if (process == null) {
      if (!_done.isCompleted) _done.complete(0);
    } else {
      process.kill();
    }
  }

  /// The absolute paths of the [watched] folders. The server reads them one time.
  late final List<String> _roots = [for (final folder in watched) p.normalize(p.absolute(folder.path))];

  /// Whether a change of the file at [path] starts a reload: a Dart file that is not in `.dart_tool` or `build`.
  ///
  /// The check uses the path in its watched folder. Thus a parent folder of the project with the name `build`
  /// does not stop the reload.
  bool isSource(String path) {
    if (!path.endsWith('.dart')) return false;
    final absolute = p.normalize(p.absolute(path));
    final root = _roots.where((folder) => p.isWithin(folder, absolute)).firstOrNull;
    final parts = p.split(root == null ? absolute : p.relative(absolute, from: root));
    return !parts.contains('.dart_tool') && !parts.contains('build');
  }

  void _changed() {
    _timer?.cancel();
    _timer = Timer(settle, () => unawaited(_reload()));
  }

  Future<void> _start() async {
    final service = Completer<VmService>();
    _service = service.future;
    // Only a hot reload waits for the VM service. If the runner stops first, or the connection fails, the error must
    // not escape. A hot reload still gets the error when it waits.
    service.future.ignore();
    final process = await Process.start(
      dart,
      argumentsOf(script),
      workingDirectory: directory.path,
      runInShell: shell,
      environment: {...environment, if (port case final port?) 'PORT': '$port'},
    );
    _process = process;
    _listen(process, service);
    unawaited(process.exitCode.then((code) => _stopped(process, service, code)));
  }

  /// Writes the output of the [process]. The line of the VM service completes the [service].
  void _listen(Process process, Completer<VmService> service) {
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) => _onLine(service, line));
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(_err.writeln);
  }

  /// Connects the [service] if the [line] gives the VM service. Else writes the line.
  void _onLine(Completer<VmService> service, String line) {
    final match = _serviceLine.firstMatch(line);
    if (match == null) {
      if (line.startsWith('Listening on ')) _served = true;
      _out.writeln(line);
    } else if (!service.isCompleted) {
      service.complete(_connect(match[1]!));
    }
  }

  void _stopped(Process process, Completer<VmService> service, int code) {
    if (!service.isCompleted) service.completeError(StateError('the runner stopped'), .current);
    if (_restarting || _done.isCompleted) return;
    if (identical(_process, process)) _process = null;
    if (_stopping || !_served) {
      _done.complete(code);
    } else {
      _out.writeln('cadence dev: the runner stopped with the exit code $code. It starts again when a file changes.');
    }
  }

  static Future<VmService> _connect(String http) {
    final uri = Uri.parse(http);
    final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return vmServiceConnectUri(uri.replace(scheme: 'ws', path: '${path}ws').toString());
  }
}
