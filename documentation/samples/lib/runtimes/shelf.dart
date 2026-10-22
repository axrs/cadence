/// The samples of the guide to `serveShelf`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;

import '../concepts/architecture.dart';

/// The routes of the notes, and the `ping` and `health` admin routes for a load balancer.
final _routes = <Route<Object?, NotesDeps>>[
  Route.of(getNote, (deps) => GetNoteHandler(deps.notes)),
  ...adminRoutes<NotesDeps>(
    checks: [HealthCheck('store', () async => const Health.healthy())],
    open: {AdminRoute.ping, AdminRoute.health},
  ),
];

/// Builds the app of the notes.
Future<Checked<App<NotesDeps, NotesDeps>>> buildNotes(NoteStore store) async => App.build<NotesDeps, NotesDeps>(
  routes: _routes,
  root: (notes: store),
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

// #docregion serve
/// Serves the notes until `SIGINT` or `SIGTERM`. The settings come from the environment of the process.
Future<void> serveNotes(NoteStore store, Map<String, String> environment) => serveShelf(
  () => buildNotes(store),
  host: '0.0.0.0',
  port: int.tryParse(environment['PORT'] ?? '') ?? 8080,
  adminPort: int.tryParse(environment['ADMIN_PORT'] ?? ''),
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  shutdownTimeout: const Duration(seconds: 25),
);
// #enddocregion serve

// #docregion start
/// Starts the notes and gives the running server: for a test, or for a process that does more than serve.
Future<Checked<ShelfServer>> startNotes(NoteStore store, {int port = 0, int? adminPort}) =>
    startShelf(() => buildNotes(store), port: port, adminPort: adminPort, out: StringBuffer());
// #enddocregion start

// #docregion mount
/// Puts the notes in front of a shelf handler of a website. A `404` or `405` of the notes goes to the website.
shelf.Handler withWebsite(App<NotesDeps, NotesDeps> app, shelf.Handler website) =>
    shelf.Cascade().add(toShelf(app)).add(website).handler;
// #enddocregion mount
