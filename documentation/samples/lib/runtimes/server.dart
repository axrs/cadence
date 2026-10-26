/// The samples of the guide to `cadence_server`.
library;

import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_server/cadence_server.dart';

import '../concepts/architecture.dart';

// #docregion main
/// Serves the notes in worker processes under one supervisor. Call it from `main`, with the arguments of `main`.
///
/// `PORT` gives the port, and `WORKERS` gives the number of workers. The default is one worker for each processor.
Future<void> serveNotesOnServer(List<String> args) => serveCadence<NotesDeps, NotesDeps>(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  workers: int.tryParse(Platform.environment['WORKERS'] ?? ''),
  args: args,
);
// #enddocregion main

// #docregion per-worker
/// Serves the notes in four workers on the ports 8080 to 8083, for a load balancer in front. The load balancer
/// is one hop, so the app trusts one `Forwarded` hop for the address of the client.
Future<void> serveNotesPerWorker(List<String> args) => serveCadence<NotesDeps, NotesDeps>(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  host: InternetAddress.anyIPv4,
  workers: 4,
  portMode: PortMode.perWorker,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  args: args,
);
// #enddocregion per-worker
