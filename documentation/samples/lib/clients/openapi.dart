/// The samples of the guide to OpenAPI, JSON Schema and CDDL.
library;

import 'package:cadence/cadence.dart';

import '../concepts/architecture.dart';

// #docregion routes
/// The routes of the notes, and the routes that serve their OpenAPI document at `/openapi.json`.
List<Route<Object?, NotesDeps>> routesWithOpenApi() {
  final routes = <Route<Object?, NotesDeps>>[Route.of(getNote, (deps) => GetNoteHandler(deps.notes))];
  return [
    ...routes,
    ...openApiRoutes(routes, title: 'notes', servers: ['https://api.example.com']),
  ];
}
// #enddocregion routes

// #docregion schema
/// The JSON Schema 2020-12 document of a note, for a client that has no Dart.
Map<String, Object?> noteSchema() => JsonSchemaWriter().document(Note.contract.describe());
// #enddocregion schema
