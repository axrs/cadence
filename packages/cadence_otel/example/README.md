# Example

Test the spans of a request with a send function that keeps each batch:

<!-- sample: ../../../documentation/samples/test/operations_otel_test.dart#test -->
```dart
late List<Map<String, Object?>> spans;
late MkApp<NotesDeps> app;
late OtlpSpanExport export;

/// A collector in the test: it keeps the spans of each request to `/v1/traces`.
Future<int> collect(Uri _, Map<String, String> _, List<int> body) async {
  final data = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
  for (final resource in data['resourceSpans']! as List) {
    for (final scope in (resource as Map)['scopeSpans']! as List) {
      spans.addAll([for (final span in (scope as Map)['spans']! as List) span as Map<String, Object?>]);
    }
  }
  return 200;
}

setUp(() {
  spans = [];
  export = spanExportOf({}, send: collect);
  app = MkApp(
    routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
    dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    observability: observabilityWithSpans(export),
  );
});

test('one server span named after the route, and one span for each phase', () async {
  await app.send(MkRequest.get('/notes/nte_1'));
  await export.flush();
  final server = spans.firstWhere((span) => span['kind'] == 2);
  expect(server['name'], 'GET /notes/:noteId');
  expect(spans.map((span) => span['name']), contains('cadence.phase SYSTEM'));
});

test('a traceparent header puts the request in the trace of the caller', () async {
  const caller = '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01';
  await app.send(MkRequest.get('/notes/nte_1').header('traceparent', caller));
  await export.flush();
  final server = spans.firstWhere((span) => span['kind'] == 2);
  expect(server['traceId'], '4bf92f3577b34da6a3ce929d0e0e4736');
  expect(server['parentSpanId'], '00f067aa0ba902b7');
});
```

The samples package of the documentation runs this test. See
[OpenTelemetry](../../../documentation/operations/opentelemetry.md).
