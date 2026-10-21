/// The samples of the guide to metrics, health checks and admin routes.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

// #docregion admin
/// The checks of the app. The store check fails if the store has more than [maxNotes] notes.
List<HealthCheck> notesChecks(NoteStore store, {int maxNotes = 10000}) => [
  HealthCheck.threshold('notes', count: () async => Pass(store.notes.length), max: maxNotes),
  HealthCheck('clock', () async => const Health.healthy()),
];

/// The routes of the app with the admin routes. A load balancer can call `ping` and `health` with no credentials.
/// The metrics and the info need an authenticated caller.
List<Route<Object?, NotesDeps>> routesWithAdmin(MetricRegistry registry, NoteStore store) => [
  Route.of(getNote, (deps) => GetNoteHandler(deps.notes)),
  ...adminRoutes<NotesDeps>(
    registry: registry,
    checks: notesChecks(store),
    info: const AppInfo(name: 'notes', version: '1.4.0'),
    open: {AdminRoute.ping, AdminRoute.health},
  ),
];

/// Adds a metric of the app to the [registry]: the number of notes, which the registry reads when it is asked.
void addNoteMetrics(MetricRegistry registry, NoteStore store) =>
    registry.gauge('notes.count', () => store.notes.length);
// #enddocregion admin
