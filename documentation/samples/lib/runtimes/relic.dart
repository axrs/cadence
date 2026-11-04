/// The samples of the guide to relic.
library;

import 'package:cadence/cadence.dart' show SimpleApp;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:relic/relic.dart' as relic;

import '../concepts/architecture.dart';

// #docregion main
/// Serves the notes with relic, and stops on `SIGINT` or `SIGTERM`. Behind a load balancer, trust one hop.
Future<void> serveNotesOnRelic() => serveRelic(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  host: '0.0.0.0',
  port: 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
);
// #enddocregion main

// #docregion start
/// Starts the notes with relic on a free port, with no signals and no exit. Use it in tests.
Future<Checked<RelicCadenceServer>> startNotesOnRelic(NoteStore store) =>
    startRelic(() async => buildNotesApp((notes: store)), port: 0);
// #enddocregion start

// #docregion mount
/// A `RelicApp` that serves a home page, and the notes under `/api`. cadence matches the paths under `/api`
/// itself, and gives its own `404` and `405` there.
relic.RelicApp websiteWithNotes(SimpleApp<NotesDeps> notes) => relic.RelicApp()
  ..mountCadence('/api', notes)
  ..get('/', (request) => relic.Response.ok(body: relic.Body.fromString('Welcome')));
// #enddocregion mount
