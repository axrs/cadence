/// The core of cadence: the decision engine, routes, codecs, units of work and effects. It does not use a transport.
///
/// An adapter, for example `cadence_shelf`, changes each request of a server into a [RawRequest], and calls the
/// [App]. This library imports no `dart:io`, no `shelf`, no `dart_frog` and no AWS SDK.
///
/// ## The app
///
/// - [App]: `App.build` checks the routes, the policies and the stores, and does no I/O. If a check fails, the
///   `Fail` lists each issue. [App.call] and [App.handle] give the response of a request.
/// - [Route], [ActionHandler], [ResourceHandler] and [RequestContext]: the handler of each endpoint.
/// - [Reply], [Payload] and [StreamedPayload]: what a handler returns.
/// - [Authenticator], [Identity] and [AuthOutcome]: who the caller is.
/// - [SecurityPolicy], [SystemPolicy], [Cors] and [VersionPolicy]: the policies of the app.
///
/// ## Units of work and effects
///
/// - [UnitOfWork], [TransactionUnitOfWork] and [Work]: the transaction of each request.
/// - [Effects], [EffectRegistry], [OutboxStore] and [OutboxRelay]: the effects that a handler records, and their
///   delivery after the commit.
/// - [Job], [ScheduledJob], [JobRegistry], [JobRunner] and [JobWorkers]: background jobs and schedules.
/// - [IdempotencyStore] and [RateLimits]: the stores of the conventions.
///
/// ## Requests and responses
///
/// - [RawRequest], [RawResponse], [Headers], [RequestBody] and [EncodedBody]: the types that an adapter uses.
/// - [Codec], [CodecRegistry] and [JsonCodec]: the media types of the bodies.
/// - [Interceptor]: code that runs around each request, for example [CompressionInterceptor].
///
/// ## Operations
///
/// - [Logger], [MetricRegistry] and [DecisionTrace]: logs, metrics and the path of each request.
/// - [HealthCheck] and [AdminRoute]: the health and the admin endpoints.
/// - [Clock], [RetryPolicy] and [Backoff]: time and retries.
///
/// The types of the contracts, for example `Endpoint` and `Checked`, are in `cadence_contract`.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence.dart';

// `HttpMethod` is in `cadence_contract`, because an `Endpoint` names its method. Export it here too.
export 'package:cadence_contract/cadence_contract.dart' show HttpMethod;
export 'src/admin/admin_routes.dart';
export 'src/admin/health_check.dart';
export 'src/app/app.dart';
export 'src/app/app_groups.dart';
export 'src/app/cors.dart';
export 'src/app/cross_site.dart';
export 'src/app/method_policy.dart';
export 'src/app/route_listing.dart';
export 'src/app/security_policy.dart';
export 'src/app/startup_issues.dart' show StartupIssues;
export 'src/app/system_policy.dart';
export 'src/auth/authenticator.dart';
export 'src/auth/identity.dart';
export 'src/auth/in_memory_session_store.dart';
export 'src/auth/session.dart';
export 'src/codec/codec.dart';
export 'src/codec/codec_registry.dart';
export 'src/codec/form_codec.dart';
export 'src/codec/json_codec.dart';
export 'src/codec/multipart_codec.dart';
export 'src/codec/unwritable_value.dart';
export 'src/config/config_source.dart';
export 'src/effect/analytics.dart';
export 'src/effect/effect_id.dart';
export 'src/effect/effect_registry.dart';
export 'src/effect/effects.dart';
export 'src/effect/event_publisher.dart';
export 'src/effect/outbox_relay.dart';
export 'src/effect/outbox_store.dart';
export 'src/effect/stored_data.dart';
export 'src/effect/stored_issue.dart';
export 'src/flags/flag_source.dart';
export 'src/flags/refreshed_flags.dart';
export 'src/handler/api_handler.dart';
export 'src/handler/lookup.dart';
export 'src/handler/no_throw.dart';
export 'src/handler/request_context.dart';
export 'src/http/accept_header.dart';
export 'src/http/accept_language.dart';
export 'src/http/byte_range.dart';
export 'src/http/encoded_body.dart';
export 'src/http/headers.dart';
export 'src/http/http_date.dart';
export 'src/http/media_type.dart';
export 'src/http/query.dart';
export 'src/http/raw_request.dart';
export 'src/http/raw_response.dart';
export 'src/http/reason_phrase.dart';
export 'src/http/request_body.dart';
export 'src/http/request_id.dart';
export 'src/http/set_cookie.dart';
export 'src/http/status_class.dart';
export 'src/http/upstream_answer.dart';
export 'src/idempotency/idempotency_fingerprint.dart';
export 'src/idempotency/idempotency_key.dart' show IdempotencyPolicy;
export 'src/idempotency/idempotency_store.dart';
export 'src/interceptor/compression_interceptor.dart';
export 'src/interceptor/interceptor.dart';
export 'src/interceptor/metrics_interceptor.dart';
export 'src/job/enqueue_job.dart' hide enqueueJobRoute;
export 'src/job/job.dart';
export 'src/job/job_id.dart';
export 'src/job/job_runner.dart';
export 'src/job/job_store.dart';
export 'src/job/outbox_relay_job.dart' hide outboxRelayJob;
export 'src/openapi/contract_snapshot.dart';
export 'src/openapi/json_schema.dart';
export 'src/openapi/openapi.dart';
export 'src/openapi/openapi_routes.dart';
export 'src/operation/operation_store.dart';
export 'src/operation/operations.dart';
export 'src/operation/start_operation.dart';
export 'src/paging/cursors.dart';
export 'src/paging/keyset_page.dart';
export 'src/paging/paging_checks.dart' show EndpointPaging, PagingDeclaration;
export 'src/rate_limit/in_memory_rate_limit_store.dart';
export 'src/rate_limit/rate_limit_counting.dart';
export 'src/rate_limit/rate_limit_store.dart';
export 'src/rate_limit/rate_limits.dart' show KeyHook, RateLimitHook, RateLimits, SizeHook;
export 'src/reply/payload.dart';
export 'src/reply/reply.dart';
export 'src/reply/reply_encoder.dart';
export 'src/reply/selected_fields.dart';
export 'src/reply/sse_writer.dart';
export 'src/reply/stream_body.dart' show CsvWriter;
export 'src/route/endpoint_issues.dart';
export 'src/route/path_template.dart';
export 'src/route/request_path.dart';
export 'src/route/route.dart';
export 'src/route/route_table.dart';
export 'src/server/after_response_queue.dart';
export 'src/server/job_workers.dart';
export 'src/server/relay_worker.dart';
export 'src/socket/connection.dart';
export 'src/socket/socket_context.dart';
export 'src/socket/socket_effects.dart';
export 'src/socket/socket_limits.dart';
export 'src/socket/socket_runner.dart';
export 'src/socket/socket_sender.dart';
export 'src/socket/sockets.dart';
export 'src/static/file_source.dart';
export 'src/static/static_files.dart';
export 'src/support/circuit_breaker.dart';
export 'src/support/clock.dart';
export 'src/support/constant_time.dart';
export 'src/support/id_generator.dart';
export 'src/support/retry_policy.dart';
export 'src/telemetry/logger.dart';
export 'src/telemetry/metrics.dart';
export 'src/telemetry/redaction.dart';
export 'src/telemetry/registry/decaying_reservoir.dart';
export 'src/telemetry/registry/metric_registry.dart';
export 'src/telemetry/registry/registry_metrics.dart';
export 'src/telemetry/request_summary.dart';
export 'src/telemetry/spans.dart';
export 'src/telemetry/standard_metrics.dart';
export 'src/trace/debug_header.dart';
export 'src/trace/decision_trace.dart';
export 'src/trace/dev_activity.dart';
export 'src/trace/dev_tool_routes.dart';
export 'src/trace/node.dart';
export 'src/trace/span_context.dart';
export 'src/trace/trace_facts.dart';
export 'src/trace/trace_sampling.dart';
export 'src/trace/trace_store.dart';
export 'src/version/deprecation.dart';
export 'src/version/version_policy.dart';
export 'src/version/version_resolution.dart' hide resolveVersionWith;
export 'src/work/rollback_actions.dart' show RollbackAction;
export 'src/work/settlement.dart';
export 'src/work/unit_of_work.dart';
export 'src/work/work_options.dart';
