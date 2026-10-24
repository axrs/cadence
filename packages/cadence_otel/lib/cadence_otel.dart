/// The OpenTelemetry export for cadence.
///
/// Give an [OtlpSpanExport] to `Observability(spans:)`. It sends the spans of the requests, the effect deliveries
/// and the job attempts to a collector over OTLP/HTTP, as JSON. A test gives an [OtlpSend] function in place of the
/// HTTP client.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_otel.dart';

export 'src/otlp_spans.dart';
