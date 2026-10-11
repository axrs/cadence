# cadence_relic

The relic adapter for cadence. It serves a cadence app with the [relic](https://pub.dev/packages/relic) web server.

Status: **pre-release**.

```dart
import 'package:cadence_relic/cadence_relic.dart';
import 'package:relic/relic.dart' as relic;

Future<void> main() async {
  final app = (await buildShopApp(localRoot())).valueOrNull!;
  await (relic.RelicApp()..fallback = cadenceHandler(app)).serve(port: 8080);
}
```

`cadenceHandler` changes each relic request with `fromRelic`, runs it on the app, and changes the response with
`toRelicResponse`. It does not throw. The after-response work of a request, for example its `afterCommit` effects,
starts after the response.

relic writes the `Content-Type` and the `Content-Length` from the body of a response. `toRelicResponse` gives the
content type of the cadence body to the relic body, so a `Content-Type` header of the handler does not go to relic
as a header.

relic writes the values of a repeated response header on one line, separated by commas, except `Set-Cookie`. HTTP
treats the two forms as equal for a list header such as `Vary` (RFC 9110, section 5.3).

`cadence` and `relic` both have `Headers`, `Request`, `Response`, `Body` and `Handler`. Import relic with a prefix:
`import 'package:relic/relic.dart' as relic;`.

To serve the app beside other relic routes, mount it under a path. The routes of the app match the path
without the mount, and the app gives its own `404` and `405` under it:

```dart
final server = await (relic.RelicApp()
      ..mountCadence('/api', app)
      ..get('/', serveIndexPage))
    .serve(port: 8080);
```

`serveRelic`, with the startup listing, a graceful stop and the workers, comes later.
