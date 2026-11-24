import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

void main() {
  group('OpenRequests', () {
    test('counts a request until it completes, and gives the same result', () async {
      final open = OpenRequests();
      final answer = Completer<int>();
      final tracked = open.track(answer.future);
      expect(open.count, 1);
      answer.complete(7);
      expect(await tracked, 7);
      await open.done();
      expect(open.count, 0);
    });

    test('a request that fails also leaves the count', () async {
      final open = OpenRequests();
      final tracked = open.track(Future<void>.error(StateError('no')));
      await expectLater(tracked, throwsStateError);
      await open.done();
      expect(open.count, 0);
    });

    test('done waits for a request that starts while it waits', () async {
      final open = OpenRequests();
      final first = Completer<void>();
      final second = Completer<void>();
      open.track(first.future).ignore();
      var finished = false;
      unawaited(open.done().then((_) => finished = true));
      open.track(second.future).ignore();
      first.complete();
      await pumpEventQueue();
      expect(finished, isFalse);
      second.complete();
      await pumpEventQueue();
      expect(finished, isTrue);
    });

    test('done completes at once when no request is open', () async {
      await OpenRequests().done();
    });
  });

  group('StopDeadline', () {
    test('left is never less than zero', () {
      expect(StopDeadline(Duration.zero).left, Duration.zero);
      expect(StopDeadline(const Duration(minutes: 1)).left, greaterThan(const Duration(seconds: 59)));
    });

    test('wait gives true for a step that finishes in the time', () async {
      expect(await StopDeadline(const Duration(seconds: 5)).wait(() async {}), isTrue);
    });

    test('wait gives false for a step that does not finish in the time, and does not throw', () async {
      final deadline = StopDeadline(const Duration(milliseconds: 10));
      expect(await deadline.wait(() => Completer<void>().future), isFalse);
    });

    test('wait gives false for a step that fails, and does not throw', () async {
      final deadline = StopDeadline(const Duration(seconds: 5));
      expect(await deadline.wait(() => Future<void>.error(StateError('no'))), isFalse);
      expect(await deadline.wait(() => throw StateError('no')), isFalse);
    });

    test('stopWorkers with no jobs and no relay gives true', () async {
      expect(await StopDeadline(Duration.zero).stopWorkers(), isTrue);
    });
  });

  group('stopOnSignal', () {
    test('writes the signal and the open work, stops the server, and writes Stopped.', () async {
      final server = _MkRunningServer(finishes: true);
      final out = StringBuffer();
      final err = StringBuffer();
      final finished = await stopOnSignal(
        server,
        ProcessSignal.sigint,
        timeout: const Duration(seconds: 3),
        out: out,
        err: err,
      );
      expect(finished, isTrue);
      expect(server.timeouts, [const Duration(seconds: 3)]);
      expect(out.toString(), 'Stopping on SIGINT: 2 open requests, 0 after-response works.\nStopped.\n');
      expect(err.toString(), isEmpty);
    });

    test('writes a line to err if work did not finish', () async {
      final err = StringBuffer();
      final finished = await stopOnSignal(
        _MkRunningServer(finishes: false),
        ProcessSignal.sigterm,
        timeout: const Duration(seconds: 1),
        out: StringBuffer(),
        err: err,
      );
      expect(finished, isFalse);
      expect(err.toString(), 'The server stopped work that did not finish in 0:00:01.000000.\n');
    });
  });
}

/// A `RunningServer` that records each stop, and gives [finishes] as the result.
final class _MkRunningServer implements RunningServer {
  _MkRunningServer({required this.finishes});

  final bool finishes;

  final List<Duration> timeouts = [];

  @override
  final AfterResponseQueue afterResponse = AfterResponseQueue();

  @override
  int get openRequests => 2;

  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    timeouts.add(timeout);
    return finishes;
  }
}
