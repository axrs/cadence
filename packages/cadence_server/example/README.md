# Example

Answer the requests of your own `dart:io` server with an app:

<!-- sample: ../../../documentation/samples/lib/packages/cadence_server.dart#own-server -->
```dart
final server = await HttpServer.bind('localhost', 8080);
final queue = AfterResponseQueue();
await for (final request in server) {
  unawaited(handleHttpRequest(request, app, afterResponse: queue));
}
```

`handleHttpRequest` reads the rest of the body of each request before it writes the response, and gives the
after-response work of each request to the queue. See [the README](../README.md).
