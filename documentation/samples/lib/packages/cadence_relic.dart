/// The samples of the README of `cadence_relic`.
library;

import 'package:cadence/cadence.dart' show SimpleApp;
import 'package:cadence_relic/cadence_relic.dart';
import 'package:relic/relic.dart' as relic;

import '../concepts/architecture.dart';

/// Gives the home page of the website.
relic.Response serveIndexPage(relic.Request request) => relic.Response.ok(body: relic.Body.fromString('Welcome'));

/// Serves the [app] as the fallback of a `RelicApp` of your own.
Future<void> serveWithOwnRelicApp(SimpleApp<NotesDeps> app) async {
  // #docregion fallback
  await (relic.RelicApp()..fallback = cadenceHandler(app)).serve(port: 8080);
  // #enddocregion fallback
}

/// Serves the [app] under `/api`, beside a home page.
Future<relic.RelicServer> serveWithMount(SimpleApp<NotesDeps> app) async {
  // #docregion mount
  final server =
      await (relic.RelicApp()
            ..mountCadence('/api', app)
            ..get('/', serveIndexPage))
          .serve(port: 8080);
  // #enddocregion mount
  return server;
}
