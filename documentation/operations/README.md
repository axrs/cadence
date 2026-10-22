# Operations

Logs, metrics, health, traces, OpenTelemetry and production.

For: A user who runs a service. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Page | What it is for |
|---|---|
| [Logs, the request logger and redaction](logs.md) | Structured lines from handlers, the summary line, the outputs, and no secrets in the logs |
| [Metrics, health checks and admin routes](metrics-and-health.md) | The standard metrics, the exports, the registry, the health checks and the admin routes |
| [Traces, sampling and the explorer](traces.md) | Keep the traces that matter, a debug header for one request, the explorer and the dry run |
| [OpenTelemetry](opentelemetry.md) | Send the spans of each request, delivery and job to a collector, and join the trace of the caller |
| [The checklist for production](production.md) | Serve, limits, the relay and the dead letters, telemetry, alerts and the development tools |

