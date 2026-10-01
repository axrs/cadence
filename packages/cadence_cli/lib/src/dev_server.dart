/// The process of `cadence dev`: it runs the runner, and reloads it when a source file changes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

import 'app_runner.dart';

/// Runs the runner of `cadence dev`, and reloads it when a Dart file in the service changes.
///
/// For each change, the server does these steps:
///
/// 1. Do a hot reload of the sources through the VM service.
/// 2. Call [rebuildExtension], so that the runner builds the app again and serves the new app.
/// 3. If the reload or the build fails, stop the runner, and start it again (a fast restart).
///
/// The server watches each Dart file in the directory of the service, but not in `.dart_tool` and `build`. It waits
/// for [settle] after the last change before it reloads.
final class DevServer {
  /// Makes the server for the runner [script] in the service [directory].
  ///
  /// The server writes the output of the runner and its own lines to [out] and [err]. The defaults are the standard
  /// output and the standard error.
  DevServer(
    this.script,
    this.directory, {
    required this.dart,
    this.settle = const Duration(milliseconds: 200),
    this.port,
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

  /// The time without changes before a reload.
  final Duration settle;

  /// The port of the runner, or `null`. If it is not `null`, the runner gets it in the environment variable `PORT`.
  final int? port;

  final StringSink _out;
  final StringSink _err;
  final _done = Completer<int>();
  Process? _process;
  Future<VmService>? _service;
  var _restarting = false;
  var _busy = false;
  var _again = false;
  Timer? _timer;

  /// The number of reloads and restarts that completed.
  int get reloads => _reloads;
  var _reloads = 0;

  static final _serviceLine = RegExp(r'Dart VM service is listening on (http\S+)');

  /// Starts the runner, and watches the files. Gives the exit code of the runner when it stops.
  ///
  /// If the runner stops for a restart, the server does not stop. This method does not throw.
  Future<int> run() async {
    final StreamSubscription<FileSystemEvent> watch;
    try {
      await _start();
      watch = directory.watch(recursive: true).where(_isSource).listen((_) => _changed());
    } on Object catch (error) {
      _err.writeln('cadence dev did not start: $error');
      return 1;
    }
    final code = await _done.future;
    _timer?.cancel();
    await watch.cancel();
    return code;
  }

  bool _isSource(FileSystemEvent event) {
    final path = event.path.replaceAll(r'\', '/');
    return path.endsWith('.dart') && !path.contains('/.dart_tool/') && !path.contains('/build/');
  }

  void _changed() {
    _timer?.cancel();
    _timer = Timer(settle, () => unawaited(_reload()));
  }

  Future<void> _start() async {
    final service = Completer<VmService>();
    _service = service.future;
    final process = await Process.start(
      dart,
      [
        'run',
        '--enable-vm-service=0',
        '--no-serve-devtools',
        script.path,
      ],
      workingDirectory: directory.path,
      environment: {if (port case final port?) 'PORT': '$port'},
    );
    _process = process;
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      final match = _serviceLine.firstMatch(line);
      if (match == null) {
        _out.writeln(line);
      } else if (!service.isCompleted) {
        service.complete(_connect(match[1]!));
      }
    });
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(_err.writeln);
    unawaited(
      process.exitCode.then((code) {
        if (!service.isCompleted) service.completeError(StateError('the runner stopped'));
        if (!_restarting && !_done.isCompleted) _done.complete(code);
      }),
    );
  }

  static Future<VmService> _connect(String http) {
    final uri = Uri.parse(http);
    final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return vmServiceConnectUri(uri.replace(scheme: 'ws', path: '${path}ws').toString());
  }

  Future<void> _reload() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      final reason = await _hotReload();
      if (reason == null) {
        _out.writeln('cadence dev: reloaded.');
      } else {
        _out.writeln('cadence dev: $reason, so the runner starts again.');
        await _restart();
      }
      _reloads++;
    } finally {
      _busy = false;
    }
    if (_again) {
      _again = false;
      await _reload();
    }
  }

  /// Does a hot reload and a rebuild. Gives `null` if both pass, or the reason of the failure.
  Future<String?> _hotReload() async {
    try {
      final service = await _service!;
      final isolate = (await service.getVM()).isolates!.first.id!;
      final report = await service.reloadSources(isolate);
      if (report.success != true) return 'the sources did not reload';
      final response = await service.callServiceExtension(rebuildExtension, isolateId: isolate);
      if (response.json?['built'] != true) return 'the app did not build';
      return null;
    } on Object catch (error) {
      return 'the reload failed ($error)';
    }
  }

  Future<void> _restart() async {
    final old = _process;
    if (old == null || _done.isCompleted) return;
    _restarting = true;
    try {
      unawaited(_service?.then((service) => service.dispose(), onError: (_) {}));
      old.kill();
      await old.exitCode;
      await _start();
    } on Object catch (error) {
      _err.writeln('cadence dev did not start again: $error');
      if (!_done.isCompleted) _done.complete(1);
    } finally {
      _restarting = false;
    }
  }

  /// Stops the runner. Then [run] gives its exit code.
  void stop() => _process?.kill();
}
