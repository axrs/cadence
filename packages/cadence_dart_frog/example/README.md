# Example

Mode B: one catch-all route sends each request to the app:

<!-- sample: lib/migration/dart_frog_after.dart#catch-all -->
```dart
/// `routes/[...path].dart`: gives each other request to the app. Use it to move the routes one at a time, or to
/// give each request to cadence (mode B).
Future<Response> afterOther(RequestContext context) => cadenceApp(context);
```

The samples package of the documentation compiles this code. See
[Running on dart_frog](../../../documentation/runtimes/dart-frog.md).
