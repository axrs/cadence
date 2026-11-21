# Example

Keep the traces of the requests in a folder on a local server, and read them with `cadence trace`:

<!-- sample: ../../../documentation/samples/lib/operations/traces.dart#server -->
```dart
/// The traces of a server with no cloud store: files in the directory that the operator chooses. The store keeps
/// the latest 10 000 traces.
TracePolicy serverTraces(Map<String, String> environment) => tracePolicyOf(
  FileTraceStore(environment['NOTES_TRACE_DIR'] ?? '.cadence/traces'),
  debugKeys: [?environment['NOTES_DEBUG_KEY']],
);
```

The samples package of the documentation runs this code. See [Traces](../../../documentation/operations/traces.md).
