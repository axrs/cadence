# Example

Mode B: one catch-all route sends each request to the app:

<!-- sample: ../../../documentation/samples/lib/migration/dart_frog_after.dart#catch-all -->
```dart
/// `routes/[...path].dart`: gives each other request to the app. Use it to move the routes one at a time. You can
/// also use it to give each request to cadence (mode B). dart_frog gives the path as the second argument. The app reads
/// the path from the request.
Future<Response> afterOther(RequestContext context, String _) => cadenceApp(context);
```

The samples package of the documentation compiles this code. See
[Running on dart_frog](../../../documentation/runtimes/dart-frog.md).
