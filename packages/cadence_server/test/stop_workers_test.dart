@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

/// Makes a supervisor of [workers] processes of the [script], each with `CADENCE_WORKER`.
(Supervisor, StringBuffer) supervisorOf(String script, {int workers = 2}) {
  final out = StringBuffer();
  return (
    Supervisor(
      workers: workers,
      spawn: (index) => Process.start(Platform.resolvedExecutable, [script], environment: {workerVariable: '$index'}),
      out: out,
      err: out,
    ),
    out,
  );
}

/// Waits until [out] has [text].
Future<void> waitFor(StringBuffer out, String text) async {
  final deadline = DateTime.now().add(const Duration(seconds: 90));
  while (!out.toString().contains(text)) {
    if (DateTime.now().isAfter(deadline)) fail('No "$text" in:\n$out');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  test(
    'stop sends SIGTERM to each worker, the workers stop, and run gives 0',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final (supervisor, out) = supervisorOf('test/fixtures/serve_shop.dart');
      final code = supervisor.run();
      await waitFor(out, 'Worker 1 listening on ');
      final processes = supervisor.running.values.toList();
      expect(processes, hasLength(2));

      expect(await supervisor.stop(timeout: const Duration(seconds: 30)), isTrue);
      expect(await code, 0);
      for (final process in processes) {
        expect(await process.exitCode, Platform.isWindows ? isNot(0) : 0);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(out.toString(), isNot(contains('again')), reason: 'the supervisor does not start a worker after stop');
      if (!Platform.isWindows) {
        expect(out.toString(), allOf(contains('Worker 0 stopped.'), contains('Worker 1 stopped.')));
      }
    },
  );

  test(
    'stop kills a worker that does not stop in the time limit, and gives false',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final (supervisor, out) = supervisorOf('test/fixtures/ignore_sigterm.dart', workers: 1);
      final code = supervisor.run();
      await waitFor(out, 'Worker 0 listening on ');
      final process = supervisor.running[0]!;
      final watch = Stopwatch()..start();
      expect(await supervisor.stop(timeout: const Duration(milliseconds: 500)), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(await process.exitCode.timeout(const Duration(seconds: 10)), isNot(0));
      expect(await code, 0);
    },
    skip: Platform.isWindows ? 'Windows has no SIGTERM, so each worker stops at once' : false,
  );
}
