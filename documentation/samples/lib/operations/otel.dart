/// The samples of the guide to OpenTelemetry.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_otel/cadence_otel.dart';

// #docregion export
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
// #enddocregion export
