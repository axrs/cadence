part of 'dev_server.dart';

/// The steps of [DevServer] that reload the code, or start the program again if a reload fails.
extension _ReloadSteps on DevServer {
  Future<void> _reload() async {
    if (_busy) {
      _again = true;
      return;
    }
    await _reloadOnce();
    if (_again && !_done.isCompleted) {
      _again = false;
      await _reload();
    }
  }

  /// Starts the runner if it is not open. Else does a hot reload. Writes an error that occurs.
  Future<void> _reloadOnce() async {
    _busy = true;
    try {
      if (_process == null) {
        _out.writeln('cadence dev: a file changed, so the runner starts again.');
        await _start();
      } else {
        await _hotReload();
      }
    } on Object catch (error) {
      _err.writeln('cadence dev did not start the runner: $error');
    } finally {
      _busy = false;
    }
  }

  /// Does a hot reload and a rebuild, and writes the result. If the code did not reload, starts the runner again.
  Future<void> _hotReload() async {
    final reason = await _tryReload();
    if (reason == null) return;
    _out.writeln('cadence dev: $reason, so the runner starts again.');
    await _restart();
  }

  /// Reloads the sources and rebuilds the app.
  ///
  /// If an app continues to serve, gives `null`. Else gives the reason to start the runner again.
  Future<String?> _tryReload() async {
    try {
      final service = await _service!;
      final isolate = (await service.getVM()).isolates!.first.id!;
      // Reload all sources. The VM finds a changed file from its time of change. It does not see a change that
      // occurs a short time after the last reload.
      final report = await service.reloadSources(isolate, force: true);
      if (report.success != true) return _failedReload(_messagesOf(report));
      await _rebuild(service, isolate);
      return null;
    } on Object catch (error) {
      return 'the reload failed ($error)';
    }
  }

  /// Rebuilds the app in the [isolate], and writes whether the new app or the old app serves.
  Future<void> _rebuild(VmService service, String isolate) async {
    final response = await service.callServiceExtension(rebuildExtension, isolateId: isolate);
    _out.writeln(
      response.json?['built'] == true
          ? 'cadence dev: reloaded.'
          : 'cadence dev: the app did not build, so the old app continues to serve.',
    );
  }

  /// Writes the [messages] of a reload that failed.
  ///
  /// If the code does not compile, the old app continues to serve, and the result is `null`. Else gives the reason
  /// to start the runner again.
  String? _failedReload(List<String> messages) {
    if (messages.any(DevServer._compileError.hasMatch)) {
      messages.forEach(_err.writeln);
      _out.writeln('cadence dev: the code does not compile, so the old app continues to serve.');
      return null;
    }
    return messages.isEmpty ? 'the code did not reload' : 'the code did not reload (${messages.join(' ')})';
  }

  Future<void> _restart() async {
    final old = _process;
    if (old == null || _done.isCompleted) return;
    _restarting = true;
    try {
      unawaited(_service?.then((service) => service.dispose(), onError: (_) {}));
      old.kill();
      await old.exitCode;
      _process = null;
    } finally {
      _restarting = false;
    }
    await _start();
  }
}

/// Gives the message of each notice of the [report].
List<String> _messagesOf(ReloadReport report) => [
  for (final notice in (report.json?['notices'] as List<Object?>?) ?? const <Object?>[])
    if (notice case {'message': final String message}) message,
];
