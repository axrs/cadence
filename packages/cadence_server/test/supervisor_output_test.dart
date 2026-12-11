@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

/// Waits until the [out] of the supervisor contains [text]. After 90 seconds, the test fails.
Future<void> _waitFor(StringBuffer out, String text) async {
  final deadline = DateTime.now().add(const Duration(seconds: 90));
  while (!out.toString().contains(text)) {
    if (DateTime.now().isAfter(deadline)) fail('The worker wrote nothing. Output: $out');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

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
    await _waitFor(out, 'bad ');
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
    await _waitFor(out, 'done');
    expect(supervisor.urls, {0: Uri.parse('http://127.0.0.1:1')});
    await supervisor.stop(timeout: const Duration(seconds: 10));
  });

  for (final text in ['http://127.0.0.1:8080', 'http://[::1]:8080', 'http://localhost:8080']) {
    test('localUri accepts the loopback host of $text', () {
      expect(localUri(text), Uri.parse(text));
    });
  }

  for (final text in ['http://attacker.example', 'http://10.0.0.1:80', 'http://0.0.0.0:80', 'not a url', '']) {
    test('localUri refuses "$text"', () {
      expect(localUri(text), isNull);
    });
  }
}
