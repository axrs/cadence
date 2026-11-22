@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

void main() {
  test('a worker that writes bytes that are not UTF-8 does not stop the supervisor', () async {
    final out = StringBuffer();
    final supervisor = Supervisor(
      workers: 1,
      spawn: (index) => Process.start(
        Platform.resolvedExecutable,
        ['test/fixtures/write_bad_bytes.dart'],
        environment: {workerVariable: '$index'},
      ),
      out: out,
      err: StringBuffer(),
    );
    unawaited(supervisor.run());
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (!out.toString().contains('bad ')) {
      if (DateTime.now().isAfter(deadline)) fail('The worker wrote nothing. Output: $out');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(out.toString(), contains('bad \u{FFFD}'));
    await supervisor.stop(timeout: const Duration(seconds: 10));
  });

  test('the supervisor takes the first URL of a worker only, and only with a loopback host', () async {
    final out = StringBuffer();
    final supervisor = Supervisor(
      workers: 1,
      spawn: (index) => Process.start(
        Platform.resolvedExecutable,
        ['test/fixtures/write_two_urls.dart'],
        environment: {workerVariable: '$index'},
      ),
      out: out,
      err: StringBuffer(),
    );
    unawaited(supervisor.run());
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (!out.toString().contains('done')) {
      if (DateTime.now().isAfter(deadline)) fail('The worker wrote nothing. Output: $out');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(supervisor.urls, {0: Uri.parse('http://127.0.0.1:1')});
    await supervisor.stop(timeout: const Duration(seconds: 10));
  });

  test('localUri accepts only a loopback host', () {
    expect(localUri('http://127.0.0.1:8080'), Uri.parse('http://127.0.0.1:8080'));
    expect(localUri('http://[::1]:8080'), isNotNull);
    expect(localUri('http://localhost:8080'), isNotNull);
    for (final text in ['http://attacker.example', 'http://10.0.0.1:80', 'http://0.0.0.0:80', 'not a url', '']) {
      expect(localUri(text), isNull, reason: text);
    }
  });
}
