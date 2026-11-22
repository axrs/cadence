/// Runs the fake of the notes API on a local machine, for `bin/server.dart`.
///
/// Run `dart run bin/fake_notes_api.dart`. The fake listens on `localhost:8081`. Set `PORT` to use a different port.
library;

import 'dart:io';

import 'package:cookbook_bff/fake_notes_api.dart';

Future<void> main() async {
  final fake = await FakeNotesApiServer.start(port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8081);
  stdout.writeln('The fake notes API listens on ${fake.url}. The password is "correct horse".');
}
