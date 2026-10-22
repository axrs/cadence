/// The server of the guide to containers: the notes on shelf, with the settings from the environment.
library;

import 'dart:io';

import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/runtimes/shelf.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

// #docregion main
/// Serves the notes. The platform gives `PORT`. The server listens on each address of the container.
Future<void> main() => serveShelf(
  () => buildNotes(NoteStore({'nte_1': const Note('Buy milk')})),
  host: Platform.environment['HOST'] ?? '0.0.0.0',
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  shutdownTimeout: const Duration(seconds: 8),
);
// #enddocregion main
