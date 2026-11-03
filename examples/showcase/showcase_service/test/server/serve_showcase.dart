// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// Serves the showcase with `serveCadence`: one supervisor and two worker processes on one port.
///
/// `scenarios_server_test.dart` starts this program, and sends the scenarios to the port of the supervisor.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:showcase_service/showcase_service.dart';

Future<void> main() => serveCadence<ShowcaseRoot, ShowcaseRoot>(
  () async => buildShowcaseApp(
    ShowcaseRoot(),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ),
  host: InternetAddress.loopbackIPv4,
  port: 0,
  workers: 2,
);
