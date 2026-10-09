# cadence_otel

The OpenTelemetry export for cadence. It sends the spans of an app to a collector over OTLP/HTTP, as JSON.

Status: **pre-release**.

```dart
final spans = OtlpSpanExport(Uri.parse('http://localhost:4318'), serviceName: 'shop');
final app = App.build(
  routes: routes,
  root: root,
  observability: Observability(spans: spans),
);

// On Lambda, send the spans before the invocation ends.
await spans.flush();
```

The export keeps the spans in a queue, and sends a batch when the queue has `batch` spans. `flush` sends the rest.
If the collector does not answer with a `2xx` status, the export drops the batch and counts it in `dropped`. A span
never stops a request.

The relay and the job runner use the same export when you make them with `OutboxRelay.of(app)` and
`JobRunner.of(app)`. The span of a delivery and the span of a job link to the span of the request.
