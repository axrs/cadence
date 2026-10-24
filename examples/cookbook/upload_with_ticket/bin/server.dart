/// Serves the recipe on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set `PORT` to use a different port, and
/// `RECEIPTS_UPLOAD_DIR` to choose the directory of the uploads. The default is `.cadence/uploads`.
library;

import 'dart:io';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cookbook_upload_with_ticket/app.dart';

Future<void> main() async {
  final random = Random.secure();
  final started = await startLocal(
    directory: Platform.environment['RECEIPTS_UPLOAD_DIR'] ?? '.cadence/uploads',
    secret: [for (var i = 0; i < 32; i++) random.nextInt(256)],
    port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  );
  if (started case Fail(:final issues)) {
    stderr.writeln('The server did not start: ${issues.map((issue) => issue.code).join(', ')}');
    exitCode = 1;
  }
}
