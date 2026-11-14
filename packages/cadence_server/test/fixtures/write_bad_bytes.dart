// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// A worker that writes a line that is not UTF-8, for the tests of the supervisor.
library;

import 'dart:io';

Future<void> main() async {
  stdout
    ..writeln('Worker ${Platform.environment['CADENCE_WORKER']} listening on http://127.0.0.1:1')
    ..add([0x62, 0x61, 0x64, 0x20, 0xff, 0x0a]);
  await stdout.flush();
  // Stop when the supervisor closes the input.
  await stdin.drain<void>();
}
