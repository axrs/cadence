// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
import 'package:cadence_doc_samples/runtimes/server.dart';

/// Serves the sample of the guide to `cadence_server`. The test starts this program with `PORT` and `WORKERS`.
Future<void> main(List<String> args) => serveNotesOnServer(args);
