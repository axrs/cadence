@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

/// The status of a `GET` to [url].
Future<int> statusOf(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

/// A supervisor process of a fixture, with its lines and the pids of its workers.
final class Started {
  Started(this.process) {
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (_started.firstMatch(line) case final match?) pids.add(int.parse(match[2]!));
      _lines.add(line);
      _added.add(null);
    });
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(errors.add);
  }

  final Process process;
  final _lines = <String>[];
  final _added = StreamController<void>.broadcast();
  var _read = 0;
  final errors = <String>[];
  final pids = <int>{};

  /// Waits for the next line after the lines that [next] gave before, that matches [pattern], and gives its match.
  ///
  /// The limit is long, because the workers compile the app when they start. On a busy machine, for example when
  /// `task check` runs the tests of each package at the same time, that takes more than one minute. The limit stops
  /// a test that hangs. It does not make a test that passes slower.
  Future<Match> next(RegExp pattern) async {
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (true) {
      for (var i = _read; i < _lines.length; i++) {
        if (pattern.firstMatch(_lines[i]) case final match?) {
          _read = i + 1;
          return match;
        }
      }
      await _added.stream.first.timeout(deadline.difference(DateTime.now()));
    }
  }

  /// Stops the supervisor and each worker that it started.
  void kill() {
    process.kill();
    for (final pid in pids) {
      Process.killPid(pid);
    }
  }
}

final _started = RegExp(r'^Worker (\d+) started with the pid (\d+)\.$');
RegExp _listening(int index) => RegExp('^Worker $index listening on (.+)\$');

void main() {
  group('RestartBackoff', () {
    late RestartBackoff backoff;
    setUp(() {
      backoff = RestartBackoff(first: const Duration(milliseconds: 100), most: const Duration(milliseconds: 500));
    });

    test('doubles each wait to the maximum', () {
      final waits = List.generate(5, (_) => backoff.next(.zero).inMilliseconds);
      expect(waits, [100, 200, 400, 500, 500]);
    });

    test('starts again after a healthy time', () {
      List.generate(3, (_) => backoff.next(.zero));
      expect(backoff.next(const Duration(minutes: 1)).inMilliseconds, 100);
      expect(backoff.next(.zero).inMilliseconds, 200);
    });
  });

  test(
    'the supervisor starts two workers, and starts a worker again after it exits',
    timeout: const Timeout(Duration(minutes: 6)),
    () async {
      final started = Started(await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_shop.dart']));
      addTearDown(started.kill);

      await started.next(_listening(1));
      final url = Uri.parse(started._lines.firstWhere((line) => line.startsWith('Listening on ')).substring(13));
      for (var i = 0; i < 4; i++) {
        expect(await statusOf(url.resolve('/products/prd_1')), 200, reason: 'the proxy gives each worker a turn');
      }

      final pid = started.pids.last;
      Process.killPid(pid);
      final restarted = await started.next(_started);
      expect(int.parse(restarted[2]!), isNot(pid));
      final index = int.parse(restarted[1]!);
      await started.next(_listening(index));
      for (var i = 0; i < 4; i++) {
        expect(await statusOf(url.resolve('/products/prd_1')), 200);
      }
      expect(started.errors, contains(startsWith('The worker $index (pid $pid) exited with the code')));
    },
  );

  test(
    'if the supervisor is killed, each worker stops',
    timeout: const Timeout(Duration(minutes: 6)),
    () async {
      final started = Started(await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_shop.dart']));
      addTearDown(started.kill);
      final workers = [
        for (final index in [0, 1]) Uri.parse((await started.next(_listening(index)))[1]!),
      ];
      started.process.kill(.sigkill);
      await started.process.exitCode;
      for (final worker in workers) {
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        while (true) {
          try {
            (await Socket.connect(worker.host, worker.port)).destroy();
          } on SocketException {
            break;
          }
          if (DateTime.now().isAfter(deadline)) fail('The worker at $worker did not stop.');
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    },
  );

  test(
    'serveCadence stops each worker on SIGTERM, and exits with 0',
    timeout: const Timeout(Duration(minutes: 6)),
    () async {
      final started = Started(await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_shop.dart']));
      addTearDown(started.kill);
      await started.next(_listening(1));
      started.process.kill();
      await started.next(RegExp(r'^Stopped\.$'));
      expect(await started.process.exitCode.timeout(const Duration(seconds: 30)), 0);
      expect(
        started._lines,
        containsAll([
          'Worker 0 stopped. Open requests at the signal: 0.',
          'Worker 1 stopped. Open requests at the signal: 0.',
        ]),
      );
    },
    skip: Platform.isWindows ? 'Windows has no SIGTERM' : false,
  );

  test(
    'with PortMode.perWorker, the worker n listens on the port + n, and the supervisor opens no port',
    timeout: const Timeout(Duration(minutes: 6)),
    () async {
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = free.port;
      await free.close();
      final started = Started(
        await Process.start(
          Platform.resolvedExecutable,
          ['test/fixtures/serve_shop.dart', '--per-worker'],
          environment: {'PORT': '$port'},
        ),
      );
      addTearDown(started.kill);
      for (final index in [0, 1]) {
        final url = Uri.parse((await started.next(_listening(index)))[1]!);
        expect(url.port, port + index);
        expect(await statusOf(url.resolve('/products/prd_1')), 200);
      }
      expect(started._lines.where((line) => line.startsWith('Listening on ')), isEmpty);
    },
  );

  test('if the app does not build, the supervisor exits with 78 and writes the issues one time', () async {
    final started = Started(await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_broken.dart']));
    addTearDown(started.kill);
    expect(await started.process.exitCode.timeout(const Duration(minutes: 3)), 78);
    await Future<void>.delayed(.zero);
    expect(started.errors.where((line) => line == 'The app did not build. Issues: 1.'), hasLength(1));
    expect(started.errors, contains('  - cadence.inconsistent: no database'));
  });
}
