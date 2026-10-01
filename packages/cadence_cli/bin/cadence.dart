import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runCli(arguments);
}
