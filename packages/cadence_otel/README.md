# cadence_otel

The OpenTelemetry export for cadence. It sends the spans of an app to a collector over OTLP/HTTP, as JSON. This
package is part of cadence 0.1, a pre-release.

## What it does

- **`OtlpSpanExport`.** Keeps the spans in a queue, and sends them in batches. A span never stops a request.
- **A span for each request, effect delivery and job attempt.** The spans of the deliveries and the jobs link to
  the span of their request. A span has the codes of the issues, but not the path through the diagram.
- **Lambda.** `flush` sends the spans before the invocation ends.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_otel:
    path: ../cadence/packages/cadence_otel
```

When the package is on pub.dev, use `dart pub add cadence_otel`.

## Example

Send the spans to the collector that the operator names:

<!-- sample: ../../documentation/samples/lib/operations/otel.dart#export -->
```dart
/// Sends the spans to the collector that the operator names, over OTLP/HTTP with JSON.
///
/// The [send] function replaces the HTTP client, for a test.
OtlpSpanExport spanExportOf(Map<String, String> environment, {OtlpSend? send}) => OtlpSpanExport(
  Uri.parse(environment['OTEL_EXPORTER_OTLP_ENDPOINT'] ?? 'http://localhost:4318'),
  serviceName: 'notes',
  resource: {'deployment.environment': environment['NOTES_ENVIRONMENT'] ?? 'local'},
  send: send,
);

/// The observability of the server: the spans go to the collector.
Observability observabilityWithSpans(OtlpSpanExport spans) => Observability(spans: spans);
```

[example/README.md](example/README.md) has one more example. 

## Details

The export keeps the spans in a queue, and sends a batch when the queue has `batch` spans. `flush` sends the rest.
If the collector does not answer with a `2xx` status, the export drops the batch and counts it in `dropped`. A span
never stops a request.

The relay and the job runner use the same export when you make them with `OutboxRelay.of(app)` and
`JobRunner.of(app)`. The span of a delivery and the span of a job link to the span of the request.

## Its place in the packages

- It depends on `cadence` and `cadence_contract`. It has its own OTLP/HTTP code, with no OpenTelemetry SDK.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [OpenTelemetry](../../documentation/operations/opentelemetry.md)
- [Traces](../../documentation/operations/traces.md)
