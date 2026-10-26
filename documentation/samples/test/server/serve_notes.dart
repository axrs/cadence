import 'package:cadence_doc_samples/runtimes/server.dart';

/// Serves the sample of the guide to `cadence_server`. The test starts this program with `PORT` and `WORKERS`.
Future<void> main(List<String> args) => serveNotesOnServer(args);
