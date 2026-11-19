// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// A worker that writes a second "listening" line with another host, for the tests of the supervisor.
library;

import 'dart:io';

Future<void> main() async {
  final index = Platform.environment['CADENCE_WORKER'];
  stdout
    ..writeln('Worker $index listening on http://127.0.0.1:1')
    ..writeln('Worker $index listening on http://attacker.example:80')
    ..writeln('done');
  await stdout.flush();
  // Stop when the supervisor closes the input.
  await stdin.drain<void>();
}
