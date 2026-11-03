// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// A worker that does not stop on `SIGTERM`, for the tests of `Supervisor.stop`.
library;

import 'dart:io';

Future<void> main() async {
  ProcessSignal.sigterm.watch().listen((_) => stdout.writeln('Worker 0 ignored SIGTERM.'));
  stdout.writeln('Worker 0 listening on http://localhost:1');
  await Future<void>.delayed(const Duration(minutes: 5));
}
