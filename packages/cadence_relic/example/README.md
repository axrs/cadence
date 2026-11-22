# Example

Serve the app under `/api` of a `RelicApp`, beside other relic routes:

<!-- sample: ../../../documentation/samples/lib/runtimes/relic.dart#mount -->
```dart
/// A `RelicApp` that serves a home page, and the notes under `/api`.
///
/// cadence matches the paths under `/api` itself, and gives its own `404` and `405` there.
relic.RelicApp websiteWithNotes(SimpleApp<NotesDeps> notes) => relic.RelicApp()
  ..mountCadence('/api', notes)
  ..get('/', (request) => relic.Response.ok(body: relic.Body.fromString('Welcome')));
```

The samples package of the documentation compiles this code. See [Running on relic](../../../documentation/runtimes/relic.md).
